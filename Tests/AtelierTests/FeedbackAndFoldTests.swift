import AppKit
import Observation
import SwiftUI
import Testing
@testable import Atelier
@testable import AtelierCore

@MainActor @Observable private final class FoldProbe {
    let drag = CardDragModel()
    var heights: [CGFloat] = []
}

private struct FoldProbeView: View {
    let probe: FoldProbe
    @AppStorage private var expanded: Bool
    let reduceMotion: Bool
    init(probe: FoldProbe, defaults: UserDefaults, reduceMotion: Bool) {
        self.probe = probe
        self.reduceMotion = reduceMotion
        _expanded = AppStorage(wrappedValue: true, "expanded", store: defaults)
    }
    var body: some View {
        VStack(spacing: 0) {
            SidebarSectionHeader(title: "TEST", expanded: $expanded)
            FoldingSection(expanded: expanded, motion: SidebarFold.motion(reduceMotion: reduceMotion)) {
                ForEach(0..<4) { index in
                    Color.blue.frame(height: 30)
                        .modifier(SidebarDropRegistration(drag: probe.drag, key: "row-\(index)", action: { _ in }))
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { probe.heights.append($0) }
            Color.clear.frame(height: 10)
        }.frame(maxHeight: .infinity, alignment: .top)
            .animation(SidebarFold.motion(reduceMotion: reduceMotion), value: expanded)
    }
}

extension AtelierInteractionTests {
    @Test(.serialized, arguments: [false, true]) @MainActor
    func persistedSidebarFoldAnimatesAndRemovesHiddenDropTargets(reduceMotion: Bool) async throws {
        _ = NSApplication.shared
        let suite = "AtelierFoldTests-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let probe = FoldProbe()
        let host = NSHostingView(rootView: FoldProbeView(probe: probe, defaults: defaults, reduceMotion: reduceMotion))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 240, height: 300),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let full = try #require(probe.heights.last)
        #expect(full >= 120)
        #expect(probe.drag.sidebarTargets.count == 4)
        probe.heights = []
        defaults.set(false, forKey: "expanded")
        try await Task.sleep(for: .milliseconds(90))
        #expect(probe.drag.sidebarTargets.isEmpty)
        if reduceMotion {
            #expect(probe.heights.last == 0)
            #expect(!probe.heights.contains { $0 > 1 && $0 < full - 1 })
        } else {
            #expect(probe.heights.contains { $0 > 1 && $0 < full - 1 })
        }
        // Interrupt the collapse: the next reveal must finish fully expanded.
        defaults.set(true, forKey: "expanded")
        try await Task.sleep(for: .milliseconds(350))
        #expect(abs((probe.heights.last ?? 0) - full) < 0.1)
        #expect(probe.drag.sidebarTargets.count == 4)
        defaults.set(false, forKey: "expanded")
        try await Task.sleep(for: .milliseconds(350))
        // Other hosted tests can delay AppKit's final layout callback. Request
        // frames until the final geometry arrives, with a bounded timeout.
        for _ in 0..<30 {
            host.layoutSubtreeIfNeeded()
            if abs(probe.heights.last ?? full) < 0.1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let collapsedHeight = probe.heights.last ?? full
        #expect(abs(collapsedHeight) < 0.1)
        #expect(probe.drag.sidebarTargets.isEmpty)
    }

    @Test @MainActor func operationFeedbackTracksSelectionAndKeepsRetriesScoped() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AtelierFeedback-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repository = try LibraryRepository(root: root)
        let model = LibraryModel(repository: repository)
        let a = Asset(id: UUID(), name: "One", originalName: "One.txt", storedName: "One.txt", kind: .document,
            byteCount: 1, width: nil, height: nil, added: .now, tags: [], notes: "", rating: 0,
            isFavorite: false, isTrashed: false, folderIDs: [], digest: "One")
        var b = a
        b.analysisError = "Provider unavailable"
        model.assets = [a]
        model.selectedIDs = [a.id]
        #expect(model.selectionAnalysisState == .idle)
        model.processingID = a.id
        #expect(model.selectionAnalysisState == .working)
        model.processingID = nil
        model.recentAnalysisResults[a.id] = true
        #expect(model.selectionAnalysisState == .success)
        model.recentAnalysisResults[a.id] = nil
        model.assets = [b]
        #expect(model.selectionAnalysisState == .failure)
        model.selectedIDs = []
        #expect(model.selectionAnalysisState == .idle)
        var organizationRetries = 0, exportRetries = 0
        model.reportActivity(.organize, state: .failure, message: "Analysis failed") { organizationRetries += 1 }
        model.reportActivity(.export, state: .failure, message: "Export failed") { exportRetries += 1 }
        model.retryOrganize?()
        #expect(organizationRetries == 1 && exportRetries == 0)
        model.reportActivity(.organize, state: .working, message: "Analyzing…")
        #expect(model.retryOrganize == nil && model.organizeState == .working)
        model.reportActivity(.organize, state: .success, message: "Analyzed")
        #expect(model.organizeState == .success)
    }
}
