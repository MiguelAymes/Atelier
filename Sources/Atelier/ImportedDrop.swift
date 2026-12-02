import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// Prefer a real file over its thumbnail, and browser pixels over a link to
/// the surrounding page. SwiftUI owns provider loading and callback isolation.
enum ImportedDrop: Transferable, Sendable {
    case file(URL)
    case image(Data)
    case remote(URL)

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .fileURL) { data in
            guard let url = Self.decodedURL(data), url.isFileURL else { throw DecodeError.invalidURL }
            return Self.file(url)
        }
        imageRepresentations
        DataRepresentation(importedContentType: .url) { data in
            guard let url = Self.decodedURL(data), Self.isWebURL(url) else { throw DecodeError.invalidURL }
            return Self.remote(url)
        }
        textRepresentations
    }

    @TransferRepresentationBuilder<Self>
    private static var imageRepresentations: some TransferRepresentation<Self> {
        // NSItemProvider's Transferable bridge matches concrete types here;
        // advertising only the abstract .image/.text types misses PNG and
        // Firefox's public.utf8-plain-text representations on macOS 15.
        imageRepresentation(.png)
        imageRepresentation(.tiff)
        imageRepresentation(.jpeg)
        imageRepresentation(.gif)
        imageRepresentation(.webP)
        imageRepresentation(.heic)
        imageRepresentation(.bmp)
        imageRepresentation(.image)
    }

    @TransferRepresentationBuilder<Self>
    private static var textRepresentations: some TransferRepresentation<Self> {
        textRepresentation(.utf8PlainText)
        textRepresentation(.utf16PlainText)
        textRepresentation(.plainText)
        textRepresentation(.text)
    }

    private static func imageRepresentation(_ type: UTType) -> some TransferRepresentation<Self> {
        DataRepresentation(importedContentType: type) { data in
            guard !data.isEmpty else { throw DecodeError.emptyImage }
            return Self.image(data)
        }
    }

    private static func textRepresentation(_ type: UTType) -> some TransferRepresentation<Self> {
        DataRepresentation(importedContentType: type) { data in
            guard let url = Self.decodedURL(data), Self.isWebURL(url) else { throw DecodeError.invalidURL }
            return Self.remote(url)
        }
    }

    private enum DecodeError: Error { case invalidURL, emptyImage }

    private static func isWebURL(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
    }

    static func decodedURL(_ data: Data) -> URL? {
        let text: String?
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            text = String(data: data, encoding: .utf16)
        } else if data.contains(0) {
            text = String(data: data, encoding: .utf16LittleEndian)
        } else {
            text = String(data: data, encoding: .utf8)
        }
        guard let line = text?.components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
            let url = URL(string: line), url.scheme != nil else { return nil }
        return url
    }
}
