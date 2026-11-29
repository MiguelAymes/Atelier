import CoreGraphics
import Foundation
import ImageIO

/// Extracts a small set of representative, mutually distinct colors from an
/// image, for display as swatches.
public enum DominantColors {

    /// Picks up to `limit` colors that are both frequent and visually
    /// distinct. Pixels are quantized into coarse 4-bit-per-channel buckets,
    /// each bucket is averaged and converted to CIELAB, and a greedy pass
    /// takes the most frequent buckets whose ΔE distance to every already
    /// picked color is at least `minDeltaE`. Frequency alone would return a
    /// handful of near-identical shades; the distance rule spreads the picks
    /// across the palette while still ranking by how much of the image each
    /// color covers. Near-transparent pixels are ignored.
    public static func extract(from image: CGImage, limit: Int = 6, minDeltaE: Double = 25) -> [String] {
        guard limit > 0, let bitmap = rgba8Bitmap(from: image) else { return [] }
        struct Bucket { var count = 0; var red = 0.0, green = 0.0, blue = 0.0 }
        var buckets: [Int: Bucket] = [:]
        for pixel in stride(from: 0, to: bitmap.data.count, by: 4) {
            let alpha = Double(bitmap.data[pixel + 3])
            guard alpha >= 128 else { continue }
            // The bitmap is premultiplied; restore straight color for semi-transparent pixels.
            let scale = alpha >= 254 ? 1 : 255 / alpha
            let red = min(255, Double(bitmap.data[pixel]) * scale)
            let green = min(255, Double(bitmap.data[pixel + 1]) * scale)
            let blue = min(255, Double(bitmap.data[pixel + 2]) * scale)
            let key = (Int(red) >> 4) << 8 | (Int(green) >> 4) << 4 | Int(blue) >> 4
            var bucket = buckets[key] ?? Bucket()
            bucket.count += 1; bucket.red += red; bucket.green += green; bucket.blue += blue
            buckets[key] = bucket
        }
        let total = buckets.values.reduce(0) { $0 + $1.count }
        guard total > 0 else { return [] }
        // Ignore buckets covering under ~0.1% of opaque pixels (max 1024 px on a
        // 640×640 thumbnail) so a few stray pixels cannot claim a swatch.
        let floor = max(8, total / 1024)
        let candidates = buckets.values
            .filter { $0.count >= floor }
            .sorted { $0.count > $1.count }
            .map { (count: $0.count, lab: labColor(red: $0.red / Double($0.count), green: $0.green / Double($0.count), blue: $0.blue / Double($0.count)),
                    hex: hexString(red: $0.red / Double($0.count), green: $0.green / Double($0.count), blue: $0.blue / Double($0.count))) }
        var picked: [(count: Int, lab: (l: Double, a: Double, b: Double), hex: String)] = []
        for candidate in candidates where picked.count < limit {
            if picked.allSatisfy({ deltaE(candidate.lab, $0.lab) >= minDeltaE }) { picked.append(candidate) }
        }
        return picked.map(\.hex)
    }

    /// Reads the image at `url` (typically a generated thumbnail) and
    /// extracts its colors. Returns an empty list when the file is missing
    /// or unreadable.
    public static func extract(fromFile url: URL, limit: Int = 6) -> [String] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true] as CFDictionary)
        else { return [] }
        return extract(from: image, limit: limit)
    }

    private static func rgba8Bitmap(from image: CGImage) -> (data: [UInt8], width: Int, height: Int)? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width * height <= 4_000_000 else { return nil }
        var data = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (data, width, height)
    }

    private static func hexString(red: Double, green: Double, blue: Double) -> String {
        String(format: "#%02X%02X%02X", Int(red.rounded()), Int(green.rounded()), Int(blue.rounded()))
    }

    private static func labColor(red: Double, green: Double, blue: Double) -> (l: Double, a: Double, b: Double) {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        let r = linear(red / 255), g = linear(green / 255), b = linear(blue / 255)
        let x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : (7.787 * t + 16 / 116) }
        return (116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))
    }

    private static func deltaE(_ lhs: (l: Double, a: Double, b: Double), _ rhs: (l: Double, a: Double, b: Double)) -> Double {
        ((lhs.l - rhs.l) * (lhs.l - rhs.l) + (lhs.a - rhs.a) * (lhs.a - rhs.a) + (lhs.b - rhs.b) * (lhs.b - rhs.b)).squareRoot()
    }
}
