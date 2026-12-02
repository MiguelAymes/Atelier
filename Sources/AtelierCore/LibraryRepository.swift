import Foundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

public actor LibraryRepository {
    public nonisolated let root: URL
    private let database: Database
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(root: URL) throws {
        self.root = root
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("Originals"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("Thumbnails"), withIntermediateDirectories: true)
        database = try Database(url: root.appendingPathComponent("Library.sqlite"))
    }

    public nonisolated func fileURL(for asset: Asset) -> URL {
        if let path = asset.originalPath { return URL(fileURLWithPath: path) }
        return root.appendingPathComponent("Originals").appendingPathComponent(asset.storedName)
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
            try? FileManager.default.trashItem(at: fileURL(for: asset), resultingItemURL: nil)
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
        let type = UTType(filenameExtension: ext)
        let suffix = ext.lowercased()
        let kind: AssetKind
        // Common formats remain usable when Launch Services is unavailable (for example in a test runner).
        if ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "tiff", "tif", "bmp", "ico", "svg", "psd", "exr", "dng", "cr2", "cr3", "nef", "arw"].contains(suffix)
            || type?.conforms(to: .image) == true { kind = .image }
        else if ["mp4", "mov", "m4v", "webm", "mkv", "avi", "mpeg", "mpg"].contains(suffix)
            || type?.conforms(to: .movie) == true { kind = .video }
        else if ["mp3", "wav", "aif", "aiff", "m4a", "aac", "flac", "ogg", "opus"].contains(suffix)
            || type?.conforms(to: .audio) == true { kind = .audio }
        else if ["ttf", "otf", "woff", "woff2", "ttc"].contains(suffix) { kind = .font }
        else { kind = .document }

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
            try database.execute("INSERT INTO assets (id, digest, added, payload) VALUES (?, ?, ?, ?)",
                values: [id.uuidString, digest, String(asset.added.timeIntervalSince1970), try payload(asset)])
            return .imported(asset)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            ThumbnailCache.remove(in: root, id: id)
            throw error
        }
    }

    public func repairThumbnail(for asset: Asset) -> Bool {
        let thumbnail = thumbnailURL(for: asset)
        guard !FileManager.default.fileExists(atPath: thumbnail.path) else { return false }
        let source = fileURL(for: asset)
        if asset.kind == .video { _ = MediaThumbnail.video(source: source, destination: thumbnail) }
        else if asset.kind == .image { _ = MediaThumbnail.image(source: source, destination: thumbnail) }
        else if (asset.originalName as NSString).pathExtension.lowercased() == "pdf" { _ = MediaThumbnail.pdf(source: source, destination: thumbnail) }
        ThumbnailCache.compactPNG(at: thumbnail)
        return FileManager.default.fileExists(atPath: thumbnailURL(for: asset).path)
    }

    public func update(_ asset: Asset) throws {
        guard !(try database.rows("SELECT id FROM assets WHERE id = ?", values: [asset.id.uuidString])).isEmpty else {
            throw LibraryError.missingAsset
        }
        var asset = asset
        asset.rating = min(5, max(0, asset.rating))
        asset.tags = Array(Set(asset.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        try database.execute("UPDATE assets SET payload = ? WHERE id = ?", values: [try payload(asset), asset.id.uuidString])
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
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hasher.update(data: data) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
