import Foundation
import AppKit
import UniformTypeIdentifiers
import AtelierCore
import SwiftUI

/// Interaction geometry is read on demand by gestures and keyboard actions.
/// It must not publish a window update for every card on every scroll tick.
@MainActor final class CardFrameStore {
    var frames: [UUID: CGRect] = [:]
    var marqueeFrames: [UUID: CGRect] = [:]

    var binding: Binding<[UUID: CGRect]> {
        Binding(get: { self.frames }, set: { self.frames = $0 })
    }
}

struct MarqueeCardFrame: ViewModifier {
    let id: UUID
    let store: CardFrameStore
    @State private var lastFrame: CGRect?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("gridContent")) } action: { frame in
                lastFrame = frame
                store.marqueeFrames[id] = frame
            }
            // LazyVGrid can bring a card back at the same content coordinates
            // without firing onGeometryChange again. Restore its hit area.
            .onAppear {
                if let lastFrame { store.marqueeFrames[id] = lastFrame }
            }
            .onDisappear { store.marqueeFrames.removeValue(forKey: id) }
    }
}

struct LibraryUndoAction: Identifiable {
    let id = UUID()
    let title: String
    let restore: @MainActor () -> Void
}

extension LibraryModel {
    /// A bounded library history, separate from a text field's own undo.
    /// Restoration touches only the changed field, so later metadata edits
    /// and newly imported assets are preserved.
    func registerLibraryUndo(_ title: String, restore: @escaping @MainActor () -> Void) {
        let entry = LibraryUndoAction(title: title, restore: restore)
        libraryUndoActions.append(entry)
        if libraryUndoActions.count > 50 { libraryUndoActions.removeFirst() }
        showToast(title, actionTitle: "Undo") { [weak self] in
            guard let self, self.libraryUndoActions.last?.id == entry.id else { return }
            self.undoLastLibraryAction()
        }
    }

    func undoLastLibraryAction() {
        guard let entry = libraryUndoActions.popLast() else { return }
        entry.restore()
        showToast("Undid: \(entry.title)")
    }

    func changeAssets<Value: Equatable & Sendable>(_ ids: [UUID], field: WritableKeyPath<Asset, Value>,
                                       title: String, change: (Value) -> Value) {
        var before: [UUID: Value] = [:]
        for id in Set(ids) {
            guard let asset = assets.first(where: { $0.id == id }) else { continue }
            let old = asset[keyPath: field], new = change(old)
            guard old != new else { continue }
            before[id] = old
            mutate(id) { $0[keyPath: field] = new }
        }
        guard !before.isEmpty else { return }
        registerLibraryUndo(title) { [weak self] in
            guard let self else { return }
            for (id, value) in before {
                guard var current = self.assets.first(where: { $0.id == id }) else { continue }
                current[keyPath: field] = value
                self.update(current)
            }
        }
    }

    func setTags(_ tags: [String], for id: UUID) {
        let cleaned = TagEditing.unique(tags)
        changeAssets([id], field: \.tags, title: "Updated tags") { _ in cleaned }
    }

    func removeFromFolder(_ folder: UUID, assetID: UUID) {
        changeAssets([assetID], field: \.folderIDs, title: "Removed from folder") { $0.subtracting([folder]) }
    }

    func setRating(_ rating: Int, for ids: [UUID]) {
        let value = min(5, max(0, rating))
        changeAssets(ids, field: \.rating, title: value == 0 ? "Cleared rating" : "Rated \(value) stars") { _ in value }
    }

    func recordOrderUndo(_ previous: [UUID]) {
        registerLibraryUndo("Reordered assets") { [weak self] in
            guard let self else { return }
            self.customOrder = AssetOrder.normalized(previous, available: self.assets.map(\.id))
            self.scheduleOrderSave(self.customOrder)
        }
    }
}

/// Shared by the grid/list switch: selected visible item wins; otherwise
/// preserve the first row/card intersecting the current viewport.
enum BrowserPosition {
    static func anchor(order: [UUID], selected: Set<UUID>, frames: [UUID: CGRect], height: CGFloat) -> UUID? {
        if let selected = order.first(where: { selected.contains($0) }) { return selected }
        return order.first(where: { id in
            guard let frame = frames[id] else { return false }
            return frame.maxY > 0 && frame.minY < height
        }) ?? order.first
    }
}

enum LibraryOperation { case importFiles, export, organize }

extension LibraryModel {
    var feedbackState: ActivityState {
        isImporting || isOrganizing || exportState == .working ? .working : operationState
    }

    var selectionAnalysisState: ActivityState {
        let states = assets.filter { selectedIDs.contains($0.id) }.map { activityState(for: $0) }
        if states.contains(.working) { return .working }
        if states.contains(.failure) { return .failure }
        if states.contains(.success) { return .success }
        return .idle
    }

    func activityState(for asset: Asset) -> ActivityState {
        switch analysisState(for: asset) {
        case .idle: .idle
        case .queued, .processing: .working
        case .succeeded: .success
        case .failed: .failure
        }
    }

    func reportActivity(_ operation: LibraryOperation, state: ActivityState, message: String,
                        retry: (() -> Void)? = nil) {
        switch operation {
        case .importFiles: importState = state
        case .export: exportState = state; exportMessage = message; retryExport = retry
        case .organize: organizeState = state; retryOrganize = retry
        }
        operationState = state
        operationMessage = message
        retryOperation = retry
    }
}


extension LibraryModel {
    func exportMoodboard(_ id: UUID, pdf: Bool) {
        guard exportState != .working, let board = moodboards.first(where: { $0.id == id }) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [pdf ? .pdf : .png]
        panel.nameFieldStringValue = board.name + (pdf ? ".pdf" : ".png")
        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url,
                  let current = self.moodboards.first(where: { $0.id == id }) else { return }
            self.exportAssetID = nil
            self.errorMessage = nil
            self.reportActivity(.export, state: .working, message: "Exporting \(current.name)…")
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let assets = self.assets, repository = self.repository
                    let report = try await Task.detached(priority: .userInitiated) {
                        try BoardExporter.write(current, assets: assets, repository: repository, to: url, pdf: pdf)
                    }.value
                    let warning = report.thumbnailNames.isEmpty ? "" : " · thumbnails used for: " + report.thumbnailNames.joined(separator: ", ")
                    self.reportActivity(.export, state: .success, message: "Exported \(current.name)" + warning)
                    if !report.thumbnailNames.isEmpty {
                        self.errorMessage = "The export used thumbnail previews because these originals could not be opened: " + report.thumbnailNames.joined(separator: ", ") + ". Restore the originals and export again for full quality."
                    }
                } catch {
                    self.errorMessage = error.localizedDescription
                    self.reportActivity(.export, state: .failure, message: "Export failed: \(error.localizedDescription)") { [weak self] in
                        self?.exportMoodboard(id, pdf: pdf)
                    }
                }
            }
        }
    }
}
