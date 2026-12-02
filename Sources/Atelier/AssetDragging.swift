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

/// Browser-flavored drops: image bitmaps (Safari/Chrome), remote URLs,
/// and Firefox's plain-text image URL. File-URL drops are NOT handled here
/// — the grid's native dropDestination(for: URL.self) owns them, and that
/// SwiftUI-managed path has no NSItemProvider callbacks of ours to trip
/// the isolation asserts that kept crashing Finder drags.
///
/// CONCURRENCY CONTRACT (drag saga rule): handlers are STORED properties
/// whose literals are formed in the view body; performDrop forms no
/// closures of its own.
struct WebDropDelegate: DropDelegate {
    var onImage: (Data, String?) -> Void
    var onWebURLs: ([URL]) -> Void
    var isTargeted: (Bool) -> Void

    func validateDrop(info: DropInfo) -> Bool { true }

    func dropEntered(info: DropInfo) { isTargeted(true) }

    func dropExited(info: DropInfo) { isTargeted(false) }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted(false)
        var seen = Set<ObjectIdentifier>()
        let providers = [UTType.png, .tiff, .jpeg, .url, .text, .utf8PlainText]
            .flatMap { info.itemProviders(for: [$0]) }
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
        Self.logDrop("outer performDrop providers: \(providers.map(\.registeredTypeIdentifiers))")
        var handled = false
        for provider in providers {
            let types = provider.registeredTypeIdentifiers
            if types.contains(where: { UTType($0)?.conforms(to: .image) == true }) {
                Self.loadBitmap(provider, deliver: onImage)
            } else if types.contains(UTType.url.identifier) {
                Self.loadRemoteURL(provider, deliver: onWebURLs)
            } else if types.contains(where: { UTType($0)?.conforms(to: .text) == true }) {
                Self.loadText(provider, deliver: onWebURLs, parser: Self.httpURL)
            } else { continue }
            handled = true
        }
        return handled
    }

    /// Temporary drag diagnostics — remove once browser drops are settled.
    nonisolated private static func logDrop(_ text: String) {
        let line = "\(Date()) \(text)\n"
        let path = "/tmp/atelier-drops.log"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            handle.closeFile()
        } else {
            try? line.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    /// Parses an http(s) URL from a plain-text payload; nil ignores it.
    nonisolated private static func httpURL(_ text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    nonisolated private static func loadRemoteURL(_ provider: NSItemProvider, deliver: @escaping ([URL]) -> Void) {
        nonisolated(unsafe) let deliver = deliver
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url, !url.isFileURL else { return }
            DispatchQueue.main.async { deliver([url]) }
        }
    }

    nonisolated private static func loadText(_ provider: NSItemProvider, deliver: @escaping ([URL]) -> Void, parser: @escaping (String) -> URL?) {
        nonisolated(unsafe) let deliver = deliver
        nonisolated(unsafe) let parser = parser
        let type = provider.registeredTypeIdentifiers.first { UTType($0)?.conforms(to: .text) == true }
        guard let type else { return }
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, _ in
            guard let data else { return }
            let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .utf16LittleEndian)
                ?? String(decoding: data, as: UTF8.self)
            guard let url = parser(text) else { return }
            DispatchQueue.main.async { deliver([url]) }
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
