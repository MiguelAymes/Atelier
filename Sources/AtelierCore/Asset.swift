import Foundation

public enum AssetKind: String, Codable, CaseIterable, Sendable {
    case image, video, audio, font, document

    public var symbol: String {
        switch self {
        case .image: "photo"
        case .video: "play.rectangle"
        case .audio: "waveform"
        case .font: "textformat"
        case .document: "doc"
        }
    }

    public var label: String { rawValue.capitalized }
}

public struct Asset: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public let originalName: String
    public let storedName: String
    public let kind: AssetKind
    public let byteCount: Int64
    public let width: Int?
    public let height: Int?
    public let added: Date
    public var tags: [String]
    public var notes: String
    public var rating: Int
    public var isFavorite: Bool
    public var isTrashed: Bool
    public var folderIDs: Set<UUID>
    public let digest: String
    public var descriptionText: String? = nil
    public var category: String? = nil
    public var colorHexes: [String]? = nil
    public var analysis: AssetAnalysis? = nil
    public var analysisError: String? = nil
    /// Set when the library references the file where it lives instead of
    /// keeping a managed copy: fileURL resolves here, nothing was duplicated,
    /// and permanent deletion leaves the file untouched. nil = managed copy.
    public var originalPath: String? = nil

    public var fileExtension: String { (originalName as NSString).pathExtension.uppercased() }
    public var sizeLabel: String { ByteCountFormatter.string(fromByteCount: byteCount, countStyle: .file) }

    public func matches(_ query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        let text = ([name, originalName, notes, descriptionText ?? "", category ?? "", analysis?.recognizedText ?? ""] + tags).joined(separator: " ")
        return words.allSatisfy { text.localizedStandardContains(String($0)) }
    }
}

public struct AssetFolder: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

public enum ImportOutcome: Sendable {
    case imported(Asset)
    case repaired(Asset)
    case duplicate(Asset)
}

public enum LibraryError: LocalizedError {
    case database(String)
    case invalidFile(String)
    case missingAsset
    case invalidFolder

    public var errorDescription: String? {
        switch self {
        case .database(let message): "The library could not be saved: \(message)"
        case .invalidFile(let name): "\(name) is not a readable, regular file."
        case .missingAsset: "This asset is no longer in the library."
        case .invalidFolder: "Enter a folder name."
        }
    }
}
