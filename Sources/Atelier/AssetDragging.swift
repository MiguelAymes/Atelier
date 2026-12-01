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
        if let fileURL {
            // Eager file-URL registration: NSItemProvider(contentsOf:)
            // attaches file CONTENTS, which the drop side never matches.
            // The item-init registers the URL itself, synchronously — no
            // lazy load callbacks to assert, deadlock, or wait on.
            let provider = NSItemProvider(item: fileURL as NSURL, typeIdentifier: UTType.fileURL.identifier)
            provider.suggestedName = ids.count == 1 ? "1 asset" : "\(ids.count) assets"
            return provider
        }
        let provider = NSItemProvider()
        provider.suggestedName = ids.count == 1 ? "1 asset" : "\(ids.count) assets"
        let data = (try? JSONEncoder().encode(ids)) ?? Data()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.atelierAssets.identifier, visibility: .all) { completion in
            DispatchQueue.main.async { completion(data, nil) }
            return nil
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

    /// Nonisolated so the load completion literal carries no actor isolation
    /// (see the note on AssetDragging.registerIDPayload).
    nonisolated private static func loadAssetIDs(_ provider: NSItemProvider, deliver: @escaping ([UUID]) -> Void) {
        // unchecked rebind: deliver is only ever invoked on the main queue
        // (the hop below), which is where its closure was formed.
        nonisolated(unsafe) let deliver = deliver
        provider.loadDataRepresentation(forTypeIdentifier: UTType.atelierAssets.identifier) { data, _ in
            guard let data, let ids = try? JSONDecoder().decode([UUID].self, from: data), !ids.isEmpty else { return }
            DispatchQueue.main.async { deliver(ids) }
        }
    }

    func dropEntered(info: DropInfo) { onTargeted?(true) }

    func dropExited(info: DropInfo) { onTargeted?(false) }

    func performDrop(info: DropInfo) -> Bool {
        onTargeted?(false)
        // File URLs first: internal card drags attach their file eagerly,
        // so this path has no lazy data loading to wait on. Handlers
        // resolve known URLs back to assets; foreign ones import.
        let providers = info.itemProviders(for: [.fileURL])
        if !providers.isEmpty {
            return loadFileURLs(providers)
        }
        if let provider = info.itemProviders(for: [UTType.atelierAssets]).first {
            Self.loadAssetIDs(provider, deliver: onAssets)
            return true
        }
        return false
    }

    private func loadFileURLs(_ providers: [NSItemProvider]) -> Bool {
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
            onImportURLs(urls)
        }
        return true
    }

}
