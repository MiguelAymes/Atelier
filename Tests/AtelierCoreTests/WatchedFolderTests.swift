import Foundation
import Testing
@testable import AtelierCore

private func settle(_ repository: LibraryRepository, folderID: UUID? = nil, limit: Int = 32) async throws -> WatchedScanReport {
    let now = Date().addingTimeInterval(10)
    _ = try await repository.scanWatchedFolders(folderID: folderID, now: now, limit: limit)
    return try await repository.scanWatchedFolders(folderID: folderID, now: now, limit: limit)
}

@Test func watchedFoldersImportMultipleSourcesDeduplicateAndPersist() async throws {
    let f = try Fixture(); defer { f.clean() }
    let second = f.directory.appendingPathComponent("Second")
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
    let first = try f.file("one.txt", contents: "shared")
    try Data("shared".utf8).write(to: second.appendingPathComponent("copy.txt"))
    try Data("different".utf8).write(to: second.appendingPathComponent("other.txt"))
    let a = WatchedFolder(url: f.input), b = WatchedFolder(url: second)
    _ = try await f.repository.addWatchedFolders([a, b])
    let report = try await settle(f.repository)
    let assets = try await f.repository.assets()
    #expect(assets.count == 2)
    let shared = try #require(assets.first { $0.watchedSources?.contains { $0.path == WatchedFolder.canonicalURL(first).path } == true })
    #expect(shared.watchedSources?.count == 2)
    #expect(report.folders.allSatisfy { $0.lastError == nil && $0.pendingCount == 0 })
    #expect(report.folders.first { $0.id == a.id }?.assetCount == 1)
    #expect(report.folders.first { $0.id == b.id }?.assetCount == 2)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.root.appendingPathComponent("Originals").path).isEmpty)
    let reopened = try LibraryRepository(root: f.root)
    #expect(try await reopened.watchedFolders().count == 2)
    let unchanged = try await settle(reopened)
    #expect(unchanged.changedAssets.isEmpty)
    #expect(try await reopened.assets().count == 2)
}

@Test func watchedFilesWaitForStableObservationsAndIgnorePartialFiles() async throws {
    let f = try Fixture(); defer { f.clean() }
    let source = try f.file("copying.txt", contents: "first")
    _ = try f.file("unfinished.part", contents: "not ready")
    _ = try f.file(".hidden.txt", contents: "hidden")
    let link = f.input.appendingPathComponent("alias.txt")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
    _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.input)])
    let now = Date().addingTimeInterval(10)
    let first = try await f.repository.scanWatchedFolders(now: now)
    #expect(first.folders[0].pendingCount == 1)
    #expect(try await f.repository.assets().isEmpty)
    try Data("second, still copying".utf8).write(to: source)
    _ = try await f.repository.scanWatchedFolders(now: now)
    #expect(try await f.repository.assets().isEmpty)
    _ = try await f.repository.scanWatchedFolders(now: now)
    #expect(try await f.repository.assets().count == 1)
    #expect(try Data(contentsOf: source) == Data("second, still copying".utf8))
}

@Test func watchedRenamesAndContentChangesKeepIdentityAndAnnotations() async throws {
    let f = try Fixture(); defer { f.clean() }
    let source = try f.file("before.txt", contents: "first version")
    _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.input)])
    _ = try await settle(f.repository)
    var original = try #require(try await f.repository.assets().first)
    original.name = "My title"; original.notes = "Keep this"; original.tags = ["Reference"]; original.rating = 5
    try await f.repository.update(original)
    let renamed = f.input.appendingPathComponent("after.txt")
    try FileManager.default.moveItem(at: source, to: renamed)
    _ = try await settle(f.repository)
    let moved = try #require(try await f.repository.assets().first)
    #expect(moved.id == original.id && moved.originalPath == WatchedFolder.canonicalURL(renamed).path)
    #expect(moved.notes == "Keep this" && moved.name == "My title" && moved.tags == ["Reference"])
    #expect(moved.watchedSources?.count == 1 && moved.sourceMissing == false)
    try Data("an updated and longer version".utf8).write(to: renamed)
    _ = try await settle(f.repository)
    let refreshed = try #require(try await f.repository.assets().first)
    #expect(refreshed.id == original.id && refreshed.digest != original.digest && refreshed.byteCount != original.byteCount)
    #expect(refreshed.notes == "Keep this" && refreshed.rating == 5 && refreshed.name == "My title")
    // The digest index must change too, allowing an old version elsewhere.
    let old = try f.file("old-version.txt", contents: "first version")
    guard case .imported = try await f.repository.importFile(old) else { Issue.record("Digest index was stale"); return }
    #expect(try await f.repository.assets().count == 2)
    // A queued old inspector snapshot must not undo the refreshed source.
    original.notes = "A later inspector edit"
    try await f.repository.update(original)
    let saved = try #require(try await f.repository.assets().first { $0.id == original.id })
    #expect(saved.digest == refreshed.digest && saved.originalPath == WatchedFolder.canonicalURL(renamed).path)
    #expect(saved.notes == "A later inspector edit")
}

