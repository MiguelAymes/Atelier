import Foundation
import Testing
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import AtelierCore

@Test(arguments: [
    ("Car", "cargo pants", true), ("Car ", "cargo pants", false),
    ("Car ", "A red car at night", true), ("car red", "red cargo pants", false),
    ("  car  red ", "red car", true), ("cafe ", "café table", true),
    ("car ", "carpet", false), ("car ", "sports-car.jpg", true)
]) func correctionsCompletedSearchWords(_ query: String, _ text: String, _ expected: Bool) {
    #expect(AssetSearch.matches(query, in: text) == expected)
}

@Test func correctionsCustomOrderPreservesHiddenItemsAndMultipleSelection() async throws {
    let ids = (0..<6).map { _ in UUID() }
    let original = ids
    let moved = AssetOrder.moving([ids[1], ids[3]], before: ids[5], in: original)
    #expect(moved == [ids[0], ids[2], ids[4], ids[1], ids[3], ids[5]])
    #expect(AssetOrder.moving([ids[1]], before: ids[1], in: original) == original)
    #expect(AssetOrder.normalized([ids[1], ids[1], UUID()], available: ids) == [ids[1], ids[0], ids[2], ids[3], ids[4], ids[5]])
    let fixture = try Fixture(); defer { fixture.clean() }
    try await fixture.repository.saveCustomOrder(moved)
    let reopened = try LibraryRepository(root: fixture.root)
    #expect(try await reopened.customOrder() == moved)
}

@Test func correctionsBoardMoveResizeStaysInsideAndKeepsImageProportions() {
    var image = BoardItem(assetID: UUID(), x: 100, y: 120, width: 300, height: 200)
    image.resize(width: 600, height: 240)
    #expect(image.width == 600 && image.height == 400)
    image.move(x: 2000, y: -50)
    #expect(image.x == 1000 && image.y == 0)
    image.resize(width: 3000, height: 3000)
    #expect(image.x + image.width <= 1600 && image.y + image.height <= 1000)
    #expect(abs(image.width / image.height - 1.5) < 0.00001)
    var note = BoardItem(note: "Editable", width: 220, height: 110)
    note.resize(width: 400, height: 80)
    #expect(note.width == 400 && note.height == 80)
}

@Test func correctionsBrowserProvenanceUsesOnlySuppliedMetadata() {
    let source = BrowserImageSource.parse(html: "<img src='/photo.jpg?size=2&amp;crop=1'>", pageURL: "https://example.com/gallery", imageURL: "https://other.example/page")
    #expect(source.pageURL == "https://example.com/gallery")
    #expect(source.imageURL == "https://example.com/photo.jpg?size=2&crop=1")
    let header = BrowserImageSource.parse(html: "SourceURL:https://example.com/story\n<img src='https://cdn.example/image.png'>", pageURL: nil, imageURL: nil)
    #expect(header.pageURL == "https://example.com/story" && header.imageURL == "https://cdn.example/image.png")
    let pixelsOnly = BrowserImageSource.parse(html: nil, pageURL: nil, imageURL: nil)
    #expect(pixelsOnly.pageURL == nil && pixelsOnly.imageURL == nil)
    #expect(BrowserImageSource.parse(html: "<img src='javascript:alert(1)'>", pageURL: nil, imageURL: nil).imageURL == nil)
}

private func cachePreview(_ url: URL, transparent: Bool) throws {
    var pixels = [UInt8](repeating: 255, count: 128 * 128 * 4)
    var seed: UInt32 = 12345
    for i in 0..<(128 * 128) {
        for channel in 0..<3 {
            seed = seed &* 1664525 &+ 1013904223
            pixels[i * 4 + channel] = UInt8(truncatingIfNeeded: seed >> 24)
        }
    }
    if transparent { pixels[0] = 0; pixels[1] = 0; pixels[2] = 0; pixels[3] = 0 }
    let image = try pixels.withUnsafeMutableBytes { bytes in
        let context = try #require(CGContext(data: bytes.baseAddress, width: 128, height: 128, bitsPerComponent: 8,
            bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try #require(context.makeImage())
    }
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
}

@Test func correctionsThumbnailCompactionSavesSpaceAndPreservesTransparency() async throws {
    let fixture = try Fixture(); defer { fixture.clean() }
    let id = UUID(), transparentID = UUID()
    let png = fixture.root.appendingPathComponent("Thumbnails/\(id.uuidString).png")
    let alpha = fixture.root.appendingPathComponent("Thumbnails/\(transparentID.uuidString).png")
    try cachePreview(png, transparent: false); try cachePreview(alpha, transparent: true)
    let alphaBytes = try Data(contentsOf: alpha)
    let report = try await fixture.repository.optimizeThumbnailCache()
    #expect(report.converted == 1 && report.afterBytes < report.beforeBytes)
    #expect(ThumbnailCache.url(in: fixture.root, id: id).pathExtension == "jpg")
    #expect(!FileManager.default.fileExists(atPath: png.path))
    #expect(try Data(contentsOf: alpha) == alphaBytes)
    #expect(ThumbnailCache.url(in: fixture.root, id: transparentID) == alpha)
}
