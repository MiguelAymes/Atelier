import Foundation

public struct WatchedAssetSource: Codable, Hashable, Sendable {
    public var folderID: UUID
    public var path: String
    public var isMissing: Bool
}

public struct WatchedFolder: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var path: String
    public var bookmark: Data?
    public var includeSubfolders: Bool
    public var importExisting: Bool
    public var organizeNewAssets: Bool
    public var isPaused = false
    public var lastScan: Date?
    public var assetCount = 0
    public var missingCount = 0
    public var pendingCount = 0
    public var lastError: String?
    public var isUnavailable = false
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }

    public init(url: URL, bookmark: Data? = nil, includeSubfolders: Bool = true,
                importExisting: Bool = true, organizeNewAssets: Bool = false) {
        path = Self.canonicalURL(url).path
        self.bookmark = bookmark; self.includeSubfolders = includeSubfolders
        self.importExisting = importExisting; self.organizeNewAssets = organizeNewAssets
    }

    static func canonicalURL(_ url: URL) -> URL {
        // resolvingSymlinksInPath deliberately strips /private on macOS,
        // whereas directory enumeration can return /private/var paths.
        // Use the filesystem's canonical path consistently before deriving
        // relative names or comparing source locations.
        if let path = try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath {
            return URL(fileURLWithPath: path)
        }
        return url.standardizedFileURL
    }
}

struct WatchedFingerprint: Codable, Equatable, Sendable {
    var size: Int
    var modified: Date
    var identity: String

    init(url: URL) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .fileResourceIdentifierKey])
        size = values.fileSize ?? 0; modified = values.contentModificationDate ?? .distantPast
        identity = values.fileResourceIdentifier.map { String(describing: $0) } ?? url.path
    }
}

struct WatchedFile: Codable, Equatable, Sendable {
    var folderID: UUID
    var relativePath: String
    var fingerprint: WatchedFingerprint
    var assetID: UUID?
    var missing = false
}

struct WatchedLibraryState: Codable, Sendable {
    var folders: [WatchedFolder] = []
    var files: [WatchedFile] = []
}

/// The lease remains alive between scans so referenced previews can use the
/// user-selected security-scoped directory as well as the scanner itself.
final class WatchedFolderAccess: Sendable {
    let url: URL
    let scoped: Bool
    init(url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
    deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
}

public struct WatchedScanReport: Sendable {
    public var folders: [WatchedFolder]
    public var changedAssets: [Asset]
    public var organizeIDs: [UUID]
    public var refreshedMedia: Bool
    public var progress: [UUID: WatchedScanProgress] = [:]
    public var hasPendingFiles: Bool { folders.contains { !$0.isPaused && $0.pendingCount > 0 } }
}

public struct WatchedScanProgress: Sendable, Equatable {
    public var totalFiles: Int
    public var checkedFiles: Int
    public var addedFiles: Int
    public var existingFiles: Int
    public var updatedFiles: Int
    public var ignoredFiles: Int
    public var readyFiles: Int
    public var settlingFiles: Int
    public var failedFiles: Int
    public var remainingFiles: Int { max(0, totalFiles - checkedFiles) }
    public var isComplete: Bool { remainingFiles == 0 }
}

enum WatchedFileOutcome: Sendable { case added, existing, updated }

public enum WatchedFolderError: LocalizedError {
    case overlap(String), busy, invalidDirectory, insideLibrary
    public var errorDescription: String? {
        switch self {
        case .overlap(let name): "This folder overlaps “\(name)”, which is already watched. Choose separate folders or turn off subfolders."
        case .busy: "A folder scan is finishing. Please try again in a moment."
        case .invalidDirectory: "Choose a readable folder. Files, aliases, and symbolic links cannot be watched."
        case .insideLibrary: "Atelier’s own library cannot be watched. Choose a folder containing your originals."
        }
    }
}

extension Asset {
    public mutating func copyWatchedFileFields(from asset: Asset) {
        originalName = asset.originalName; kind = asset.kind; byteCount = asset.byteCount
        width = asset.width; height = asset.height; digest = asset.digest
        originalPath = asset.originalPath; watchedSources = asset.watchedSources
        createdByWatch = asset.createdByWatch; sourceMissing = asset.sourceMissing
        colorHexes = asset.colorHexes
    }
}

extension LibraryRepository {
    func loadWatchState() throws -> WatchedLibraryState {
        if let watchState { return watchState }
        let url = root.appendingPathComponent("WatchedFolders.json")
        let value = FileManager.default.fileExists(atPath: url.path)
            ? try JSONDecoder().decode(WatchedLibraryState.self, from: Data(contentsOf: url)) : WatchedLibraryState()
        watchState = value
        return value
    }

