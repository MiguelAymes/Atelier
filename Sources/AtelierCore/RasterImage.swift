import Foundation
import CoreGraphics
import ImageIO

/// Immutable decoded pixels, safe to hand from a worker to the UI.
public struct RasterImage: @unchecked Sendable {
    public let image: CGImage

    /// Applies EXIF orientation while decoding. A nil limit preserves original
    /// pixel dimensions for the viewer's Actual Size mode.
    public static func load(_ url: URL, maxPixelSize: Int? = nil) -> RasterImage? {
        if VectorImage.supports(url) {
            return VectorImage.load(url, maxPixelSize: maxPixelSize).map { RasterImage(image: $0.image) }
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 1
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 1
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize ?? max(width, height))
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return RasterImage(image: image)
    }
}
