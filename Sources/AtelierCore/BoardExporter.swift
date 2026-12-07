import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

public struct BoardExportReport: Sendable {
    public let thumbnailNames: [String]
}

public enum BoardExportError: LocalizedError {
    case missingImages([String])
    public var errorDescription: String? {
        switch self {
        case .missingImages(let names):
            "Export stopped because these images could not be opened: " + names.joined(separator: ", ") + ". Locate their originals or remove them from the board, then retry."
        }
    }
}

/// Core Graphics/ImageIO/CoreText only: callers can run the complete export
/// away from the main actor. No mutable AppKit image or graphics context crosses actors.
public enum BoardExporter {
    @discardableResult public static func write(_ board: Moodboard, assets: [Asset], repository: LibraryRepository, to url: URL, pdf: Bool) throws -> BoardExportReport {
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0) })
        var images: [UUID: CGImage] = [:]
        var fallbackNames: [String] = [], missing: [String] = []
        for item in board.items {
            try Task.checkCancellation()
            guard let id = item.assetID, images[id] == nil else { continue }
            let asset = byID[id]
            let name = asset?.name ?? "Unavailable image (\(id.uuidString.prefix(8)))"
            // Decode no more than the export canvas can display, including EXIF orientation.
            if let asset, let original = RasterImage.load(repository.fileURL(for: asset), maxPixelSize: 1600) {
                images[id] = original.image
            } else if let thumbnail = RasterImage.load(ThumbnailCache.url(in: repository.root, id: id), maxPixelSize: 1600) {
                images[id] = thumbnail.image
                fallbackNames.append(name)
            } else { missing.append(name) }
        }
        // Preflight everything before touching the destination. Never silently omit a tile.
        guard missing.isEmpty else { throw BoardExportError.missingImages(missing) }
        let data = NSMutableData()
        let size = CGSize(width: 1600, height: 1000)
        if pdf {
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
            context.beginPDFPage(nil)
            draw(board, images: images, context: context)
            context.endPDFPage(); context.closePDF()
        } else {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
            draw(board, images: images, context: context)
            guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        }
        try Task.checkCancellation()
        try (data as Data).write(to: url, options: .atomic)
        return BoardExportReport(thumbnailNames: fallbackNames)
    }

    private static func draw(_ board: Moodboard, images: [UUID: CGImage], context: CGContext) {
        let background = board.backgroundRGB
        context.setFillColor(CGColor(srgbRed: background.red, green: background.green, blue: background.blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1000))
        context.interpolationQuality = .high
        for item in board.items {
            let rect = CGRect(x: item.x, y: 1000 - item.y - item.height, width: item.width, height: item.height)
            if let id = item.assetID, let image = images[id] {
                let scale = min(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
                let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                context.draw(image, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
            }
            if !item.note.isEmpty {
                let area: CGRect
                let white: Bool
                if item.assetID == nil { area = rect.insetBy(dx: 12, dy: 12); white = board.usesLightText }
                else {
                    let band = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(48, rect.height * 0.3))
                    context.setFillColor(CGColor(gray: 0, alpha: 0.65)); context.fill(band)
                    area = band.insetBy(dx: 8, dy: 6); white = true
                }
                let attributes: [NSAttributedString.Key: Any] = [
                    NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(.system, item.assetID == nil ? 18 : 13, nil) ?? CTFontCreateWithName("Helvetica" as CFString, item.assetID == nil ? 18 : 13, nil),
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: white ? 1 : 0, alpha: 1)
                ]
                let text = NSAttributedString(string: item.note, attributes: attributes)
                let framesetter = CTFramesetterCreateWithAttributedString(text)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(), CGPath(rect: area, transform: nil), nil)
                context.saveGState(); context.textMatrix = .identity
                CTFrameDraw(frame, context); context.restoreGState()
            }
        }
    }
}
