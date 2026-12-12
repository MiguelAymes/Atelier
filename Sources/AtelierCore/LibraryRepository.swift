import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

public actor LibraryRepository {
    public nonisolated let root: URL
    private let database: Database
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    var watchState: WatchedLibraryState?
    var watchPending: [String: WatchedFingerprint] = [:]
    var watchAccess: [UUID: WatchedFolderAccess] = [:]
    var watchScanning = false
    var watchScanCursor = 0
    var watchPersistedAt = Date.distantPast
    var watchProgress: [UUID: WatchedScanProgress] = [:]
    var watchOutcomes: [UUID: [String: WatchedFileOutcome]] = [:]

    public init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("Originals"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Thumbnails"), withIntermediateDirectories: true)
        database = try Database(url: root.appendingPathComponent("Library.sqlite"))
    }

    public nonisolated func fileURL(for asset: Asset) -> URL {
        if let path = asset.originalPath {
            if asset.sourceMissing == true {
                // The path can now contain a different, deduplicated version.
                // Never export or preview those bytes under an old asset ID.
                return root.appendingPathComponent("UnavailableSources").appendingPathComponent(asset.storedName)
            }
            if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
            if let source = asset.watchedSources?.first(where: { !$0.isMissing && FileManager.default.fileExists(atPath: $0.path) }) {
                return URL(fileURLWithPath: source.path)
            }
            return URL(fileURLWithPath: path)
        }
        let managed = root.appendingPathComponent("Originals").appendingPathComponent(asset.storedName)
        if !FileManager.default.fileExists(atPath: managed.path),
           let source = asset.watchedSources?.first(where: { !$0.isMissing && FileManager.default.fileExists(atPath: $0.path) }) {
            return URL(fileURLWithPath: source.path)
        }
        return managed
    }

    public nonisolated func thumbnailURL(for asset: Asset) -> URL {
        ThumbnailCache.url(in: root, id: asset.id)
    }

    public func assets() throws -> [Asset] {
        try database.rows("SELECT payload FROM assets ORDER BY added DESC").map { try decoder.decode(Asset.self, from: Data($0[0].utf8)) }
    }

    public func customOrder() throws -> [UUID] {
        let url = root.appendingPathComponent("CustomOrder.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try decoder.decode([UUID].self, from: Data(contentsOf: url))
    }
    public func saveCustomOrder(_ ids: [UUID]) throws {
        try encoder.encode(ids).write(to: root.appendingPathComponent("CustomOrder.json"), options: .atomic)
    }

    public func moodboards() throws -> [Moodboard] {
        let url = root.appendingPathComponent("Moodboards.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try decoder.decode([Moodboard].self, from: Data(contentsOf: url))
    }

    public func saveMoodboards(_ boards: [Moodboard]) throws {
        try encoder.encode(boards).write(to: root.appendingPathComponent("Moodboards.json"), options: .atomic)
    }

    public func folders() throws -> [AssetFolder] {
        try database.rows("SELECT id, name FROM folders ORDER BY name COLLATE NOCASE").compactMap {
            guard let id = UUID(uuidString: $0[0]) else { return nil }
            return AssetFolder(id: id, name: $0[1])
        }
    }

    public func automationSettings() throws -> AutomationSettings {
        let path = root.appendingPathComponent("Automation.json")
        guard FileManager.default.fileExists(atPath: path.path) else { return AutomationSettings() }
        return try decoder.decode(AutomationSettings.self, from: Data(contentsOf: path))
    }

    public func saveAutomationSettings(_ settings: AutomationSettings) throws {
        try encoder.encode(settings).write(to: root.appendingPathComponent("Automation.json"), options: .atomic)
    }

    public func files(in directory: URL) throws -> [URL] {
        var failure: (any Error)?
        guard let enumerator = FileManager.default.enumerator(at: directory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, error in failure = error; return false }) else {
            throw LibraryError.invalidFile(directory.lastPathComponent)
        }
        var files: [URL] = []
        for case let child as URL in enumerator {
            let info = try child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if info.isRegularFile == true && info.isSymbolicLink != true { files.append(child) }
        }
        if let failure { throw failure }
        return files.sorted { $0.path < $1.path }
    }

    public func createFolder(name: String) throws -> AssetFolder {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LibraryError.invalidFolder }
        let folder = AssetFolder(name: name)
        try database.execute("INSERT INTO folders (id, name) VALUES (?, ?)", values: [folder.id.uuidString, folder.name])
        return folder
    }

    public func updateFolder(_ folder: AssetFolder) throws {
        try database.execute("UPDATE folders SET name = ? WHERE id = ?", values: [folder.name, folder.id.uuidString])
    }

    public func deleteFolder(id: UUID) throws {
        try database.execute("DELETE FROM folders WHERE id = ?", values: [id.uuidString])
    }

    public func smartFolders() throws -> [SmartFolder] {
        try database.rows("SELECT payload FROM smartfolders ORDER BY name COLLATE NOCASE")
            .compactMap { try? decoder.decode(SmartFolder.self, from: Data($0[0].utf8)) }
    }

    public func saveSmartFolder(_ folder: SmartFolder) throws {
        try database.execute("INSERT INTO smartfolders (id, name, payload) VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET name = excluded.name, payload = excluded.payload",
            values: [folder.id.uuidString, folder.name, String(data: try encoder.encode(folder), encoding: .utf8) ?? "{}" ])
    }

    public func deleteSmartFolder(id: UUID) throws {
        try database.execute("DELETE FROM smartfolders WHERE id = ?", values: [id.uuidString])
    }

    /// Permanently deletes assets: the database row, the managed original,
    /// and the thumbnail. Unrecoverable — callers confirm with the user and
    /// should only pass assets that are in the Trash. Deleting the row also
    /// frees its digest, so the same file can be imported again later.
    public func purgeAssets(ids: [UUID]) throws {
        for id in ids {
            let rows = try database.rows("SELECT payload FROM assets WHERE id = ?", values: [id.uuidString])
            guard let payload = rows.first?.first else { continue }
            let asset = try decoder.decode(Asset.self, from: Data(payload.utf8))
            try database.execute("DELETE FROM assets WHERE id = ?", values: [id.uuidString])
            ThumbnailCache.remove(in: root, id: asset.id)
            if asset.originalPath != nil {
                // Referenced file: the library entry and thumbnail go, the
                // file itself stays exactly where it is.
                continue
            }
            // Managed copy: move it to the macOS Trash rather than erase, so
            // a mistaken purge is recoverable from Finder.
            let managed = root.appendingPathComponent("Originals").appendingPathComponent(asset.storedName)
            try? FileManager.default.trashItem(at: managed, resultingItemURL: nil)
        }
    }

    public func importFile(_ source: URL, folderID: UUID? = nil, reference: Bool = false) throws -> ImportOutcome {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw LibraryError.invalidFile(source.lastPathComponent) }

        let digest = try hash(source)
        if let row = try database.rows("SELECT payload FROM assets WHERE digest = ?", values: [digest]).first {
            var existing = try decoder.decode(Asset.self, from: Data(row[0].utf8))
            if existing.originalPath != nil {
                // Referenced asset: the source is never copied. Re-importing
                // the same digest re-links the entry when its recorded file
                // went missing; otherwise it is simply a duplicate.
                if !FileManager.default.fileExists(atPath: existing.originalPath!) {
                    existing.originalPath = source.path
                    try update(existing)
                    _ = repairThumbnail(for: existing)
                    return .repaired(existing)
                }
                _ = repairThumbnail(for: existing)
                return .duplicate(existing)
            }
            let stored = fileURL(for: existing)
            var recoveredOriginal = false
            if !FileManager.default.fileExists(atPath: stored.path) {
                do {
                    try FileManager.default.copyItem(at: source, to: stored)
                    guard try hash(stored) == digest else { throw LibraryError.invalidFile(source.lastPathComponent) }
                    recoveredOriginal = true
                } catch {
                    try? FileManager.default.removeItem(at: stored)
                    throw error
                }
            }
            let recoveredThumbnail = repairThumbnail(for: existing)
            return recoveredOriginal || recoveredThumbnail ? .repaired(existing) : .duplicate(existing)
        }
        let id = UUID()
        let ext = source.pathExtension
        let storedName = id.uuidString + (ext.isEmpty ? "" : "." + ext)
        let destination = root.appendingPathComponent("Originals").appendingPathComponent(storedName)
        let thumbnail = root.appendingPathComponent("Thumbnails").appendingPathComponent(id.uuidString + ".png")
        let kind = assetKind(for: source)
        let suffix = ext.lowercased()

        do {
            var stored: URL? = nil
            if !reference {
                try FileManager.default.copyItem(at: source, to: destination)
                // Hash the stored copy too: a source modified during import must not be indexed under the wrong digest.
                guard try hash(destination) == digest else { throw LibraryError.invalidFile(source.lastPathComponent) }
                stored = destination
            }
            // In reference mode the file stays where it is; only the thumbnail is written.
            let mediaSource = stored ?? source
            var width: Int?
            var height: Int?
            var colorHexes: [String]? = nil
            if kind == .image {
                (width, height, colorHexes) = MediaThumbnail.image(source: mediaSource, destination: thumbnail)
            } else if kind == .video {
                (width, height) = MediaThumbnail.video(source: mediaSource, destination: thumbnail)
            } else if suffix == "pdf" {
                (width, height, colorHexes) = MediaThumbnail.pdf(source: mediaSource, destination: thumbnail)
            }
            ThumbnailCache.compactPNG(at: thumbnail)
            let asset = Asset(id: id, name: source.deletingPathExtension().lastPathComponent,
                originalName: source.lastPathComponent, storedName: storedName, kind: kind,
                byteCount: Int64(values.fileSize ?? 0), width: width, height: height, added: Date(),
                tags: [], notes: "", rating: 0, isFavorite: false, isTrashed: false,
                folderIDs: folderID.map { [$0] } ?? [], digest: digest, colorHexes: colorHexes,
                originalPath: reference ? source.path : nil)
            if reference, try hash(source) != digest { throw LibraryError.invalidFile(source.lastPathComponent) }
            try database.execute("INSERT INTO assets (id, digest, added, payload) VALUES (?, ?, ?, ?)",
                values: [id.uuidString, digest, String(asset.added.timeIntervalSince1970), try payload(asset)])
            return .imported(asset)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            ThumbnailCache.remove(in: root, id: id)
            throw error
        }
    }

    private func assetKind(for source: URL) -> AssetKind {
        let type = UTType(filenameExtension: source.pathExtension)
        let suffix = source.pathExtension.lowercased()
        let kind: AssetKind
        // Common formats remain usable when Launch Services is unavailable (for example in a test runner).
        if ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp", "ico", "svg", "ai", "psd", "exr", "dng", "cr2", "cr3", "nef", "arw"].contains(suffix)
            || type?.conforms(to: .image) == true { kind = .image }
        else if ["mp4", "mov", "m4v", "webm", "mkv", "avi", "mpeg", "mpg"].contains(suffix)
            || type?.conforms(to: .movie) == true { kind = .video }
        else if ["mp3", "wav", "aif", "aiff", "m4a", "aac", "flac", "ogg", "opus"].contains(suffix)
            || type?.conforms(to: .audio) == true { kind = .audio }
        else if ["ttf", "otf", "woff", "woff2", "ttc"].contains(suffix) { kind = .font }
        else { kind = .document }
        return kind
    }

    public func repairThumbnail(for asset: Asset) -> Bool {
        let thumbnail = thumbnailURL(for: asset)
        guard !FileManager.default.fileExists(atPath: thumbnail.path) else { return false }
        let source = fileURL(for: asset)
        if asset.kind == .video { _ = MediaThumbnail.video(source: source, destination: thumbnail) }
        else if asset.isVisualImage { _ = MediaThumbnail.image(source: source, destination: thumbnail) }
        else if (asset.originalName as NSString).pathExtension.lowercased() == "pdf" { _ = MediaThumbnail.pdf(source: source, destination: thumbnail) }
        ThumbnailCache.compactPNG(at: thumbnail)
        return FileManager.default.fileExists(atPath: thumbnailURL(for: asset).path)
    }

    public func update(_ asset: Asset) throws {
        guard !(try database.rows("SELECT id FROM assets WHERE id = ?", values: [asset.id.uuidString])).isEmpty else {
            throw LibraryError.missingAsset
        }
        var asset = asset
        // A queued inspector save may predate a folder scan. User edits must
        // not overwrite newer source bookkeeping or refreshed file metadata.
        if let current = try watchedAsset(id: asset.id), current.watchedSources != nil || asset.watchedSources != nil || current.sourceMissing != nil || current.createdByWatch == true {
            asset.copyWatchedFileFields(from: current)
        }
        asset.rating = min(5, max(0, asset.rating))
        asset.tags = Array(Set(asset.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        try writeWatchedAsset(asset)
    }

    func watchedAsset(id: UUID) throws -> Asset? {
        guard let row = try database.rows("SELECT payload FROM assets WHERE id = ?", values: [id.uuidString]).first else { return nil }
        return try decoder.decode(Asset.self, from: Data(row[0].utf8))
    }

    func writeWatchedAsset(_ asset: Asset) throws {
        try database.execute("UPDATE assets SET digest = ?, payload = ? WHERE id = ?",
            values: [asset.digest, try payload(asset), asset.id.uuidString])
    }

    /// Keep a unique referenced file's identity and annotations when its bytes
    /// change. Shared duplicates split into a new entry instead of changing
    /// the other source locations' content.
    func importWatchedFile(_ source: URL, previousID: UUID?, previousPath: String?) throws -> (Asset, Bool, Bool) {
        let digest = try hash(source)
        if let row = try database.rows("SELECT payload FROM assets WHERE digest = ?", values: [digest]).first {
            return (try decoder.decode(Asset.self, from: Data(row[0].utf8)), false, false)
        }
        let previous = try previousID.flatMap { try watchedAsset(id: $0) }
        let otherSources = previous?.watchedSources?.contains {
            $0.path != previousPath && $0.path != source.path
        } ?? false
        if var asset = previous, asset.originalPath != nil, !otherSources {
            let thumbnail = root.appendingPathComponent("Thumbnails").appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: thumbnail) }
            var width: Int?, height: Int?, colors: [String]?
            asset.kind = assetKind(for: source)
            if asset.kind == .image { (width, height, colors) = MediaThumbnail.image(source: source, destination: thumbnail) }
            else if asset.kind == .video { (width, height) = MediaThumbnail.video(source: source, destination: thumbnail) }
            else if source.pathExtension.lowercased() == "pdf" { (width, height, colors) = MediaThumbnail.pdf(source: source, destination: thumbnail) }
            guard try hash(source) == digest else { throw LibraryError.invalidFile(source.lastPathComponent) }
            asset.originalPath = source.path; asset.originalName = source.lastPathComponent
            asset.digest = digest
            asset.byteCount = Int64(try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            asset.width = width; asset.height = height; asset.colorHexes = colors
            ThumbnailCache.remove(in: root, id: asset.id)
            if FileManager.default.fileExists(atPath: thumbnail.path) {
                try FileManager.default.moveItem(at: thumbnail, to: root.appendingPathComponent("Thumbnails/\(asset.id.uuidString).png"))
            }
            try writeWatchedAsset(asset)
            return (asset, false, true)
        }
        let outcome = try importFile(source, reference: true)
        var asset: Asset
        let inserted: Bool
        switch outcome {
        case .imported(let value): asset = value; inserted = true
        case .duplicate(let value), .repaired(let value): asset = value; inserted = false
        }
        if inserted {
            asset.createdByWatch = true
            if let previous {
                asset.name = previous.name; asset.tags = previous.tags; asset.notes = previous.notes
                asset.rating = previous.rating; asset.isFavorite = previous.isFavorite
                asset.category = previous.category; asset.descriptionText = previous.descriptionText
                asset.folderIDs = previous.folderIDs; asset.reviewDecision = previous.reviewDecision
                asset.sourcePageURL = previous.sourcePageURL; asset.sourceImageURL = previous.sourceImageURL
                asset.creator = previous.creator; asset.usageNotes = previous.usageNotes
            }
            try writeWatchedAsset(asset)
        }
        return (asset, inserted, false)
    }

    public func export(_ asset: Asset, to destination: URL) throws {
        // copyItem refuses to overwrite existing files, preserving anything already at the destination.
        try FileManager.default.copyItem(at: fileURL(for: asset), to: destination)
    }

    private func payload(_ asset: Asset) throws -> String {
        String(decoding: try encoder.encode(asset), as: UTF8.self)
    }

    private func hash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
