import CoreGraphics
import Foundation
import Testing
@testable import AtelierCore

@Test(arguments: ["svg", "AI"])
func vectorImportsRenderWithoutChangingOriginals(_ ext: String) async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let url = fixture.input.appendingPathComponent("Artwork." + ext)
    if ext == "svg" {
        try Data("""
        <svg xmlns="http://www.w3.org/2000/svg" width="240" height="120" viewBox="0 0 240 120">
          <path fill="#ff0000" d="M0 0h240v120H0z"/>
        </svg>
        """.utf8).write(to: url)
    } else {
        // Illustrator's PDF-compatible storage, with two distinct artboards.
        var box = CGRect(x: 0, y: 0, width: 240, height: 120)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        for color in [CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1), CGColor(gray: 0, alpha: 1)] {
            context.beginPDFPage(nil)
            context.setFillColor(color)
            context.fill(box)
            context.endPDFPage()
        }
        context.closePDF()
    }
    let bytes = try Data(contentsOf: url)
    guard case .imported(let asset) = try await fixture.repository.importFile(url) else {
        Issue.record("Expected a new vector import"); return
    }
    #expect(asset.kind == .image)
    #expect(asset.width == 240 && asset.height == 120)
    #expect(try Data(contentsOf: fixture.repository.fileURL(for: asset)) == bytes)
    let thumbURL = fixture.repository.thumbnailURL(for: asset)
    let thumb = try #require(RasterImage.load(thumbURL))
    #expect(max(thumb.image.width, thumb.image.height) <= 640)
    // Verify visible content, not merely that the decoder returned an image.
    #expect(asset.colorHexes?.contains(where: { $0.uppercased() == "#FF0000" }) == true)
    let analysisImage = try #require(RasterImage.load(url, maxPixelSize: 1536))
    #expect(analysisImage.image.width == 1536 && analysisImage.image.height == 768)
    let prepared = try AssetAnalyzer.imageForAnalysis(at: url)
    #expect(prepared.width == 1536 && prepared.height == 768)
    let viewerImage = try #require(RasterImage.load(url))
    #expect(viewerImage.image.width == 4096 && viewerImage.image.height == 2048)
    ThumbnailCache.remove(in: fixture.root, id: asset.id)
    #expect(await fixture.repository.repairThumbnail(for: asset))
    let export = fixture.input.appendingPathComponent("Export." + ext)
    try await fixture.repository.export(asset, to: export)
    #expect(try Data(contentsOf: export) == bytes)
}

@Test func transparentSVGRemainsVisibleForAI() throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let url = try fixture.file("Black-on-transparent.svg", contents: """
    <svg xmlns="http://www.w3.org/2000/svg" width="100" height="100">
      <path fill="black" d="M25 25h50v50H25z"/>
    </svg>
    """)
    let preview = try #require(RasterImage.load(url, maxPixelSize: 100))
    #expect(DominantColors.extract(from: preview.image) == ["#000000"])
    let input = try AssetAnalyzer.imageForAnalysis(at: url)
    let colors = DominantColors.extract(from: input)
    #expect(colors.contains("#000000"))
    #expect(colors.contains("#FFFFFF"))
}

@Test func illustratorWithoutPDFPreviewKeepsOriginalAndExplainsHowToFixIt() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.file("Legacy.ai", contents: "%!PS-Adobe-3.0\n%%Creator: Adobe Illustrator\nshowpage")
    guard case .imported(let asset) = try await fixture.repository.importFile(source) else {
        Issue.record("Expected a new Illustrator import"); return
    }
    #expect(RasterImage.load(source) == nil)
    #expect(try Data(contentsOf: fixture.repository.fileURL(for: asset)) == Data(contentsOf: source))
    do {
        _ = try await AssetAnalyzer().analyze(asset: asset, fileURL: source, settings: AutomationSettings())
        Issue.record("Expected an actionable preview error")
    } catch AnalysisError.illustratorPreviewUnavailable {
        // Expected: do not send an empty or unrelated preview to the model.
    }
}
