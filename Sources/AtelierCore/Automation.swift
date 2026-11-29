import Foundation

public enum AnalysisEngine: String, Codable, Sendable, CaseIterable {
    case appleVision, ollama, chatGPT, openAI, anthropic, compatible
    public var title: String {
        switch self {
        case .appleVision: "Built-in recognition"
        case .ollama: "Local vision model (Ollama)"
        case .chatGPT: "ChatGPT account"
        case .openAI: "OpenAI API"
        case .anthropic: "Claude API"
        case .compatible: "Compatible API"
        }
    }
    public var usesAPIKey: Bool { [.openAI, .anthropic, .compatible].contains(self) }
    public var usesRemoteProcessing: Bool { usesAPIKey || self == .chatGPT }
}

public struct AutomationSettings: Codable, Equatable, Sendable {
    public var automaticOnImport = true
    public var engine: AnalysisEngine = .ollama
    public var model = "qwen2.5vl:3b"
    public var customInstructions = "Describe the subject, visual style, colors, and composition. Use concise English labels useful for a creative reference library."
    public var categories = Self.defaultCategories
    public var categoryOrder: [String]? = nil
    public var colorSchemeName: String? = nil
    public var accentHex: String? = nil
    public var textHex: String? = nil
    public var apiConnections: [String: APIConnectionSettings]? = nil
    public var chatGPTAccountID: String? = nil
    public var chatGPTModel: String? = nil
    public var allowChatGPTImageUploads: Bool? = nil
    public static let defaultCategories = ["Architecture & interiors", "People & portraits", "Nature & landscapes", "Animals",
        "Food & drink", "Products & objects", "Design & illustration", "UI & screenshots", "Typography", "Video", "Audio", "Documents"]
    public init() {}

    public func connection(for engine: AnalysisEngine) -> APIConnectionSettings {
        apiConnections?[engine.rawValue] ?? APIConnectionSettings.defaults(for: engine)
    }

    public mutating func setConnection(_ value: APIConnectionSettings, for engine: AnalysisEngine) {
        if apiConnections == nil { apiConnections = [:] }
        apiConnections?[engine.rawValue] = value
    }

    public var validCategories: [String] {
        var seen = Set<String>()
        return categories.compactMap { value in
            let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
            guard !name.isEmpty, name != "Uncategorized", seen.insert(name.lowercased()).inserted else { return nil }
            return name
        }.prefix(50).map { $0 }
    }
}

public struct DetectedLabel: Codable, Equatable, Sendable {
    public let name: String
    public let confidence: Float
    public init(name: String, confidence: Float) { self.name = name; self.confidence = confidence }
}

public struct AssetAnalysis: Codable, Hashable, Sendable {
    public var analyzedAt: Date
    public var engine: String
    public var generatedDescription: String
    public var generatedCategory: String
    public var generatedTags: [String]
    public var recognizedText: String
    public var warning: String?
    public init(engine: String, description: String, category: String, tags: [String], recognizedText: String = "", warning: String? = nil) {
        analyzedAt = Date()
        self.engine = engine
        generatedDescription = String(description.prefix(4000))
        generatedCategory = String(category.prefix(80))
        generatedTags = Self.normalizedTags(tags)
        self.recognizedText = String(recognizedText.prefix(12000))
        self.warning = warning
    }

    public static func normalizedTags(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            let tag = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            guard !tag.isEmpty, seen.insert(tag.lowercased()).inserted else { return nil }
            return tag
        }.prefix(20).map { $0 }
    }
}

extension Asset {
    /// Merge generated fields with the latest record, preserving user-written descriptions and category choices.
    public mutating func apply(_ result: AssetAnalysis) {
        if descriptionText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false
            || descriptionText == analysis?.generatedDescription {
            descriptionText = result.generatedDescription
        }
        if category?.isEmpty != false || category == "Uncategorized" || category == analysis?.generatedCategory {
            category = result.generatedCategory
        }
        var seen = Set(tags.map { $0.lowercased() })
        tags.append(contentsOf: result.generatedTags.filter { seen.insert($0.lowercased()).inserted })
        analysis = result
        analysisError = nil
    }
}

public enum CategoryClassifier {
    // Broad categories are intentionally conservative. User-defined names also match literal detected terms.
    private static let subjects: [(category: String, words: [String])] = [
        ("Architecture & interiors", ["architecture", "building", "house", "interior", "room", "skyscraper", "tower", "bridge", "facade", "furniture", "kitchen", "bedroom", "living room"]),
        ("People & portraits", ["person", "people", "portrait", "human", "face", "man", "woman", "child", "baby", "crowd", "clothing"]),
        ("Nature & landscapes", ["landscape", "nature", "mountain", "forest", "tree", "plant", "flower", "ocean", "sea", "beach", "lake", "river", "sunset", "sky", "cloud", "outdoor"]),
        ("Animals", ["animal", "cat", "dog", "bird", "horse", "fish", "insect", "wildlife", "pet", "mammal", "butterfly"]),
        ("Food & drink", ["food", "fruit", "vegetable", "meal", "dish", "drink", "coffee", "bread", "cake", "wine", "dessert"]),
        ("Products & objects", ["product", "object", "bottle", "packaging", "tool", "device", "electronic", "vehicle", "car", "shoe", "bag", "watch", "jewelry"]),
        ("Design & illustration", ["art", "illustration", "drawing", "painting", "graphic", "cartoon", "abstract", "pattern", "design", "logo", "sculpture"]),
        ("UI & screenshots", ["screenshot", "interface", "website", "webpage", "dashboard", "software", "application", "screen"]),
        ("Typography", ["typography", "lettering", "font", "typeface", "calligraphy"])
    ]

    public static func category(labels: [DetectedLabel], kind: AssetKind, categories: [String]) -> String {
        let formatCategory: String? = switch kind {
        case .audio: "Audio"
        case .video: "Video"
        case .font: "Typography"
        case .document: "Documents"
        case .image: nil
        }
        if let formatCategory, categories.contains(formatCategory) { return formatCategory }
        var winner = "Uncategorized"
        var best: Float = 0
        for category in categories {
            let hints = subjects.first { $0.category == category }?.words
                ?? category.lowercased().split(whereSeparator: { !$0.isLetter }).filter { $0.count > 2 }.map(String.init)
            let score = labels.filter { label in
                let terms = label.name.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
                return hints.contains { hint in terms.contains(hint) || label.name.lowercased() == hint }
            }.map(\.confidence).max() ?? 0
            if score > best && score >= 0.12 { winner = category; best = score }
        }
        return winner
    }
}
