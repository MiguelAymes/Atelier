import AtelierCore
import Foundation
import Testing

@Test func webPAndVideoImportsCreatePreviews() async throws {
    let environment = ProcessInfo.processInfo.environment
    guard let webP = environment["ATELIER_TEST_WEBP"],
          let gif = environment["ATELIER_TEST_GIF"],
          let mp4 = environment["ATELIER_TEST_MP4"],
          let webM = environment["ATELIER_TEST_WEBM"] else { return }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("AtelierMedia-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try LibraryRepository(root: root)
    for (path, kind) in [(webP, AssetKind.image), (gif, .image), (mp4, .video), (webM, .video)] {
        guard case .imported(let asset) = try await library.importFile(URL(fileURLWithPath: path)) else {
            Issue.record("Expected a new media import: \(path)")
            continue
        }
        #expect(asset.kind == kind)
        #expect(FileManager.default.fileExists(atPath: library.thumbnailURL(for: asset).path))
        if path == webP { #expect(asset.width == 256 && asset.height == 256) }
    }
}
