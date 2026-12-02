import Foundation
import Testing
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import PDFKit
@testable import AtelierCore

struct Fixture {
    let directory: URL
    let root: URL
    let input: URL
    let repository: LibraryRepository

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AtelierTests-" + UUID().uuidString)
        root = directory.appendingPathComponent("Library")
        input = directory.appendingPathComponent("Source")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        repository = try LibraryRepository(root: root)
    }

    func file(_ name: String, contents: String = "a reference worth keeping") throws -> URL {
        let url = input.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    func image() throws -> URL {
        let url = input.appendingPathComponent("Terracotta.png")
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.65, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    func clean() { try? FileManager.default.removeItem(at: directory) }
}

@Test func importCopiesOriginalAndSurvivesReopening() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.file("Reference.txt")
    let original = try Data(contentsOf: source)
    guard case .imported(let asset) = try await fixture.repository.importFile(source) else {
        Issue.record("First import was unexpectedly a duplicate"); return
    }
    #expect(try Data(contentsOf: source) == original)
    #expect(try Data(contentsOf: fixture.repository.fileURL(for: asset)) == original)
    try FileManager.default.removeItem(at: source)
    let reopened = try LibraryRepository(root: fixture.root)
    let stored = try await reopened.assets()
    #expect(stored.count == 1)
    #expect(stored.first?.id == asset.id)
    #expect(try Data(contentsOf: reopened.fileURL(for: asset)) == original)
}

@Test func detectsSameContentsUnderDifferentNamesIncludingTrash() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.file("First.txt")
    guard case .imported(var asset) = try await fixture.repository.importFile(source) else { Issue.record("Import failed"); return }
    asset.isTrashed = true
    try await fixture.repository.update(asset)
    let other = try fixture.file("Renamed.txt")
    guard case .duplicate(let duplicate) = try await fixture.repository.importFile(other) else {
        Issue.record("Content duplicate was copied again"); return
    }
    #expect(duplicate.id == asset.id)
    #expect(duplicate.isTrashed)
    #expect(try await fixture.repository.assets().count == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.appendingPathComponent("Originals").path).count == 1)
}

@Test func reimportRepairsMissingManagedImageAndThumbnail() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.image()
    guard case .imported(var asset) = try await fixture.repository.importFile(source) else {
        Issue.record("Initial image import failed"); return
    }
    asset.isTrashed = true
    try await fixture.repository.update(asset)
    let managed = fixture.repository.fileURL(for: asset)
    let thumbnail = fixture.repository.thumbnailURL(for: asset)
    try FileManager.default.removeItem(at: managed)
    try FileManager.default.removeItem(at: thumbnail)
    guard case .repaired(let recovered) = try await fixture.repository.importFile(source) else {
        Issue.record("Reimport did not repair the missing files"); return
    }
    #expect(recovered.id == asset.id)
    #expect(recovered.isTrashed)
    #expect(try Data(contentsOf: managed) == Data(contentsOf: source))
    #expect(FileManager.default.fileExists(atPath: thumbnail.path))
    #expect(try await fixture.repository.assets().count == 1)
}

@Test func metadataFoldersAndTrashPersist() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let folder = try await fixture.repository.createFolder(name: "  Architecture  ")
    let second = try await fixture.repository.createFolder(name: "Materials")
    let source = try fixture.file("Facade.txt")
    guard case .imported(var asset) = try await fixture.repository.importFile(source, folderID: folder.id) else {
        Issue.record("Import failed"); return
    }
    asset.name = "Courtyard study"
    asset.tags = [" stone ", "warm", "stone", ""]
    asset.notes = "Afternoon light on the facade"
    asset.rating = 9
    asset.isFavorite = true
    asset.isTrashed = true
    asset.folderIDs.insert(second.id)
    try await fixture.repository.update(asset)
    let reopened = try LibraryRepository(root: fixture.root)
    let stored = try #require(try await reopened.assets().first)
    #expect(stored.name == "Courtyard study")
    #expect(stored.tags == ["stone", "warm"])
    #expect(stored.rating == 5)
    #expect(stored.isFavorite && stored.isTrashed)
    #expect(stored.folderIDs == [folder.id, second.id])
    #expect(try await reopened.folders().count == 2)
    #expect(folder.name == "Architecture")
    var restored = stored
    restored.isTrashed = false
    try await reopened.update(restored)
    #expect(try await reopened.assets().first?.isTrashed == false)
}

