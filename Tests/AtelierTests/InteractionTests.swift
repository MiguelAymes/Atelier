import AppKit
import SwiftUI
import Testing
@testable import Atelier
@testable import AtelierCore

private struct InteractionFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("AtelierInteractions-" + UUID().uuidString)
    let repository: LibraryRepository
    init() throws { repository = try LibraryRepository(root: root.appendingPathComponent("Library")) }
    func asset(_ name: String) async throws -> Asset {
        let source = root.appendingPathComponent(name + ".txt")
        try Data(name.utf8).write(to: source)
        return try #require(try await repository.importFile(source).asset)
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
}

private extension ImportOutcome {
    var asset: Asset? {
        switch self { case .imported(let asset), .duplicate(let asset), .repaired(let asset): asset }
    }
}

extension AtelierInteractionTests {
    @Test @MainActor func settingsRoutesPreserveAnOpenDraftAndResetAfterDismissal() throws {
        let fixture = try InteractionFixture(); defer { fixture.clean() }
        let model = LibraryModel(repository: fixture.repository)
        #expect(model.settingsSection == nil)
        model.openSettings(.organization)
        #expect(model.settingsSection == .organization)
        model.openSettings()
        #expect(model.settingsSection == .organization)
        model.settingsSection = nil
        model.openSettings()
        #expect(model.settingsSection == .importStorage)
        model.settingsSection = nil
        model.isOrganizing = true
        model.openSettings()
        #expect(model.settingsSection == nil)
    }

    @Test @MainActor func failedSettingsWriteLeavesSavedValuesIntactForRetry() async throws {
        let fixture = try InteractionFixture(); defer { fixture.clean() }
        let model = LibraryModel(repository: fixture.repository)
        let original = model.automationSettings
        var draft = original
        draft.categories = [" Art ", "art", "Books"]
        draft.colorSchemeName = "dark"
        let path = fixture.repository.root.appendingPathComponent("Automation.json")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        do {
            try await model.commitSettings(draft)
            Issue.record("Writing settings over a directory should fail")
        } catch {
            #expect(model.automationSettings == original)
        }
        try FileManager.default.removeItem(at: path)
        try await model.commitSettings(draft)
        let saved = try await fixture.repository.automationSettings()
        #expect(saved.categories == ["Art", "Books"])
        #expect(saved.colorSchemeName == "dark")
        #expect(model.automationSettings == saved)
        #expect(model.appearance == saved)
    }

    @Test func tagSuggestionsExcludeExistingVariantsAndRankPrefixes() {
        #expect(TagEditing.unique(["  Render ", "render", "", "RENDER", "Colour"]) == ["Render", "Colour"])
        #expect(TagEditing.suggestions(for: "re", from: ["Architecture", "Render", "RENDER", "Reference", "Red"], excluding: ["render"]) == ["Red", "Reference", "Architecture"])
        #expect(TagEditing.suggestions(for: "cafe", from: ["Café", "Cafe"], excluding: []) == ["Café"])
        #expect(TagEditing.suggestions(for: "", from: ["Red"], excluding: []).isEmpty)
    }

    @Test @MainActor func libraryUndoRestoresOnlyChangedFieldsAndPersists() async throws {
        let fixture = try InteractionFixture(); defer { fixture.clean() }
        var first = try await fixture.asset("First"), second = try await fixture.asset("Second")
        first.category = "Original"; first.tags = ["Render"]; second.category = "Other"
        try await fixture.repository.update(first); try await fixture.repository.update(second)
        let model = LibraryModel(repository: fixture.repository)
        model.assets = [first, second]
        model.assignCategory("New", to: [first.id, second.id])
        model.mutate(first.id) { $0.notes = "Keep this later note" }
        model.undoLastLibraryAction()
        #expect(model.assets[0].category == "Original")
        #expect(model.assets[1].category == "Other")
        #expect(model.assets[0].notes == "Keep this later note")
        #expect(model.libraryUndoActions.isEmpty)

        model.tagAssets([first.id], with: "render")
        #expect(model.libraryUndoActions.isEmpty) // existing casing is a no-op
        model.setTags(["Render", "New"], for: first.id)
        model.undoLastLibraryAction()
        #expect(model.assets[0].tags == ["Render"])
        let folder = UUID()
        model.fileAssets([first.id, second.id], into: folder)
        model.undoLastLibraryAction()
        #expect(model.assets.allSatisfy { !$0.folderIDs.contains(folder) })
        model.setRating(4, for: [first.id]); model.undoLastLibraryAction()
        #expect(model.assets[0].rating == 0)
        model.trashAssets([first.id])
        #expect(model.assets[0].isTrashed)
        model.undoLastLibraryAction()
        #expect(!model.assets[0].isTrashed)
        await model.finishSaving()
        let reopened = try LibraryRepository(root: fixture.repository.root)
        let saved = try #require(try await reopened.assets().first { $0.id == first.id })
        #expect(saved.category == "Original" && saved.notes == "Keep this later note")
        #expect(saved.tags == ["Render"] && saved.rating == 0 && saved.folderIDs.isEmpty)
        #expect(model.errorMessage == nil)
    }