@Test func watchedMissingAndUnavailableSourcesNeverDeleteEntries() async throws {
    let f = try Fixture(); defer { f.clean() }
    let source = try f.file("reference.txt")
    let folder = WatchedFolder(url: f.input)
    _ = try await f.repository.addWatchedFolders([folder]); _ = try await settle(f.repository)
    let original = try #require(try await f.repository.assets().first)
    try FileManager.default.removeItem(at: source)
    let missing = try await settle(f.repository)
    #expect(missing.folders[0].missingCount == 1)
    #expect(try await f.repository.assets().first?.sourceMissing == true)
    try Data("a reference worth keeping".utf8).write(to: source)
    _ = try await settle(f.repository)
    #expect(try await f.repository.assets().first?.id == original.id)
    #expect(try await f.repository.assets().first?.sourceMissing == false)
    let movedRoot = f.directory.appendingPathComponent("Moved")
    try FileManager.default.moveItem(at: f.input, to: movedRoot)
    let unavailable = try await f.repository.scanWatchedFolders()
    #expect(unavailable.folders[0].isUnavailable)
    #expect(unavailable.folders[0].missingCount == 0)
    #expect(try await f.repository.assets().count == 1)
    _ = try await f.repository.reconnectWatchedFolder(folder.id, to: WatchedFolder(url: movedRoot))
    let reconnected = try await settle(f.repository)
    #expect(!reconnected.folders[0].isUnavailable)
    #expect(try await f.repository.assets().first?.originalPath == WatchedFolder.canonicalURL(movedRoot).appendingPathComponent("reference.txt").path)
}

@Test func watchedPauseRecursionNewFilesOnlyAndIndependentScanning() async throws {
    let f = try Fixture(); defer { f.clean() }
    _ = try f.file("existing.txt")
    let nested = f.input.appendingPathComponent("Nested")
    let other = f.directory.appendingPathComponent("Other")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    try Data("nested".utf8).write(to: nested.appendingPathComponent("nested.txt"))
    let a = WatchedFolder(url: f.input, includeSubfolders: false, importExisting: false)
    let b = WatchedFolder(url: other)
    _ = try await f.repository.addWatchedFolders([a, b]); _ = try await settle(f.repository)
    #expect(try await f.repository.assets().isEmpty)
    _ = try await f.repository.setWatchedFolderPaused(a.id, paused: true)
    _ = try f.file("new.txt", contents: "new file")
    _ = try await settle(f.repository)
    #expect(try await f.repository.assets().isEmpty)
    _ = try await f.repository.setWatchedFolderPaused(a.id, paused: false)
    try Data("second folder".utf8).write(to: other.appendingPathComponent("other.txt"))
    _ = try await settle(f.repository, folderID: a.id)
    #expect(try await f.repository.assets().count == 1)
    _ = try await settle(f.repository, folderID: b.id)
    #expect(try await f.repository.assets().count == 2)
    _ = try await f.repository.updateWatchedFolderOptions(a.id, recursive: true, organize: true)
    let recursive = try await settle(f.repository)
    #expect(try await f.repository.assets().count == 3)
    #expect(recursive.organizeIDs.count == 1)
    _ = try await f.repository.updateWatchedFolderOptions(a.id, recursive: false, organize: false)
    let saved = try await f.repository.assets()
    #expect(saved.count == 3)
    #expect(saved.first { $0.originalName == "nested.txt" }?.watchedSources == nil)
}

@Test func watchedOverlapsAreRejectedAtomicallyAndOwnLibraryIsExcluded() async throws {
    let f = try Fixture(); defer { f.clean() }
    let nested = f.input.appendingPathComponent("Nested")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    do {
        _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.input), WatchedFolder(url: nested)])
        Issue.record("Overlapping roots were accepted")
    } catch { #expect(error is WatchedFolderError) }
    #expect(try await f.repository.watchedFolders().isEmpty)
    _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.input, includeSubfolders: false), WatchedFolder(url: nested)])
    #expect(try await f.repository.watchedFolders().count == 2)
    do {
        _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.root)])
        Issue.record("Own library was accepted")
    } catch { #expect(error is WatchedFolderError) }
    #expect(try await f.repository.watchedFolders().count == 2)
}