    func saveWatchState(_ state: WatchedLibraryState) throws {
        try JSONEncoder().encode(state).write(to: root.appendingPathComponent("WatchedFolders.json"), options: .atomic)
        watchState = state
        watchPersistedAt = Date()
    }

    private func checkpointWatchState(_ state: WatchedLibraryState) throws {
        func durableFolders(_ folders: [WatchedFolder]) -> [WatchedFolder] {
            folders.map { folder in
                var value = folder
                // Persist the first successful scan immediately, but do not
                // rewrite a large manifest just to advance its clock.
                if value.lastScan != nil { value.lastScan = .distantPast }
                return value
            }
        }
        if watchState?.files != state.files
            || durableFolders(watchState?.folders ?? []) != durableFolders(state.folders)
            || Date().timeIntervalSince(watchPersistedAt) >= 60 {
            try saveWatchState(state)
        } else { watchState = state }
    }

    public func watchedFolders() throws -> [WatchedFolder] {
        var state = try loadWatchState()
        for index in state.folders.indices {
            var folder = state.folders[index]
            // Pausing scanning must not revoke access needed by previews.
            _ = try? watchURL(&folder)
            state.folders[index] = folder
        }
        if state.folders != watchState?.folders { try saveWatchState(state) }
        return state.folders
    }

    static func containsPath(_ parent: String, _ child: String) -> Bool {
        child == parent || child.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/")
    }

    public func addWatchedFolders(_ folders: [WatchedFolder]) throws -> [WatchedFolder] {
        guard !watchScanning else { throw WatchedFolderError.busy }
        var state = try loadWatchState()
        for var folder in folders {
            _ = try watchURL(&folder)
            try validateWatchedFolder(folder, among: state.folders)
            state.folders.append(folder)
        }
        try saveWatchState(state)
        return state.folders
    }

    private func validateWatchedFolder(_ folder: WatchedFolder, among folders: [WatchedFolder]) throws {
        let url = URL(fileURLWithPath: folder.path)
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true,
              FileManager.default.isReadableFile(atPath: folder.path) else { throw WatchedFolderError.invalidDirectory }
        let library = WatchedFolder.canonicalURL(root).path
        guard !Self.containsPath(library, folder.path), !Self.containsPath(folder.path, library) else { throw WatchedFolderError.insideLibrary }
        for other in folders where other.id != folder.id {
            if folder.path == other.path
                || (other.includeSubfolders && Self.containsPath(other.path, folder.path))
                || (folder.includeSubfolders && Self.containsPath(folder.path, other.path)) {
                throw WatchedFolderError.overlap(other.name)
            }
        }
    }

    public func setWatchedFolderPaused(_ id: UUID, paused: Bool) throws -> [WatchedFolder] {
        guard !watchScanning else { throw WatchedFolderError.busy }
        var state = try loadWatchState()
        guard let index = state.folders.firstIndex(where: { $0.id == id }) else { return state.folders }
        state.folders[index].isPaused = paused
        try saveWatchState(state)
        return state.folders
    }

    public func updateWatchedFolderOptions(_ id: UUID, recursive: Bool, organize: Bool) throws -> WatchedScanReport {
        guard !watchScanning else { throw WatchedFolderError.busy }
        var state = try loadWatchState()
        guard let index = state.folders.firstIndex(where: { $0.id == id }) else {
            return WatchedScanReport(folders: state.folders, changedAssets: [], organizeIDs: [], refreshedMedia: false)
        }
        state.folders[index].includeSubfolders = recursive
        state.folders[index].organizeNewAssets = organize
        try validateWatchedFolder(state.folders[index], among: state.folders)
        let previous = Set(state.files.filter { $0.folderID == id }.compactMap(\.assetID))
        if !recursive { state.files.removeAll { $0.folderID == id && $0.relativePath.contains("/") } }
        try saveWatchState(state)
        return WatchedScanReport(folders: state.folders, changedAssets: try reconcileWatchedSources(state, including: previous),
                                 organizeIDs: [], refreshedMedia: false)
    }

