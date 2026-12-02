import Foundation

/// Provenance supplied by a drag, not inferred from an unrelated browser tab.
public struct BrowserImageSource: Codable, Equatable, Sendable {
    public var pageURL: String?
    public var imageURL: String?
    public init(pageURL: String? = nil, imageURL: String? = nil) { self.pageURL = pageURL; self.imageURL = imageURL }

    public static func parse(html: String?, pageURL: String?, imageURL: String?) -> BrowserImageSource {
        let source = webURL(pageURL)
            ?? capture(#"(?im)^\s*(?:<!--\s*)?SourceURL:\s*([^\s<>]+)"#, in: html).flatMap { webURL($0) }
            ?? capture(#"(?is)<base\b[^>]*\bhref\s*=\s*["']([^"']+)["']"#, in: html).flatMap { webURL($0) }
        let rawImage = capture(#"(?is)<img\b[^>]*\bsrc\s*=\s*["']([^"']+)["']"#, in: html)
        return BrowserImageSource(pageURL: source, imageURL: rawImage.flatMap { webURL($0, relativeTo: source) } ?? webURL(imageURL))
    }
    private static func capture(_ pattern: String, in text: String?) -> String? {
        guard let text, let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
    private static func webURL(_ raw: String?, relativeTo base: String? = nil) -> String? {
        guard var raw else { return nil }
        raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        let baseURL = base.flatMap(URL.init(string:))
        guard let url = URL(string: raw, relativeTo: baseURL)?.absoluteURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return nil }
        return url.absoluteString
    }
}
