import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Internal drag payload for filing assets into folders and tags.
    static let atelierAssets = UTType(exportedAs: "com.aymes.atelier.assets")
}

/// Dragging a selected card carries the whole selection for in-app filing.
/// The grabbed card's file URL is also available for Finder drops.
enum AssetDragging {
    @MainActor static var isInternalDrag: Bool {
        NSPasteboard(name: .drag).types?.contains(NSPasteboard.PasteboardType(UTType.atelierAssets.identifier)) == true
    }
    /// SwiftUI's source and target run in this process. Keep the IDs on the
    /// main actor so the target can use them without loading a provider item:
    /// NSItemProvider invokes load completions on a background queue, where
    /// Swift's actor check has repeatedly crashed this app.
    @MainActor private static var pendingIDs: [UUID] = []

    /// Register both types eagerly so sidebar rows and Finder can recognize
    /// the drag. The custom item is a marker; its IDs are read above.
    @MainActor static func provider(ids: [UUID], fileURL: URL? = nil) -> NSItemProvider {
        pendingIDs = ids
        let data = (try? JSONEncoder().encode(ids)) ?? Data()
        let provider = NSItemProvider(item: data as NSData, typeIdentifier: UTType.atelierAssets.identifier)
        provider.suggestedName = ids.count == 1 ? "1 asset" : "\(ids.count) assets"
        if let fileURL {
            provider.registerObject(fileURL as NSURL, visibility: .all)
        }
        return provider
    }

    @MainActor static func takePendingIDs() -> [UUID] {
        defer { pendingIDs = [] }
        return pendingIDs
    }

    /// Non-consuming read, for live reorder previews while the drag is
    /// still in flight.
    @MainActor static func peekPendingIDs() -> [UUID] { pendingIDs }
}

private final class FileURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [URL] = []

    func append(_ url: URL) {
        lock.lock()
        stored.append(url)
        lock.unlock()
    }

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return stored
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
        // Prefer internal IDs: a selected card may represent multiple assets.
        if !info.itemProviders(for: [UTType.atelierAssets]).isEmpty {
            let ids = AssetDragging.takePendingIDs()
            guard !ids.isEmpty else { return false }
            onAssets(ids)
            return true
        }
        // Finder URLs have no internal IDs. Folder rows can import them.
        let providers = info.itemProviders(for: [.fileURL])
        if !providers.isEmpty {
            return loadFileURLs(providers)
        }
        return false
    }

    private func loadFileURLs(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let collector = FileURLCollector()
        for provider in providers {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collector.append(url) }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let urls = collector.urls
            if !urls.isEmpty { onImportURLs(urls) }
        }
        return true
    }

}