@Test func watchedSharedCopiesSplitOnChangeAndKeepOtherSourceAvailable() async throws {
    let f = try Fixture(); defer { f.clean() }
    let first = try f.file("a.txt", contents: "same")
    let second = try f.file("b.txt", contents: "same")
    _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.input)])
    _ = try await settle(f.repository)
    var shared = try #require(try await f.repository.assets().first)
    shared.notes = "Shared annotation"; try await f.repository.update(shared)
    try Data("changed".utf8).write(to: first)
    _ = try await settle(f.repository)
    let assets = try await f.repository.assets()
    #expect(assets.count == 2 && assets.allSatisfy { $0.notes == "Shared annotation" })
    let unchanged = try #require(assets.first { $0.id == shared.id })
    #expect(f.repository.fileURL(for: unchanged).path == WatchedFolder.canonicalURL(second).path)
    #expect(unchanged.watchedSources?.count == 1)
}

@Test func watchedDisconnectKeepsManualAndSharedEntriesAndDoesNotDeleteFiles() async throws {
    let f = try Fixture(); defer { f.clean() }
    let other = f.directory.appendingPathComponent("Other")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    let shared = try f.file("shared.txt", contents: "shared")
    let unique = try f.file("unique.txt", contents: "unique")
    let manual = try f.file("manual.txt", contents: "manual")
    _ = try await f.repository.importFile(manual)
    try Data("shared".utf8).write(to: other.appendingPathComponent("copy.txt"))
    let a = WatchedFolder(url: f.input), b = WatchedFolder(url: other)
    _ = try await f.repository.addWatchedFolders([a, b]); _ = try await settle(f.repository)
    let sharedID = try #require(try await f.repository.assets().first { $0.watchedSources?.count == 2 }?.id)
    _ = try await f.repository.disconnectWatchedFolder(a.id, trashExclusiveEntries: true)
    let assets = try await f.repository.assets()
    #expect(assets.count == 3)
    #expect(assets.first { $0.originalName == "unique.txt" }?.isTrashed == true)
    #expect(assets.first { $0.originalName == "manual.txt" }?.isTrashed == false)
    #expect(assets.first { $0.id == sharedID }?.isTrashed == false)
    #expect(FileManager.default.fileExists(atPath: shared.path) && FileManager.default.fileExists(atPath: unique.path))
    _ = try await f.repository.disconnectWatchedFolder(b.id)
    #expect(try await f.repository.watchedFolders().isEmpty)
    #expect(try await f.repository.assets().filter(\.isTrashed).count == 1)
    // An old queued save cannot reattach a disconnected source.
}

@Test func watchedScanBatchesAreBoundedAndImagesReceivePreviews() async throws {
    let f = try Fixture(); defer { f.clean() }
    _ = try f.image()
    for index in 0..<5 { _ = try f.file("\(index).txt", contents: "\(index)") }
    _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.input)])
    let first = try await settle(f.repository, limit: 2)
    #expect(try await f.repository.assets().count == 2)
    #expect(first.hasPendingFiles)
    _ = try await settle(f.repository, limit: 2)
    let all = try await f.repository.assets()
    #expect(all.count == 6)
    let image = try #require(all.first { $0.kind == .image })
    #expect(image.width == 1200 && image.height == 800)
    #expect(FileManager.default.fileExists(atPath: f.repository.thumbnailURL(for: image).path))
}

@Test func watchedFolderBookmarksSurviveReopeningAndPurgedFilesStaySuppressed() async throws {
    let f = try Fixture(); defer { f.clean() }
    _ = try f.file("tracked.txt", contents: "bookmark test")
    let bookmark = try f.input.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    let folder = WatchedFolder(url: f.input, bookmark: bookmark)
    _ = try await f.repository.addWatchedFolders([folder]); _ = try await settle(f.repository)
    let first = try #require(try await f.repository.assets().first)
    let reopened = try LibraryRepository(root: f.root)
    _ = try await settle(reopened)
    #expect(try await reopened.assets().first?.id == first.id)
    try await reopened.purgeAssets(ids: [first.id])
    let scan = try await settle(reopened)
    #expect(try await reopened.assets().isEmpty)
    #expect(scan.folders[0].assetCount == 0)
}

@Test func watchedChangedFileMatchingAnotherAssetPreservesOldAnnotationsWithoutPreviewingWrongBytes() async throws {
    let f = try Fixture(); defer { f.clean() }
    let first = try f.file("a.txt", contents: "first")
    _ = try f.file("b.txt", contents: "second")
    _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.input)])
    _ = try await settle(f.repository)
    var old = try #require(try await f.repository.assets().first { $0.originalName == "a.txt" })
    old.notes = "An annotation on the first version"; try await f.repository.update(old)
    try Data("second".utf8).write(to: first)
    _ = try await settle(f.repository)
    let assets = try await f.repository.assets()
    let previous = try #require(assets.first { $0.id == old.id })
    #expect(assets.count == 2)
    #expect(previous.notes == old.notes && previous.sourceMissing == true)
    #expect(!FileManager.default.fileExists(atPath: f.repository.fileURL(for: previous).path))
    #expect(assets.first { $0.id != old.id }?.watchedSources?.count == 2)
}

