import AppKit
import Foundation

@MainActor public enum BoardExporter {
    public static func write(_ board: Moodboard, assets: [Asset], repository: LibraryRepository, to url: URL, pdf: Bool) throws {
        let size = CGSize(width: 1600, height: 1000)
        // Read original images for export, independently of on-screen lazy thumbnails.
        if pdf {
            var box = CGRect(origin: .zero, size: size)
            guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
            context.beginPDFPage(nil)
            draw(board, assets: assets, repository: repository, context: context)
            context.endPDFPage(); context.closePDF()
        } else {
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: 1600, height: 1000, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
            draw(board, assets: assets, repository: repository, context: context)
            guard let image = context.makeImage(),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
            try data.write(to: url, options: .atomic)
        }
    }
    private static func draw(_ board: Moodboard, assets: [Asset], repository: LibraryRepository, context: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let background = board.backgroundRGB
        if let space = CGColorSpace(name: CGColorSpace.sRGB),
           let color = CGColor(colorSpace: space, components: [background.red, background.green, background.blue, 1]) {
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: 1600, height: 1000))
        }
        for item in board.items {
            let rect = NSRect(x: item.x, y: 1000 - item.y - item.height, width: item.width, height: item.height)
            if let id = item.assetID {
                let thumbnail = ThumbnailCache.url(in: repository.root, id: id)
                let original = assets.first(where: { $0.id == id }).flatMap { NSImage(contentsOf: repository.fileURL(for: $0)) }
                if let image = original ?? NSImage(contentsOf: thumbnail) {
                    let area = rect
                    let scale = min(area.width / image.size.width, area.height / image.size.height)
                    let target = NSRect(x: area.midX - image.size.width * scale / 2,
                        y: area.midY - image.size.height * scale / 2,
                        width: image.size.width * scale, height: image.size.height * scale)
                    image.draw(in: target)
                }
            }
            if !item.note.isEmpty {
                let area: NSRect
                let foreground: NSColor
                if item.assetID == nil {
                    area = rect.insetBy(dx: 12, dy: 12)
                    foreground = board.usesLightText ? .white : .black
                } else {
                    let band = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(48, rect.height * 0.3))
                    NSColor.black.withAlphaComponent(0.65).setFill(); band.fill()
                    area = band.insetBy(dx: 8, dy: 6)
                    foreground = .white
                }
                (item.note as NSString).draw(in: area, withAttributes: [.font: NSFont.systemFont(ofSize: item.assetID == nil ? 18 : 13), .foregroundColor: foreground])
            }
        }
    }
}
