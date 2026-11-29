import Foundation
import Testing
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
@testable import AtelierCore

private func sRGBSpace() -> CGColorSpace { CGColorSpace(name: CGColorSpace.sRGB)! }

private func quadrantImage() throws -> CGImage {
    let context = try #require(CGContext(data: nil, width: 400, height: 400, bitsPerComponent: 8,
        bytesPerRow: 0, space: sRGBSpace(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let colors: [(CGFloat, CGFloat, CGFloat)] = [(1, 0, 0), (0, 1, 0), (0, 0, 1), (1, 1, 0)]
    for (index, rgb) in colors.enumerated() {
        context.setFillColor(CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
        context.fill(CGRect(x: CGFloat(index % 2) * 200, y: CGFloat(index / 2) * 200, width: 200, height: 200))
    }
    return try #require(context.makeImage())
}

private func flatImage(red: CGFloat, green: CGFloat, blue: CGFloat) throws -> CGImage {
    let context = try #require(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8,
        bytesPerRow: 0, space: sRGBSpace(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
    return try #require(context.makeImage())
}

private func channels(_ hex: String) -> (Int, Int, Int)? {
    let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard raw.count == 6, let value = UInt64(raw, radix: 16) else { return nil }
    return (Int((value >> 16) & 255), Int((value >> 8) & 255), Int(value & 255))
}

@Test func extractsOneSwatchPerDistinctRegion() throws {
    let hexes = DominantColors.extract(from: try quadrantImage())
    #expect(hexes.count == 4)
    #expect(hexes.count <= 6)
    let expected = ["#FF0000", "#00FF00", "#0000FF", "#FFFF00"]
    for target in expected {
        let wanted = try #require(channels(target))
        #expect(hexes.contains { hex in
            guard let got = channels(hex) else { return false }
            return abs(got.0 - wanted.0) <= 3 && abs(got.1 - wanted.1) <= 3 && abs(got.2 - wanted.2) <= 3
        }, "Expected a swatch near \(target), got \(hexes)")
    }
}

@Test func mergesNearIdenticalShadesIntoOneSwatch() throws {
    // Two grays 5/255 apart across a split image: visually the same color,
    // so the ΔE rule must collapse them into a single swatch.
    let left = try #require(flatImage(red: 128 / 255, green: 128 / 255, blue: 128 / 255).copy())
    let context = try #require(CGContext(data: nil, width: 400, height: 100, bitsPerComponent: 8,
        bytesPerRow: 0, space: sRGBSpace(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(left, in: CGRect(x: 0, y: 0, width: 200, height: 100))
    context.setFillColor(CGColor(srgbRed: 133 / 255, green: 133 / 255, blue: 133 / 255, alpha: 1))
    context.fill(CGRect(x: 200, y: 0, width: 200, height: 100))
    let image = try #require(context.makeImage())
    #expect(DominantColors.extract(from: image).count == 1)
}

@Test func flatImageYieldsASingleAccurateSwatch() throws {
    let hexes = DominantColors.extract(from: try flatImage(red: 0.65, green: 0.3, blue: 0.2))
    #expect(hexes.count == 1)
    let first = try #require(hexes.first)
    let got = try #require(channels(first))
    #expect(abs(got.0 - 166) <= 2 && abs(got.1 - 77) <= 2 && abs(got.2 - 51) <= 2)
}

@Test func importStoresSwatchColors() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.image()
    guard case .imported(let asset) = try await fixture.repository.importFile(source) else {
        Issue.record("Import failed"); return
    }
    let hexes = try #require(asset.colorHexes)
    #expect(!hexes.isEmpty)
    #expect(hexes.count <= 12)
    let got = try #require(channels(hexes[0]))
    #expect(abs(got.0 - 166) <= 2 && abs(got.1 - 77) <= 2 && abs(got.2 - 51) <= 2)
}