@Test func watchedFolderQueueGivesEachSourceABoundedTurn() async throws {
    let f = try Fixture(); defer { f.clean() }
    let other = f.directory.appendingPathComponent("Other")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    for index in 0..<8 { _ = try f.file("\(index).txt", contents: "first \(index)") }
    try Data("second folder".utf8).write(to: other.appendingPathComponent("one.txt"))
    let a = WatchedFolder(url: f.input), b = WatchedFolder(url: other)
    _ = try await f.repository.addWatchedFolders([a, b])
    let report = try await settle(f.repository, limit: 2)
    #expect(try await f.repository.assets().count == 2)
    #expect(report.folders.allSatisfy { $0.assetCount == 1 })
}

@Test func watchedFallbackForMissingManagedCopyNeverPurgesTheWatchedOriginal() async throws {
    let f = try Fixture(); defer { f.clean() }
    let source = try f.file("reference.txt", contents: "preserve original")
    guard case .imported(let manual) = try await f.repository.importFile(source) else { Issue.record("Import failed"); return }
    let managed = f.root.appendingPathComponent("Originals").appendingPathComponent(manual.storedName)
    try FileManager.default.removeItem(at: managed)
    _ = try await f.repository.addWatchedFolders([WatchedFolder(url: f.input)])
    _ = try await settle(f.repository)
    let asset = try #require(try await f.repository.assets().first)
    #expect(try Data(contentsOf: f.repository.fileURL(for: asset)) == Data("preserve original".utf8))
    try await f.repository.purgeAssets(ids: [asset.id])
    #expect(FileManager.default.fileExists(atPath: source.path))
}

@Test func watchedIdleScansDoNotRewriteTheManifestAndEmptyBaselinesSurviveRestart() async throws {
    let f = try Fixture(); defer { f.clean() }
    let folder = WatchedFolder(url: f.input, importExisting: false)
    _ = try await f.repository.addWatchedFolders([folder])
    _ = try await settle(f.repository)
    let manifest = f.root.appendingPathComponent("WatchedFolders.json")
    let before = try Data(contentsOf: manifest)
    _ = try await settle(f.repository)
    #expect(try Data(contentsOf: manifest) == before)
    _ = try f.file("added-while-closed.txt", contents: "catch up after reopening")
    let reopened = try LibraryRepository(root: f.root)
    _ = try await settle(reopened)
    #expect(try await reopened.assets().count == 1)
}

@Test func watchedProgressCountsFilesAndDistinguishesReadyWorkFromSettlingFiles() async throws {
    let f = try Fixture(); defer { f.clean() }
    _ = try f.file("a.txt", contents: "shared")
    _ = try f.file("b.txt", contents: "shared")
    _ = try f.file("c.txt", contents: "unique")
    let folder = WatchedFolder(url: f.input)
    _ = try await f.repository.addWatchedFolders([folder])
    let now = Date().addingTimeInterval(10)
    let discovery = try await f.repository.scanWatchedFolders(now: now, limit: 1)
    #expect(discovery.progress[folder.id]?.settlingFiles == 3)
    #expect(discovery.progress[folder.id]?.checkedFiles == 0)
    let one = try await f.repository.scanWatchedFolders(now: now, limit: 1)
    #expect(one.progress[folder.id]?.checkedFiles == 1 && one.progress[folder.id]?.readyFiles == 2)
    #expect(one.progress[folder.id]?.settlingFiles == 0)
    let two = try await f.repository.scanWatchedFolders(now: now, limit: 1)
    #expect(two.progress[folder.id]?.checkedFiles == 2 && two.progress[folder.id]?.existingFiles == 1)
    let done = try await f.repository.scanWatchedFolders(now: now, limit: 1)
    let progress = try #require(done.progress[folder.id])
    #expect(progress.isComplete && progress.checkedFiles == 3 && progress.totalFiles == 3)
    #expect(progress.addedFiles == 2 && progress.existingFiles == 1)
    // An idle check retains the completed session's useful summary.
    let idle = try await f.repository.scanWatchedFolders(now: now)
    #expect(idle.progress[folder.id]?.addedFiles == 2)
    #expect(idle.progress[folder.id]?.checkedFiles == 3)
}
