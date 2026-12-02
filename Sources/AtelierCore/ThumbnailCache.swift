import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

public struct ThumbnailCacheReport: Sendable {
    public let beforeBytes: Int64
    public let afterBytes: Int64
    public let converted: Int
}

public enum ThumbnailCache {
    public static func url(in root: URL, id: UUID) -> URL {
        let base = root.appendingPathComponent("Thumbnails").appendingPathComponent(id.uuidString)
        let jpeg = base.appendingPathExtension("jpg")
        return FileManager.default.fileExists(atPath: jpeg.path) ? jpeg : base.appendingPathExtension("png")
    }

    public static func remove(in root: URL, id: UUID) {
        let base = root.appendingPathComponent("Thumbnails").appendingPathComponent(id.uuidString)
        for ext in ["png", "jpg"] { try? FileManager.default.removeItem(at: base.appendingPathExtension(ext)) }
    }

    /// Keep PNG when transparency or its smaller size makes it the better
    /// cache format. The original source file is never read or changed here.
    @discardableResult public static func compactPNG(at url: URL) -> Bool {
        guard url.pathExtension.lowercased() == "png",
              let old = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(old as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              !hasTransparency(image) else { return false }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.76] as CFDictionary)
        guard CGImageDestinationFinalize(destination), Double(encoded.length) < Double(old.count) * 0.9,
              let check = CGImageSourceCreateWithData(encoded, nil), CGImageSourceCreateImageAtIndex(check, 0, nil) != nil else { return false }
        let jpeg = url.deletingPathExtension().appendingPathExtension("jpg")
        do {
            try (encoded as Data).write(to: jpeg, options: .atomic)
            try FileManager.default.removeItem(at: url)
            return true
        } catch { return false }
    }

    private static func hasTransparency(_ image: CGImage) -> Bool {
        if [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { return false }
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        return pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            for i in stride(from: 3, to: bytes.count, by: 4) { if bytes[i] < 255 { return true } }
            return false
        }
    }
}

extension LibraryRepository {
    public func thumbnailCacheBytes() throws -> Int64 {
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Thumbnails"), includingPropertiesForKeys: [.fileSizeKey])
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    public func optimizeThumbnailCache() throws -> ThumbnailCacheReport {
        let before = try thumbnailCacheBytes()
        let files = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Thumbnails"), includingPropertiesForKeys: nil)
        var converted = 0
        for file in files where file.pathExtension.lowercased() == "png" {
            try Task.checkCancellation()
            if ThumbnailCache.compactPNG(at: file) { converted += 1 }
        }
        return ThumbnailCacheReport(beforeBytes: before, afterBytes: try thumbnailCacheBytes(), converted: converted)
    }
}