    public func reconnectWatchedFolder(_ id: UUID, to replacement: WatchedFolder) throws -> [WatchedFolder] {
        guard !watchScanning else { throw WatchedFolderError.busy }
        var state = try loadWatchState()
        guard let index = state.folders.firstIndex(where: { $0.id == id }) else { return state.folders }
        var folder = replacement; folder.id = id
        folder.includeSubfolders = state.folders[index].includeSubfolders
        folder.importExisting = state.folders[index].importExisting
        folder.organizeNewAssets = state.folders[index].organizeNewAssets
        folder.lastScan = state.folders[index].lastScan
        _ = try watchURL(&folder)
        try validateWatchedFolder(folder, among: state.folders)
        state.folders[index] = folder
        try saveWatchState(state)
        return state.folders
    }

    public func disconnectWatchedFolder(_ id: UUID, trashExclusiveEntries: Bool = false) throws -> WatchedScanReport {
        guard !watchScanning else { throw WatchedFolderError.busy }
        var state = try loadWatchState()
        let ids = Set(state.files.filter { $0.folderID == id }.compactMap(\.assetID))
        state.folders.removeAll { $0.id == id }; state.files.removeAll { $0.folderID == id }
        // Save the disconnection first; reconciliation is idempotent on reopen.
        try saveWatchState(state); watchAccess[id] = nil
        watchProgress[id] = nil; watchOutcomes[id] = nil
        var changed = try reconcileWatchedSources(state, including: ids)
        if trashExclusiveEntries {
            for index in changed.indices where changed[index].createdByWatch == true && (changed[index].watchedSources ?? []).isEmpty {
                changed[index].isTrashed = true
                try writeWatchedAsset(changed[index])
            }
        }
        return WatchedScanReport(folders: state.folders, changedAssets: changed, organizeIDs: [], refreshedMedia: false)
    }

