import AppKit
import AtelierCore

struct BrowserDragSource {
    let changeCount: Int
    let sources: [BrowserImageSource]
    @MainActor static func capture() -> BrowserDragSource {
        let pasteboard = NSPasteboard(name: .drag)
        let sources = (pasteboard.pasteboardItems ?? []).map { item in
            let types = item.types
            let pageTypes = ["org.chromium.source-url"] + types.map(\.rawValue).filter {
                $0.localizedCaseInsensitiveContains("moz") && $0.localizedCaseInsensitiveContains("url") && $0.localizedCaseInsensitiveContains("priv")
            }
            let page = pageTypes.lazy.compactMap { item.string(forType: .init($0)) }.first
            let html = item.string(forType: .init("org.chromium.image-html")) ?? item.string(forType: .html)
            let image = item.string(forType: .URL) ?? item.string(forType: .init("public.url"))
            return BrowserImageSource.parse(html: html, pageURL: page, imageURL: image)
        }
        return BrowserDragSource(changeCount: pasteboard.changeCount, sources: sources)
    }
}
