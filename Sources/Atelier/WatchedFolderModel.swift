import AppKit
import Foundation
import AtelierCore

extension LibraryModel {
    func startWatchingFolders() async {
        do { watchedFolders = try await repository.watchedFolders() }
        catch { watchedFolderError = error.localizedDescription; return }
        guard folderWatchTask == nil || folderWatchTask?.isCancelled == true else { return }
        folderWatchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // Do not retain the model during the timer interval.
                await self?.scanWatchedFolders()
                do { try await Task.sleep(for: .seconds(5)) }
                catch { break }
            }
        }
    }

    func scanWatchedFolders(folderID: UUID? = nil) async {
        guard !isScanningFolders, watchedFolders.contains(where: { !$0.isPaused }), !Task.isCancelled else { return }
        isScanningFolders = true
        scanningFolderID = folderID
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isScanningFolders = false }
            await self.finishSaving()
            do {
                while !Task.isCancelled {
                    let report = try await self.repository.scanWatchedFolders(folderID: folderID)
                    self.applyWatchedReport(report)
                    self.watchedFolderError = nil
                    if !report.organizeIDs.isEmpty { self.organize(ids: report.organizeIDs) }
                    // Requests are committed at a batch boundary, never while
                    // the repository has a partially built scan snapshot.
                    while let request = self.folderPauseRequests.first {
                        self.folderPauseRequests[request.key] = nil
                        self.watchedFolders = try await self.repository.setWatchedFolderPaused(request.key, paused: request.value)
                    }
                    let active = self.watchedFolders.filter {
                        !$0.isPaused && !$0.isUnavailable && (folderID == nil || $0.id == folderID)
                    }.compactMap { self.watchedProgress[$0.id] }
                    if active.contains(where: { $0.readyFiles > 0 }) {
                        // Ready work continues immediately. The actor yields
                        // per file and the main actor yields per publication.
                        await Task.yield()
                    } else if active.contains(where: { $0.settlingFiles > 0 }) {
                        // Only files still settling need a quiet interval.
                        try await Task.sleep(for: .seconds(1))
                    } else { break }
                }
            } catch is CancellationError { }
            catch { self.watchedFolderError = error.localizedDescription }
        }
        watchedScanTask = task
        await task.value
    }

    func applyWatchedReport(_ report: WatchedScanReport) {
        watchedFolders = report.folders
        watchedProgress.merge(report.progress) { _, latest in latest }
        let connected = Set(report.folders.map(\.id))
        watchedProgress = watchedProgress.filter { connected.contains($0.key) }
        guard !report.changedAssets.isEmpty else { return }
        let changes = Dictionary(uniqueKeysWithValues: report.changedAssets.map { ($0.id, $0) })
        let existingIDs = Set(assets.map(\.id))
        var merged = assets.map { current -> Asset in
            guard let source = changes[current.id] else { return current }
            var value = current; value.copyWatchedFileFields(from: source)
            return value
        }
        merged.insert(contentsOf: report.changedAssets.filter { !existingIDs.contains($0.id) }, at: 0)
        assets = merged
        if report.refreshedMedia { thumbnailRevision &+= 1 }
    }

    static func chooseWatchDirectories(multiple: Bool = true) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = multiple ? "Choose folders to watch" : "Reconnect watched folder"
        panel.message = "Atelier reads files from these folders. Your originals stay in place."
        panel.prompt = multiple ? "Choose folders" : "Reconnect"
        panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.allowsMultipleSelection = multiple; panel.canCreateDirectories = false
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func watchedFolder(url: URL, recursive: Bool, existing: Bool, organize: Bool) throws -> WatchedFolder {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        return WatchedFolder(url: url, bookmark: bookmark, includeSubfolders: recursive,
                             importExisting: existing, organizeNewAssets: organize)
    }

    func addWatchedFolders(urls: [URL], recursive: Bool, existing: Bool, organize: Bool) async -> Bool {
        guard !isScanningFolders else { return false }
        do {
            let folders = try urls.map { try Self.watchedFolder(url: $0, recursive: recursive, existing: existing, organize: organize) }
            watchedFolders = try await repository.addWatchedFolders(folders)
            watchedFolderError = nil
            await startWatchingFolders()
            await scanWatchedFolders()
            return true
        } catch { watchedFolderError = error.localizedDescription; return false }
    }

    func pauseWatchedFolder(_ folder: WatchedFolder) async {
        if isScanningFolders {
            folderPauseRequests[folder.id] = !folder.isPaused
            return
        }
        do {
            watchedFolders = try await repository.setWatchedFolderPaused(folder.id, paused: !folder.isPaused)
            if folder.isPaused { await scanWatchedFolders() }
        } catch { watchedFolderError = error.localizedDescription }
    }

    func reconnectWatchedFolder(_ folder: WatchedFolder) async {
        guard let url = Self.chooseWatchDirectories(multiple: false).first else { return }
        do {
            let replacement = try Self.watchedFolder(url: url, recursive: folder.includeSubfolders,
                existing: folder.importExisting, organize: folder.organizeNewAssets)
            watchedFolders = try await repository.reconnectWatchedFolder(folder.id, to: replacement)
            await scanWatchedFolders()
        } catch { watchedFolderError = error.localizedDescription }
    }

    func updateWatchedFolderOptions(_ folder: WatchedFolder, recursive: Bool, organize: Bool) async -> Bool {
        do {
            let report = try await repository.updateWatchedFolderOptions(folder.id, recursive: recursive, organize: organize)
            applyWatchedReport(report)
            watchedFolderError = nil
            await scanWatchedFolders(folderID: folder.id)
            return true
        } catch { watchedFolderError = error.localizedDescription; return false }
    }

    func disconnectWatchedFolder(_ folder: WatchedFolder, trashEntries: Bool) async {
        await finishSaving()
        do {
            let report = try await repository.disconnectWatchedFolder(folder.id, trashExclusiveEntries: trashEntries)
            applyWatchedReport(report)
            // Disconnection is an explicit user action, so apply its requested
            // Trash changes in addition to the scan's source-only merge.
            if trashEntries {
                let trashed = Set(report.changedAssets.filter(\.isTrashed).map(\.id))
                for index in assets.indices where trashed.contains(assets[index].id) { assets[index].isTrashed = true }
            }
            if scope == .watched(folder.id) { navigate(.all) }
        } catch { watchedFolderError = error.localizedDescription }
    }
}