    private func watchURL(_ folder: inout WatchedFolder) throws -> URL {
        var url = URL(fileURLWithPath: folder.path)
        if let bookmark = folder.bookmark {
            var stale = false
            url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
            if stale { folder.bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess]) }
        }
        if watchAccess[folder.id]?.url != url { watchAccess[folder.id] = WatchedFolderAccess(url: url) }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true, FileManager.default.isReadableFile(atPath: url.path) else { throw WatchedFolderError.invalidDirectory }
        let canonical = WatchedFolder.canonicalURL(url)
        folder.path = canonical.path
        return canonical
    }

    private func watchFiles(at url: URL, recursive: Bool) throws -> [URL] {
        var failure: (any Error)?
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .canonicalPathKey]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if !recursive { options.insert(.skipsSubdirectoryDescendants) }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: options,
            errorHandler: { _, error in failure = error; return false }) else { throw WatchedFolderError.invalidDirectory }
        let supported = Set(["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp", "ico", "svg", "ai", "psd", "exr", "dng", "cr2", "cr3", "nef", "arw",
            "mp4", "mov", "m4v", "webm", "mkv", "avi", "mpeg", "mpg", "mp3", "wav", "aif", "aiff", "m4a", "aac", "flac", "ogg", "opus", "ttf", "otf", "woff", "woff2", "ttc", "pdf", "eps", "txt", "md", "rtf", "doc", "docx", "ppt", "pptx", "key", "pages"])
        var files: [URL] = []
        for case let file as URL in enumerator {
            try Task.checkCancellation()
            let values = try file.resourceValues(forKeys: Set(keys))
            if values.isRegularFile == true, values.isSymbolicLink != true, supported.contains(file.pathExtension.lowercased()) {
                files.append(URL(fileURLWithPath: values.canonicalPath ?? file.path))
            }
        }
        if let failure { throw failure }
        return files.sorted { $0.path < $1.path }
    }

    /// Incremental reconciliation: stat unchanged files, hash only new or
    /// modified files, and import a bounded batch on this shared repository
    /// actor. Two equal observations plus a quiet interval reject files that
    /// are still being copied. The next automatic pass drains pending work.
    public func scanWatchedFolders(folderID: UUID? = nil, now: Date = Date(), limit: Int = 32) async throws -> WatchedScanReport {
        guard !watchScanning else { throw WatchedFolderError.busy }
        watchScanning = true
        defer { watchScanning = false }
        var state = try loadWatchState()
        var changed = Set<UUID>(), organize: [UUID] = []
        let active = state.folders.indices.filter { !state.folders[$0].isPaused && (folderID == nil || state.folders[$0].id == folderID) }
        guard !active.isEmpty else {
            return WatchedScanReport(folders: state.folders, changedAssets: [], organizeIDs: [], refreshedMedia: false)
        }
        let offset = watchScanCursor % active.count
        let scheduled = Array(active.dropFirst(offset)) + Array(active.prefix(offset))
        watchScanCursor = (offset + 1) % active.count
        let perFolder = max(1, max(1, limit) / active.count)
        let existingAssets = try assets()
        var knownIDs = Set(existingAssets.map(\.id))
        var existingPaths: [String: UUID] = [:]
        for asset in existingAssets {
            if let path = asset.originalPath {
                let canonical = WatchedFolder.canonicalURL(URL(fileURLWithPath: path)).path
                if existingPaths[canonical] == nil { existingPaths[canonical] = asset.id }
            }
        }
        var mediaChanged = false, processed = 0
        for index in scheduled {
            try Task.checkCancellation()
            var folder = state.folders[index]
            do {
                let directory = try watchURL(&folder)
                let files = try watchFiles(at: directory, recursive: folder.includeSubfolders)
                let seen = Set(files.map { String($0.path.dropFirst(directory.path.count + 1)) })
                let prefix = "\(folder.id)/"
                watchPending = watchPending.filter { !$0.key.hasPrefix(prefix) || seen.contains(String($0.key.dropFirst(prefix.count))) }
                var records = Dictionary(uniqueKeysWithValues: state.files.filter { $0.folderID == folder.id }.map { ($0.relativePath, $0) })
                let baselineOnly = folder.lastScan == nil && !folder.importExisting
                folder.pendingCount = 0; folder.lastError = nil; folder.isUnavailable = false
                var folderProcessed = 0
                var checked = Set<String>(), outcomes = watchOutcomes[folder.id] ?? [:]
                var ready = 0, settling = 0, failed = 0
                var newSession = false
                for file in files {
                    try Task.checkCancellation()
                    let relative = String(file.path.dropFirst(directory.path.count + 1))
                    let fingerprint = try WatchedFingerprint(url: file)
                    let pendingKey = "\(folder.id)/\(relative)"
                    if let old = records[relative], old.fingerprint == fingerprint, !old.missing {
                        checked.insert(relative)
                        continue
                    }
                    if !newSession, watchProgress[folder.id]?.isComplete != false {
                        outcomes = [:]; newSession = true
                    }
                    if baselineOnly {
                        records[relative] = WatchedFile(folderID: folder.id, relativePath: relative, fingerprint: fingerprint)
                        checked.insert(relative)
                        continue
                    }
                    let stable = watchPending[pendingKey] == fingerprint && now.timeIntervalSince(fingerprint.modified) >= 1
                    guard stable, processed < max(1, limit), folderProcessed < perFolder else {
                        watchPending[pendingKey] = fingerprint; folder.pendingCount += 1
                        if stable { ready += 1 } else { settling += 1 }
                        continue
                    }
                    let renamed = records.values.first { !seen.contains($0.relativePath) && $0.fingerprint.identity == fingerprint.identity }
                    let previous = records[relative] ?? renamed
                    do {
                        let (asset, inserted, refreshed) = try importWatchedFile(file, previousID: previous?.assetID ?? existingPaths[file.path],
                            previousPath: previous.map { directory.appendingPathComponent($0.relativePath).path })
                        guard try WatchedFingerprint(url: file) == fingerprint else { throw LibraryError.invalidFile(file.lastPathComponent) }
                        if let renamed, renamed.relativePath != relative { records[renamed.relativePath] = nil }
                        records[relative] = WatchedFile(folderID: folder.id, relativePath: relative, fingerprint: fingerprint, assetID: asset.id)
                        changed.insert(asset.id)
                        knownIDs.insert(asset.id)
                        if let old = previous?.assetID { changed.insert(old) }
                        if inserted && folder.organizeNewAssets { organize.append(asset.id) }
                        mediaChanged = mediaChanged || refreshed
                        watchPending[pendingKey] = nil
                        checked.insert(relative)
                        outcomes[relative] = inserted ? .added : refreshed ? .updated : .existing
                    } catch is CancellationError { throw CancellationError() }
                    catch {
                        folder.lastError = "\(file.lastPathComponent): \(error.localizedDescription)"
                        folder.pendingCount += 1; failed += 1
                    }
                    processed += 1
                    folderProcessed += 1
                    await Task.yield()
                }
                for key in Array(records.keys) where !seen.contains(key) {
                    records[key]?.missing = true
                }
                state.files.removeAll { $0.folderID == folder.id }
                state.files.append(contentsOf: records.values)
                folder.lastScan = now
                folder.assetCount = Set(records.values.filter { !$0.missing }.compactMap(\.assetID)).intersection(knownIDs).count
                folder.missingCount = records.values.filter { $0.missing && $0.assetID.map { knownIDs.contains($0) } == true }.count
                outcomes = outcomes.filter { seen.contains($0.key) }
                watchOutcomes[folder.id] = outcomes
                let tracked = checked.filter { records[$0]?.assetID.map { knownIDs.contains($0) } == true }
                let added = tracked.filter { outcomes[$0] == .added }.count
                let updated = tracked.filter { outcomes[$0] == .updated }.count
                watchProgress[folder.id] = WatchedScanProgress(totalFiles: files.count, checkedFiles: checked.count,
                    addedFiles: added, existingFiles: tracked.count - added - updated, updatedFiles: updated,
                    ignoredFiles: checked.count - tracked.count, readyFiles: ready, settlingFiles: settling, failedFiles: failed)
            } catch is CancellationError { throw CancellationError() }
            catch {
                // An unavailable or partially unreadable folder is never an
                // empty folder: keep its memberships and annotations intact.
                folder.isUnavailable = true; folder.lastError = error.localizedDescription
            }
            state.folders[index] = folder
        }
        state.files.sort { ($0.folderID.uuidString, $0.relativePath) < ($1.folderID.uuidString, $1.relativePath) }
        let reconciled = try reconcileWatchedSources(state, including: changed)
        for asset in reconciled where !FileManager.default.fileExists(atPath: thumbnailURL(for: asset).path) {
            if repairThumbnail(for: asset) { mediaChanged = true }
        }
        changed.formUnion(reconciled.map(\.id))
        try checkpointWatchState(state)
        return WatchedScanReport(folders: state.folders, changedAssets: try changed.compactMap { try watchedAsset(id: $0) },
                                 organizeIDs: organize, refreshedMedia: mediaChanged, progress: watchProgress)
    }

    private func reconcileWatchedSources(_ state: WatchedLibraryState, including ids: Set<UUID>) throws -> [Asset] {
        let folders = Dictionary(uniqueKeysWithValues: state.folders.map { ($0.id, $0) })
        let groups = Dictionary(grouping: state.files.filter { $0.assetID != nil }, by: { $0.assetID! })
        var owners: [String: UUID] = [:]
        for file in state.files where !file.missing {
            if let folder = folders[file.folderID], let id = file.assetID {
                owners[URL(fileURLWithPath: folder.path).appendingPathComponent(file.relativePath).path] = id
            }
        }
        // Include previously associated assets to recover an interrupted
        // disconnection, without changing user metadata or source files.
        let allAssets = try assets()
        let byID = Dictionary(uniqueKeysWithValues: allAssets.map { ($0.id, $0) })
        let associated = allAssets.filter { $0.watchedSources != nil }
        let candidates = Set(groups.keys).union(ids).union(associated.map(\.id))
        var changed: [Asset] = []
        for id in candidates {
            guard var asset = byID[id] else { continue }
            let sources = (groups[id] ?? []).compactMap { file -> WatchedAssetSource? in
                guard let folder = folders[file.folderID] else { return nil }
                return WatchedAssetSource(folderID: file.folderID, path: URL(fileURLWithPath: folder.path).appendingPathComponent(file.relativePath).path,
                                          isMissing: file.missing)
            }.sorted { ($0.folderID.uuidString, $0.path) < ($1.folderID.uuidString, $1.path) }
            guard (asset.watchedSources ?? []) != sources else { continue }
            let previousSources = asset.watchedSources ?? []
            asset.watchedSources = sources.isEmpty ? nil : sources
            if let original = asset.originalPath {
                let primary = WatchedFolder.canonicalURL(URL(fileURLWithPath: original)).path
                asset.originalPath = primary
                let primaryWasWatched = previousSources.contains { $0.path == primary }
                let primaryStillBelongs = sources.contains { $0.path == primary && !$0.isMissing }
                if (!FileManager.default.fileExists(atPath: primary) || (primaryWasWatched && !primaryStillBelongs)),
                   let available = sources.first(where: { !$0.isMissing }) {
                    asset.originalPath = available.path
                    asset.originalName = URL(fileURLWithPath: available.path).lastPathComponent
                }
                let path = asset.originalPath ?? primary
                asset.sourceMissing = owners[path].map { $0 != id } == true || !FileManager.default.fileExists(atPath: path)
            }
            try writeWatchedAsset(asset)
            changed.append(asset)
        }
        return changed
    }
}