@Test func generatesBoundedThumbnailAndKeepsImageDimensions() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let image = try fixture.image()
    guard case .imported(let asset) = try await fixture.repository.importFile(image) else { Issue.record("Import failed"); return }
    #expect(asset.kind == .image)
    #expect(asset.width == 1200 && asset.height == 800)
    let thumbnail = try #require(CGImageSourceCreateWithURL(fixture.repository.thumbnailURL(for: asset) as CFURL, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(thumbnail, 0, nil) as? [CFString: Any])
    #expect(properties[kCGImagePropertyPixelWidth] as? Int == 640)
    #expect((properties[kCGImagePropertyPixelHeight] as? Int ?? 0) <= 640)
}

@Test func searchMatchesAllWordsAcrossMetadata() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    guard case .imported(var asset) = try await fixture.repository.importFile(fixture.file("Reference.txt")) else {
        Issue.record("Import failed"); return
    }
    asset.tags = ["Architecture"]
    asset.notes = "Soft afternoon light"
    #expect(asset.matches("architecture LIGHT"))
    #expect(asset.matches("reference"))
    #expect(asset.matches("   "))
    #expect(!asset.matches("architecture ocean"))
}

@Test func exportIsByteExactAndCannotOverwriteExistingFiles() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.file("Original.txt")
    guard case .imported(let asset) = try await fixture.repository.importFile(source) else { Issue.record("Import failed"); return }
    let export = fixture.directory.appendingPathComponent("Export.txt")
    try await fixture.repository.export(asset, to: export)
    #expect(try Data(contentsOf: export) == Data(contentsOf: source))
    let protected = try fixture.file("Protected.txt", contents: "keep me")
    await #expect(throws: (any Error).self) { try await fixture.repository.export(asset, to: protected) }
    #expect(try String(contentsOf: protected, encoding: .utf8) == "keep me")
}

@Test func rejectsDirectorySymlinkAndBlankFolderWithoutCreatingAssets() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    await #expect(throws: (any Error).self) { try await fixture.repository.importFile(fixture.input) }
    let source = try fixture.file("Original.txt")
    let link = fixture.input.appendingPathComponent("Link.txt")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
    await #expect(throws: (any Error).self) { try await fixture.repository.importFile(link) }
    await #expect(throws: (any Error).self) { try await fixture.repository.createFolder(name: "   ") }
    #expect(try await fixture.repository.assets().isEmpty)
    #expect(try await fixture.repository.folders().isEmpty)
}

@Test func purgeRemovesRowOriginalThumbnailAndFreesDigest() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.image()
    guard case .imported(let asset) = try await fixture.repository.importFile(source) else {
        Issue.record("Import failed"); return
    }
    let original = fixture.repository.fileURL(for: asset)
    let thumbnail = fixture.repository.thumbnailURL(for: asset)
    try Data("placeholder".utf8).write(to: thumbnail)
    #expect(FileManager.default.fileExists(atPath: original.path))
    #expect(FileManager.default.fileExists(atPath: thumbnail.path))

    var trashed = asset
    trashed.isTrashed = true
    try await fixture.repository.update(trashed)
    try await fixture.repository.purgeAssets(ids: [asset.id])

    #expect(try await fixture.repository.assets().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: original.path))
    #expect(!FileManager.default.fileExists(atPath: thumbnail.path))
    // The digest is freed, so the same file can be imported again.
    guard case .imported(let reimported) = try await fixture.repository.importFile(source) else {
        Issue.record("Re-import after purge was unexpectedly a duplicate"); return
    }
    #expect(reimported.id != asset.id)
    #expect(try await fixture.repository.assets().count == 1)
}

@Test func purgeToleratesUnknownIdsAndPartialFileState() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.file("Purge.txt")
    guard case .imported(let asset) = try await fixture.repository.importFile(source) else {
        Issue.record("Import failed"); return
    }
    // Original already missing (crash recovery scenario) and a bogus id mixed in.
    try FileManager.default.removeItem(at: fixture.repository.fileURL(for: asset))
    try await fixture.repository.purgeAssets(ids: [UUID(), asset.id])
    #expect(try await fixture.repository.assets().isEmpty)
}

