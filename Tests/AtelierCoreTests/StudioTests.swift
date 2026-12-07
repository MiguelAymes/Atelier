import Foundation
import Testing
import ImageIO
import UniformTypeIdentifiers
@testable import AtelierCore

@Test func studioMetadataRoundTripsAndOldAssetsDecode() async throws {
    let fixture = try Fixture(); defer { fixture.clean() }
    let outcome = try await fixture.repository.importFile(fixture.file("reference.txt"))
    guard case .imported(var asset) = outcome else { Issue.record("Expected import"); return }
    let legacy = try JSONEncoder().encode(asset)
    let old = try JSONDecoder().decode(Asset.self, from: legacy)
    #expect(old.sourcePageURL == nil && old.stackID == nil && old.reviewDecision == nil)
    asset.sourcePageURL = "https://example.com/portfolio"
    asset.sourceImageURL = "https://example.com/image.jpg"
    asset.creator = "Photographer"
    asset.usageNotes = "Client approved"
    asset.stackID = UUID(); asset.isStackCover = true; asset.reviewDecision = "keep"
    try await fixture.repository.update(asset)
    let reopened = try LibraryRepository(root: fixture.root)
    let saved = try #require(try await reopened.assets().first)
    #expect(saved == asset)
}

@Test func studioMoodboardsPersistLayoutAndNotes() async throws {
    let fixture = try Fixture(); defer { fixture.clean() }
    var board = Moodboard(name: "Client direction")
    board.backgroundHex = "#213547"
    board.items = [BoardItem(assetID: UUID(), note: "Warm tones", x: 120, y: 80, width: 360, height: 240), BoardItem(note: "Opening scene")]
    try await fixture.repository.saveMoodboards([board])
    let reopened = try LibraryRepository(root: fixture.root)
    #expect(try await reopened.moodboards() == [board])
}

@Test func studioSimilarityFindsDifferentEncodings() async throws {
    let fixture = try Fixture(); defer { fixture.clean() }
    let png = try fixture.image()
    let source = try #require(CGImageSourceCreateWithURL(png as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let jpeg = fixture.input.appendingPathComponent("Alternate.jpg")
    let destination = try #require(CGImageDestinationCreateWithURL(jpeg as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    _ = try await fixture.repository.importFile(png)
    _ = try await fixture.repository.importFile(jpeg)
    let assets = try await fixture.repository.assets()
    #expect(assets.count == 2)
    let pairs = try await fixture.repository.similarImages(in: assets)
    #expect(pairs.count == 1)
    #expect(pairs.first?.exact == false)
    var trashed = assets[0]; trashed.isTrashed = true
    #expect(try await fixture.repository.similarImages(in: [trashed, assets[1]]).isEmpty)
}

@MainActor @Test func studioBoardExportsPNGAndPDF() async throws {
    let fixture = try Fixture(); defer { fixture.clean() }
    let source = try fixture.image()
    _ = try await fixture.repository.importFile(source)
    let assets = try await fixture.repository.assets()
    let asset = try #require(assets.first)
    var board = Moodboard(name: "Export check")
    board.items = [BoardItem(assetID: asset.id, note: "Terracotta", x: 70, y: 80, width: 320, height: 240), BoardItem(note: "Art direction", x: 500, y: 100)]
    board.backgroundHex = "#213547"
    let png = fixture.directory.appendingPathComponent("Board.png")
    let pdf = fixture.directory.appendingPathComponent("Board.pdf")
    try BoardExporter.write(board, assets: assets, repository: fixture.repository, to: png, pdf: false)
    try BoardExporter.write(board, assets: assets, repository: fixture.repository, to: pdf, pdf: true)
    let pngSource = try #require(CGImageSourceCreateWithURL(png as CFURL, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(pngSource, 0, nil))
    #expect(image.width == 1600 && image.height == 1000)
    // Inspect encoded sRGB samples directly. NSBitmapImageRep.colorAt
    // returns a calibrated NSColor even when the bitmap is tagged sRGB.
    let pixels = try #require(image.dataProvider?.data) as Data
    #expect(Array(pixels.prefix(4)) == [33, 53, 71, 255])
    let document = try #require(CGPDFDocument(pdf as CFURL))
    #expect(document.numberOfPages == 1)
    #expect(document.page(at: 1)?.getBoxRect(.mediaBox).width == 1600)
}

