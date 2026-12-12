import Foundation
import Testing
@testable import Atelier
@testable import AtelierCore

extension AtelierInteractionTests {
    @Test @MainActor func watchedFolderLoopImportsNewFilesAndScopesThemWithoutStealingSelection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AtelierWatchModel-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = root.appendingPathComponent("Input")
        try FileManager.default.createDirectory(at: input, withIntermediateDirectories: true)
        let repository = try LibraryRepository(root: root.appendingPathComponent("Library"))
        let folder = WatchedFolder(url: input)
        _ = try await repository.addWatchedFolders([folder])
        let model = LibraryModel(repository: repository)
        let sentinel = UUID(); model.selectedIDs = [sentinel]
        let source = input.appendingPathComponent("new.txt")
        try Data("new inspiration".utf8).write(to: source)
        await model.startWatchingFolders()
        for _ in 0..<80 {
            if !model.assets.isEmpty { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.assets.count == 1)
        #expect(model.selectedIDs == [sentinel])
        model.scope = .watched(folder.id)
        #expect(model.visibleAssets.count == 1)
        #expect(model.count(for: .watched(folder.id)) == 1)
        #expect(model.title == "Input")
        // A live edit is preserved by the scan's source-only merge.
        let asset = try #require(model.assets.first)
        model.mutate(asset.id) { $0.notes = "Edited while watching" }
        await model.finishSaving()
        try FileManager.default.removeItem(at: source)
        await model.scanWatchedFolders()
        #expect(model.assets.first?.sourceMissing == true)
        #expect(model.assets.first?.notes == "Edited while watching")
        await model.prepareToQuit()
        #expect(model.folderWatchTask?.isCancelled == true)
        #expect(model.watchedFolderError == nil)
    }
}
