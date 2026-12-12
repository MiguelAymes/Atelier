import AppKit
import CoreGraphics
import Foundation

/// Local raster previews; the SVG/Illustrator original is never rewritten.
enum VectorImage {
    struct Preview {
        let image: CGImage
        let width: Int
        let height: Int
    }

    static func supports(_ url: URL) -> Bool {
        ["svg", "ai"].contains(url.pathExtension.lowercased())
    }

    static func load(_ url: URL, maxPixelSize: Int? = nil) -> Preview? {
        let size: CGSize
        let svg: NSImage?
        let page: CGPDFPage?
        if url.pathExtension.lowercased() == "ai" {
            // Modern Illustrator files can contain a PDF-compatible first artboard.
            guard let document = CGPDFDocument(url as CFURL), let first = document.page(at: 1) else { return nil }
            page = first
            svg = nil
            let bounds = first.getBoxRect(.mediaBox)
            size = first.rotationAngle % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        } else {
            guard let image = NSImage(contentsOf: url) else { return nil }
            svg = image
            page = nil
            size = image.size
        }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              size.width <= CGFloat(Int.max / 2), size.height <= CGFloat(Int.max / 2) else { return nil }
        // Vectors have no native pixel size. Bound full-view rendering as well.
        let limit = CGFloat(min(4096, max(1, maxPixelSize ?? 4096)))
        let longestSide = max(size.width, size.height)
        let width = max(1, Int((limit * (size.width / longestSide)).rounded()))
        let height = max(1, Int((limit * (size.height / longestSide)).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if let page {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(rect)
            context.concatenate(page.getDrawingTransform(.mediaBox, rect: rect, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
        } else if let svg {
            var proposed = rect
            guard let image = svg.cgImage(forProposedRect: &proposed,
                context: NSGraphicsContext(cgContext: context, flipped: false), hints: nil) else { return nil }
            context.draw(image, in: rect)
        }
        guard let image = context.makeImage() else { return nil }
        return Preview(image: image, width: max(1, Int(size.width.rounded())), height: max(1, Int(size.height.rounded())))
    }
}
