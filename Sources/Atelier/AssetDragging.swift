import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Internal drag payload for filing assets into folders and tags.
    static let atelierAssets = UTType(exportedAs: "com.aymes.atelier.assets")
}

/// Dragging a selected card carries the whole selection for in-app filing.
/// The grabbed card's file URL is also available for Finder drops.
enum AssetDragging {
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

/// Imports drags that arrive without file URLs: images dragged straight
/// from a browser page (bitmap data), remote image URLs, and — for Firefox,
/// which offers no bitmap at all — the image URL as plain text.
///
/// CONCURRENCY CONTRACT (the drag saga's hard-won rule): every handler is a
/// STORED property whose closure literal is formed in the view's @MainActor
/// body — exactly like AssetDropDelegate.onAssets, which is proven in
/// production. performDrop passes only those stored properties to the
/// nonisolated loaders; closure literals formed INSIDE performDrop carry
/// MainActor isolation and assert at entry on NSItemProvider's background
/// queue, no matter how they are rebound.
struct WebDropDelegate: DropDelegate {
    var onFileURLs: ([URL]) -> Void
    var onImage: (Data, String?) -> Void
    var onWebURLs: ([URL]) -> Void
    /// Single-URL router: file URLs import, remote URLs download.
    var routeURL: (URL) -> Void
    /// Plain-text router (Firefox): parses an http(s) image URL.
    var routeText: (String) -> Void
    var isTargeted: (Bool) -> Void

    func validateDrop(info: DropInfo) -> Bool { true }

    func dropEntered(info: DropInfo) { isTargeted(true) }

    func dropExited(info: DropInfo) { isTargeted(false) }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted(false)
        // Route on REGISTERED identifiers; DropInfo only offers typed
        // queries, so ask for the concrete flavors and de-duplicate.
        var seen = Set<ObjectIdentifier>()
        let providers = [UTType.fileURL, .png, .tiff, .jpeg, .url, .text, .utf8PlainText]
            .flatMap { info.itemProviders(for: [$0]) }
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
        var handled = false
        for provider in providers {
            let types = provider.registeredTypeIdentifiers
            if types.contains(UTType.fileURL.identifier) {
                Self.loadURL(provider, deliver: routeURL)
            } else if types.contains(where: { UTType($0)?.conforms(to: .image) == true }) {
                Self.loadBitmap(provider, deliver: onImage)
            } else if types.contains(UTType.url.identifier) {
                Self.loadURL(provider, deliver: routeURL)
            } else if types.contains(where: { UTType($0)?.conforms(to: .text) == true }) {
                Self.loadText(provider, deliver: routeText)
            } else { continue }
            handled = true
        }
        return handled
    }

    nonisolated private static func loadURL(_ provider: NSItemProvider, deliver: @escaping (URL) -> Void) {
        nonisolated(unsafe) let deliver = deliver
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            DispatchQueue.main.async { deliver(url) }
        }
    }

    nonisolated private static func loadText(_ provider: NSItemProvider, deliver: @escaping (String) -> Void) {
        nonisolated(unsafe) let deliver = deliver
        let type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .text) == true }
        guard let type else { return }
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            guard let data else { return }
            let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .utf16LittleEndian)
                ?? String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { deliver(text) }
        }
    }

    nonisolated private static func loadBitmap(_ provider: NSItemProvider, deliver: @escaping (Data, String?) -> Void) {
        nonisolated(unsafe) let deliver = deliver
        // Browsers offer the bitmap as tiff/png/jpeg data rather than a
        // bridgeable object; normalize to PNG for a stable import format.
        let name = provider.suggestedName
        let imageType = provider.registeredTypeIdentifiers
            .first { UTType($0)?.conforms(to: .image) == true }
        guard let imageType else { return }
        provider.loadDataRepresentation(forTypeIdentifier: imageType) { data, _ in
            guard let data else { return }
            let png = NSImage(data: data).flatMap { image -> Data? in
                guard let tiff = image.tiffRepresentation,
                      let rep = NSBitmapImageRep(data: tiff) else { return nil }
                return rep.representation(using: .png, properties: [:])
            }
            DispatchQueue.main.async { deliver(png ?? data, name) }
        }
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
