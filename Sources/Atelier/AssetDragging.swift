import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Internal drag payload for filing assets into folders and tags.
    static let atelierAssets = UTType(exportedAs: "com.aymes.atelier.assets")
}

/// Dragging a card within the app carries JSON-encoded asset ids (dragging a
/// selected card drags the whole selection). Finder export stays on the
/// context menu's Export Original.
enum AssetDragging {
    /// One provider, two representations: internal ids for folders and tags,
    /// and the managed file URL so the same drag exports when dropped in
    /// Finder.
    ///
    /// The ids representation uses `.all`: `.ownProcess` is flaky on macOS —
    /// the payload frequently never reaches the drop target's pasteboard, so
    /// internal drops silently did nothing. Nothing leaks in practice: the
    /// type identifier is app-specific and the payload is a UUID array.
    static func provider(ids: [UUID], fileURL: URL? = nil) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = ids.count == 1 ? "1 asset" : "\(ids.count) assets"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.atelierAssets.identifier, visibility: .all) { completion in
            let data = (try? JSONEncoder().encode(ids)) ?? Data()
            // detached: an inherited-actor Task from this @Sendable closure
            // trips the Swift 6 executor assertion on background queues.
            Task.detached { @MainActor in completion(data, nil) }
            return nil
        }
        if let fileURL {
            provider.registerFileRepresentation(forTypeIdentifier: UTType.fileURL.identifier, fileOptions: [], visibility: .all) { completion in
                completion(fileURL, false, nil)
                return nil
            }
        }
        return provider
    }
}

/// Drop target that files asset drags and still imports dropped Finder URLs
/// (folders keep their drop-to-import behavior).
struct AssetDropDelegate: DropDelegate {
    var onAssets: ([UUID]) -> Void
    var onImportURLs: ([URL]) -> Void = { _ in }
    var acceptsImport: Bool = true
    /// Fires on hover enter/leave so target rows can highlight.
    var onTargeted: ((Bool) -> Void)? = nil

    func validateDrop(info: DropInfo) -> Bool { true }

    func dropEntered(info: DropInfo) { onTargeted?(true) }

    func dropExited(info: DropInfo) { onTargeted?(false) }

    func performDrop(info: DropInfo) -> Bool {
        onTargeted?(false)
        if let provider = info.itemProviders(for: [UTType.atelierAssets]).first {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.atelierAssets.identifier) { data, _ in
                guard let data, let ids = try? JSONDecoder().decode([UUID].self, from: data), !ids.isEmpty else { return }
                Task.detached { @MainActor in onAssets(ids) }
            }
            return true
        }
        // File URLs are both the Finder-import path and the bridge for
        // internal card drags: handlers resolve known URLs back to assets.
        let providers = info.itemProviders(for: [.fileURL])
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url {
                    lock.lock(); urls.append(url); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            guard !urls.isEmpty else { return }
            Task.detached { @MainActor in onImportURLs(urls) }
        }
        return true
    }
}