@Test func referenceImportSkipsCopyAndPurgeLeavesFileUntouched() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source = try fixture.image()
    let original = try Data(contentsOf: source)
    guard case .imported(let asset) = try await fixture.repository.importFile(source, reference: true) else {
        Issue.record("Import failed"); return
    }
    #expect(asset.originalPath == source.path)
    // Nothing was copied into the library — only the thumbnail exists.
    let originals = try FileManager.default.contentsOfDirectory(
        at: fixture.root.appendingPathComponent("Originals"), includingPropertiesForKeys: nil)
    #expect(originals.isEmpty)
    #expect(try Data(contentsOf: fixture.repository.thumbnailURL(for: asset)).count > 0)
    #expect(try Data(contentsOf: fixture.repository.fileURL(for: asset)) == original)
    // A second import of the same file is a duplicate, never a copy.
    guard case .duplicate = try await fixture.repository.importFile(source, reference: true) else {
        Issue.record("Expected duplicate"); return
    }
    // Purge forgets the entry and thumbnail but the referenced file survives.
    var trashed = asset
    trashed.isTrashed = true
    try await fixture.repository.update(trashed)
    try await fixture.repository.purgeAssets(ids: [asset.id])
    #expect(try await fixture.repository.assets().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: fixture.repository.thumbnailURL(for: asset).path))
    #expect(try Data(contentsOf: source) == original)
}

@Test func reimportRelinksReferenceWhoseFileWentMissing() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let first = try fixture.file("Link.txt")
    guard case .imported(let asset) = try await fixture.repository.importFile(first, reference: true) else {
        Issue.record("Import failed"); return
    }
    // The recorded file disappears; the same bytes reappear elsewhere.
    try FileManager.default.removeItem(at: first)
    let second = try fixture.file("Relocated.txt")
    guard case .repaired(let relinked) = try await fixture.repository.importFile(second, reference: true) else {
        Issue.record("Expected repaired re-link"); return
    }
    #expect(relinked.id == asset.id)
    #expect(relinked.originalPath == second.path)
    #expect(try await fixture.repository.assets().count == 1)
}

@Test func pdfImportUsesFirstPageAsThumbnail() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let pdfURL = fixture.input.appendingPathComponent("Doc.pdf")
    let document = PDFDocument()
    let page = PDFPage()
    page.setBounds(CGRect(x: 0, y: 0, width: 400, height: 300), for: .mediaBox)
    document.insert(page, at: 0)
    #expect(document.write(to: pdfURL))

    guard case .imported(let asset) = try await fixture.repository.importFile(pdfURL) else {
        Issue.record("Import failed"); return
    }
    #expect(asset.kind == .document)
    #expect(asset.width == 400)
    #expect(asset.height == 300)
    // The first page's palette feeds the color filter.
    #expect((asset.colorHexes ?? []).count >= 1)
    let thumbnail = fixture.repository.thumbnailURL(for: asset)
    #expect(FileManager.default.fileExists(atPath: thumbnail.path))
    #expect(try Data(contentsOf: thumbnail).count > 0)
    // Older PDF entries predate page thumbnails. Rebuild one when it is absent.
    try FileManager.default.removeItem(at: thumbnail)
    #expect(await fixture.repository.repairThumbnail(for: asset))
    #expect(try Data(contentsOf: thumbnail).count > 0)
}

@Test func smartFoldersRoundTripThroughTheDatabase() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    var folder = SmartFolder(name: "Poster refs", query: "poster", kindRawValue: "image",
        colorHex: "#4C634D", grayscale: false, tags: ["brutalism", "swiss"], matchAllTags: false, minRating: 3)
    try await fixture.repository.saveSmartFolder(folder)
    var loaded = try await fixture.repository.smartFolders()
    #expect(loaded == [folder])

    folder.name = "Poster references"
    folder.matchAllTags = true
    try await fixture.repository.saveSmartFolder(folder)
    loaded = try await fixture.repository.smartFolders()
    #expect(loaded.count == 1)
    #expect(loaded.first?.name == "Poster references")
    #expect(loaded.first?.matchAllTags == true)

    try await fixture.repository.deleteSmartFolder(id: folder.id)
    #expect(try await fixture.repository.smartFolders().isEmpty)
}