    @Test @MainActor func reorderUndoKeepsNewImportsAndBoardUndoKeepsNotes() async throws {
        let fixture = try InteractionFixture(); defer { fixture.clean() }
        let a = try await fixture.asset("A"), b = try await fixture.asset("B"), c = try await fixture.asset("C")
        let model = LibraryModel(repository: fixture.repository)
        model.assets = [a, b]; model.sort = .custom; model.customOrder = [a.id, b.id]
        model.reorderSingleAssetToEnd(a.id)
        #expect(model.customOrder == [b.id, a.id])
        model.assets.append(c)
        model.undoLastLibraryAction()
        #expect(model.customOrder == [a.id, b.id, c.id])
        var board = Moodboard(name: "Test")
        board.items = [BoardItem(note: "Original", x: 300, y: 200, width: 250, height: 100)]
        model.moodboards = [board]
        model.arrangeMoodboard(board.id)
        model.moodboards[0].items[0].note = "Later note"
        model.moodboards[0].items.append(BoardItem(note: "New item"))
        model.undoLastLibraryAction()
        #expect(model.moodboards[0].items[0].x == 300 && model.moodboards[0].items[0].y == 200)
        #expect(model.moodboards[0].items[0].note == "Later note")
        #expect(model.moodboards[0].items.count == 2)
        await model.finishSaving()
        #expect(try await fixture.repository.customOrder() == [a.id, b.id, c.id])
        #expect(try await fixture.repository.moodboards().first?.items[0].note == "Later note")
    }

    @Test @MainActor func failedImportRetriesOnlyFailuresAndResolvesFeedback() async throws {
        let fixture = try InteractionFixture(); defer { fixture.clean() }
        let good = fixture.root.appendingPathComponent("Good.txt"), missing = fixture.root.appendingPathComponent("Missing.txt")
        try Data("Good".utf8).write(to: good)
        let model = LibraryModel(repository: fixture.repository)
        model.automationSettings.automaticOnImport = false
        await model.importURLs([good, missing])
        #expect(model.assets.count == 1)
        #expect(model.importState == .failure && model.feedbackState == .failure)
        #expect(model.retryImport != nil && !model.isImporting)
        try Data("Recovered".utf8).write(to: missing)
        try FileManager.default.removeItem(at: good) // retry must not revisit this successful source
        model.retryImport?()
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(10))
            if model.importState == .success { break }
        }
        #expect(model.assets.count == 2 && model.importState == .success)
        #expect(model.retryImport == nil && model.retryOperation == nil)
        await model.finishSaving()
    }

    @Test func viewSwitchAnchorAndRatingBounds() {
        let ids = (0..<4).map { _ in UUID() }
        let frames = Dictionary(uniqueKeysWithValues: ids.enumerated().map { index, id in
            (id, CGRect(x: 0, y: index * 64 - 100, width: 200, height: 64))
        })
        #expect(BrowserPosition.anchor(order: ids, selected: [ids[3]], frames: frames, height: 150) == ids[3])
        #expect(BrowserPosition.anchor(order: ids, selected: [UUID()], frames: frames, height: 150) == ids[1])
        #expect(BrowserPosition.anchor(order: [], selected: [], frames: frames, height: 150) == nil)
        #expect(RatingControl.value(at: -10) == 1)
        #expect(RatingControl.value(at: 80) == 4)
        #expect(RatingControl.value(at: 400) == 5)
    }
}