@Test(arguments: [1, 2, 3, 7, 16, 40, 120])
func studioAutomaticLayoutStaysInsideCanvas(count: Int) {
    let ids = (0..<count).map { _ in UUID() }
    let ratios = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, [0.45, 0.75, 1, 1.5, 2.4][$0.offset % 5]) })
    var board = Moodboard(name: "Layout")
    board.addImages(ids, aspectRatios: ratios)
    #expect(board.items.count == count)
    for (i, item) in board.items.enumerated() {
        #expect(item.width.isFinite && item.height.isFinite && item.width > 0 && item.height > 0)
        #expect(item.x >= 24 && item.y >= 24)
        #expect(item.x + item.width <= 1576.001 && item.y + item.height <= 976.001)
        let rect = CGRect(x: item.x, y: item.y, width: item.width, height: item.height)
        for other in board.items.dropFirst(i + 1) {
            #expect(!rect.intersects(CGRect(x: other.x, y: other.y, width: other.width, height: other.height)))
        }
    }
    let top = board.items.map(\.y).min() ?? 0
    let bottom = board.items.map { $0.y + $0.height }.max() ?? 0
    #expect(abs(top + bottom - 1000) < 0.01)
    for item in board.items {
        #expect(abs(item.width / item.height - (ratios[item.assetID!] ?? 1)) < 0.00001)
    }
}

@Test func studioAddingRepeatedImagesSkipsDuplicatesAndKeepsNotes() {
    let a = UUID(), b = UUID(), c = UUID()
    var board = Moodboard(name: "Stack board")
    #expect(board.addImages([a, b, a], aspectRatios: [:]) == 2)
    board.items[0].note = "Keep this caption"
    let originalID = board.items[0].id
    #expect(board.addImages([a, b, c], aspectRatios: [:]) == 1)
    #expect(board.items.compactMap(\.assetID) == [a, b, c])
    #expect(board.items[0].id == originalID && board.items[0].note == "Keep this caption")
}

@Test func studioLayoutKeepsExtremeImageRatiosAndReadsOldBoards() throws {
    let ids = (0..<5).map { _ in UUID() }
    let ratios = Dictionary(uniqueKeysWithValues: zip(ids, [0.05, 0.2, 1.3, 4, 20]))
    var board = Moodboard(name: "Real proportions")
    board.addImages(ids, aspectRatios: ratios)
    for item in board.items { #expect(abs(item.width / item.height - ratios[item.assetID!]!) < 0.00001) }
    let old = try JSONDecoder().decode(Moodboard.self, from: JSONEncoder().encode(board))
    #expect(old.backgroundHex == nil)
    #expect(old.backgroundRGB.red > 0.9)
    board.backgroundHex = "#000000"
    #expect(board.usesLightText)
}

@Test func studioExportReportsFallbackAndPreservesDestinationOnMissingImages() async throws {
    let fixture = try Fixture(); defer { fixture.clean() }
    let source = try fixture.image()
    guard case .imported(let asset) = try await fixture.repository.importFile(source, reference: true) else {
        Issue.record("Expected reference import"); return
    }
    var board = Moodboard(name: "Missing original")
    board.items = [BoardItem(assetID: asset.id, note: "Image caption", x: 70, y: 80, width: 320, height: 240),
                   BoardItem(note: "Art direction\nA note on the board", x: 500, y: 100, width: 400, height: 150)]
    let output = fixture.directory.appendingPathComponent("Board.png")
    let report = try await Task.detached {
        try BoardExporter.write(board, assets: [asset], repository: fixture.repository, to: output, pdf: false)
    }.value
    #expect(report.thumbnailNames.isEmpty)
    try FileManager.default.removeItem(at: source)
    let fallback = try BoardExporter.write(board, assets: [asset], repository: fixture.repository, to: output, pdf: false)
    #expect(fallback.thumbnailNames == [asset.name])
    try Data(contentsOf: output).write(to: FileManager.default.temporaryDirectory.appendingPathComponent("Atelier-board-export-review.png"))
    let before = try Data(contentsOf: output)
    ThumbnailCache.remove(in: fixture.root, id: asset.id)
    do {
        try BoardExporter.write(board, assets: [asset], repository: fixture.repository, to: output, pdf: false)
        Issue.record("Expected missing-image error")
    } catch BoardExportError.missingImages(let names) { #expect(names == [asset.name]) }
    #expect(try Data(contentsOf: output) == before)
}

@Test func rasterLoaderPreservesDimensionsAndBoundsExportDecode() throws {
    let fixture = try Fixture(); defer { fixture.clean() }
    let source = try fixture.image()
    let full = try #require(RasterImage.load(source))
    #expect(full.image.width == 1200 && full.image.height == 800)
    let reduced = try #require(RasterImage.load(source, maxPixelSize: 200))
    #expect(max(reduced.image.width, reduced.image.height) == 200)
    #expect(RasterImage.load(fixture.directory.appendingPathComponent("missing.jpg")) == nil)
}
