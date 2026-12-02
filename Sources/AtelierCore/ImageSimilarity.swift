import Foundation
import CoreGraphics
import ImageIO

public struct SimilarImagePair: Identifiable, Sendable {
    public let first: UUID
    public let second: UUID
    public let difference: Int
    public let exact: Bool
    public var id: String { first.uuidString + second.uuidString }
}

extension LibraryRepository {
    /// A small luminance difference hash finds likely alternate encodings and
    /// near-identical compositions. Candidates require a human comparison.
    public func similarImages(in assets: [Asset], tolerance: Int = 6) throws -> [SimilarImagePair] {
        var fingerprints: [(Asset, UInt64)] = []
        for asset in assets where asset.kind == .image && !asset.isTrashed {
            try Task.checkCancellation()
            if let hash = Self.differenceHash(thumbnailURL(for: asset)) { fingerprints.append((asset, hash)) }
        }
        var pairs: [SimilarImagePair] = []
        for i in fingerprints.indices {
            try Task.checkCancellation()
            for j in fingerprints.indices where j > i {
                let a = fingerprints[i], b = fingerprints[j]
                let distance = (a.1 ^ b.1).nonzeroBitCount
                if a.0.digest == b.0.digest || distance <= tolerance {
                    pairs.append(SimilarImagePair(first: a.0.id, second: b.0.id, difference: distance, exact: a.0.digest == b.0.digest))
                }
            }
        }
        return pairs.sorted { $0.difference < $1.difference }
    }

    private static func differenceHash(_ url: URL) -> UInt64? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64] as CFDictionary) else { return nil }
        var pixels = [UInt8](repeating: 0, count: 72)
        let rendered = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            return true
        }
        guard rendered else { return nil }
        var hash: UInt64 = 0
        for y in 0..<8 { for x in 0..<8 {
            if pixels[y * 9 + x] > pixels[y * 9 + x + 1] { hash |= UInt64(1) << (y * 8 + x) }
        } }
        return hash
    }
}
