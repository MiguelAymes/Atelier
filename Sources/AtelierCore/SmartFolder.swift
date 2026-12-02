import Foundation

/// A saved search: the full filter state snapshotted under a name and
/// restored on click. The asset kind is stored as its raw value so the
/// payload JSON stays stable across app-side enum changes.
public struct SmartFolder: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var query: String
    public var kindRawValue: String?
    public var colorHex: String?
    public var grayscale: Bool
    public var tags: [String]
    public var matchAllTags: Bool
    public var minRating: Int

    public init(id: UUID = UUID(), name: String, query: String = "", kindRawValue: String? = nil,
        colorHex: String? = nil, grayscale: Bool = false, tags: [String] = [],
        matchAllTags: Bool = true, minRating: Int = 0) {
        self.id = id
        self.name = name
        self.query = query
        self.kindRawValue = kindRawValue
        self.colorHex = colorHex
        self.grayscale = grayscale
        self.tags = tags
        self.matchAllTags = matchAllTags
        self.minRating = minRating
    }
}
