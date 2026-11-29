import Foundation
import Testing
@testable import AtelierCore

private func importedAsset(_ fixture: Fixture) async throws -> Asset {
    let source = try fixture.file("Study.txt")
    guard case .imported(let asset) = try await fixture.repository.importFile(source) else { throw LibraryError.missingAsset }
    return asset
}

@Test func olderLibrariesDecodeWithoutNewMetadata() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let asset = try await importedAsset(fixture)
    let data = try JSONEncoder().encode(asset)
    var legacy = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    for field in ["descriptionText", "category", "analysis", "analysisError"] { legacy.removeValue(forKey: field) }
    let restored = try JSONDecoder().decode(Asset.self, from: JSONSerialization.data(withJSONObject: legacy))
    #expect(restored.id == asset.id)
    #expect(restored.category == nil && restored.descriptionText == nil && restored.analysis == nil)
}

@Test func automationMergesLabelsAndPreservesUserTextAndCategory() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    var asset = try await importedAsset(fixture)
    asset.tags = ["Personal", "WARM"]
    asset.notes = "Keep this for my next project"
    asset.descriptionText = "My hand-written description"
    asset.category = "My references"
    let result = AssetAnalysis(engine: "Test", description: "Generated summary", category: "Design & illustration", tags: ["warm", "graphic", "graphic"])
    asset.apply(result)
    #expect(asset.descriptionText == "My hand-written description")
    #expect(asset.category == "My references")
    #expect(asset.notes == "Keep this for my next project")
    #expect(asset.tags == ["Personal", "WARM", "graphic"])
    #expect(asset.analysis?.generatedDescription == "Generated summary")
}

@Test func generatedFieldsCanRefreshAndRemainSearchableAfterReopen() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    var asset = try await importedAsset(fixture)
    asset.apply(AssetAnalysis(engine: "Test", description: "A stone courtyard", category: "Architecture & interiors", tags: ["stone"], recognizedText: "ATELIER"))
    asset.apply(AssetAnalysis(engine: "Test", description: "A sunlit stone courtyard", category: "Architecture & interiors", tags: ["sunlight"], recognizedText: "ATELIER"))
    #expect(asset.descriptionText == "A sunlit stone courtyard")
    try await fixture.repository.update(asset)
    let reopened = try LibraryRepository(root: fixture.root)
    let restored = try #require(try await reopened.assets().first)
    #expect(restored.matches("sunlit interiors"))
    #expect(restored.matches("ATELIER"))
    #expect(restored.analysis?.engine == "Test")
    #expect(restored.tags.contains("stone") && restored.tags.contains("sunlight"))
}

@Test func confidenceThresholdAndCustomCategoryMatching() {
    let defaults = AutomationSettings.defaultCategories
    #expect(CategoryClassifier.category(labels: [.init(name: "cat", confidence: 0.91)], kind: .image, categories: defaults) == "Animals")
    #expect(CategoryClassifier.category(labels: [.init(name: "building", confidence: 0.05)], kind: .image, categories: defaults) == "Uncategorized")
    #expect(CategoryClassifier.category(labels: [.init(name: "ceramics", confidence: 0.8)], kind: .image, categories: ["Ceramics"]) == "Ceramics")
    #expect(CategoryClassifier.category(labels: [], kind: .audio, categories: defaults) == "Audio")
    #expect(CategoryClassifier.category(labels: [], kind: .font, categories: defaults) == "Typography")
}

@Test func modelOutputValidationIsBoundedAndUsesAllowedCategories() throws {
    var settings = AutomationSettings()
    settings.categories = ["Architecture"]
    let result = try LocalVisionClient.decodeAnalysis(content: """
        {"description":"A terracotta building.","tags":[" warm ","WARM","architecture",""],"category":"Invented category"}
        """, settings: settings)
    #expect(result.generatedTags == ["warm", "architecture"])
    #expect(result.generatedCategory == "Uncategorized")
    #expect(throws: AnalysisError.self) { try LocalVisionClient.decodeAnalysis(content: "{}", settings: settings) }
    #expect(throws: AnalysisError.self) {
        try LocalVisionClient.decodeAnalysis(content: "{\"description\":\" \",\"tags\":[],\"category\":\"Architecture\"}", settings: settings)
    }
}

@Test func nameSuggestionAndInstructionsSurviveOldLibraries() throws {
    let settings = AutomationSettings()
    var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
    legacy.removeValue(forKey: "namingInstructions")
    let restored = try JSONDecoder().decode(AutomationSettings.self, from: JSONSerialization.data(withJSONObject: legacy))
    #expect(restored.namingInstructions == nil)
    #expect(restored.backgroundHex == nil)

    let result = try LocalVisionClient.decodeAnalysis(content: """
        {"description":"A red bird on a branch.","tags":["bird"],"category":"Animals","name":"  Red Bird on a Branch.webp  "}
        """, settings: settings)
    #expect(AssetNameSuggestion.from(result) == "Red Bird on a Branch")
    #expect(AssetNameSuggestion.clean("\"Blue / Green\nStudy.png\"") == "Blue Green Study")
}

@Test func modelOutputDecodingSurvivesWrappedAndRelaxedPayloads() throws {
    var settings = AutomationSettings()
    settings.categories = ["Architecture", "Nature & landscapes"]
    let fenced = """
        ```json
        {"description":"A quiet courtyard.","tags":["courtyard","shade"],"category":"Architecture"}
        ```
        """
    let fencedResult = try LocalVisionClient.decodeAnalysis(content: fenced, settings: settings)
    #expect(fencedResult.generatedCategory == "Architecture")
    #expect(fencedResult.generatedTags.contains("courtyard"))

    let reasoned = """
        <think>The image shows plants.</think>
        Here is the JSON you asked for:
        {"description":"Ferns beside a wall.","tags":"ferns, green, wall","category":"Nature & landscapes"} — hope this helps!
        """
    let reasonedResult = try LocalVisionClient.decodeAnalysis(content: reasoned, settings: settings)
    #expect(reasonedResult.generatedTags.contains("ferns"))
    #expect(reasonedResult.generatedCategory == "Nature & landscapes")

    let missingCategory = "{\"description\":\"A shape.\",\"tags\":[\"circle\"]}"
    let fallback = try LocalVisionClient.decodeAnalysis(content: missingCategory, settings: settings)
    #expect(fallback.generatedCategory == "Uncategorized")

    #expect(throws: AnalysisError.self) {
        try LocalVisionClient.decodeAnalysis(content: "not json at all", settings: settings)
    }
}

@Test func organizationSettingsArePerLibraryAndPersist() async throws {
    let first = try Fixture()
    let second = try Fixture()
    defer { first.clean(); second.clean() }
    var settings = AutomationSettings()
    settings.automaticOnImport = false
    settings.engine = .appleVision
    settings.categories = [" Design ", "design", "", "Uncategorized", "Objects"]
    #expect(settings.validCategories == ["Design", "Objects"])
    try await first.repository.saveAutomationSettings(settings)
    #expect(try await first.repository.automationSettings() == settings)
    #expect(try await second.repository.automationSettings().automaticOnImport)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["ATELIER_RUN_LOCAL_INFERENCE_TESTS"] == "1"))
func liveLocalVisionGeneratesAndPersistsMetadata() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    let source: URL
    if let path = ProcessInfo.processInfo.environment["ATELIER_VISION_TEST_IMAGE"] { source = URL(fileURLWithPath: path) }
    else { source = try fixture.image() }
    guard case .imported(var asset) = try await fixture.repository.importFile(source) else { throw LibraryError.missingAsset }
    let settings = AutomationSettings()
    let result = try await AssetAnalyzer().analyze(asset: asset, fileURL: fixture.repository.fileURL(for: asset), settings: settings)
    #expect(!result.generatedDescription.isEmpty)
    #expect(!result.generatedTags.isEmpty)
    #expect(result.engine == "Ollama · qwen2.5vl:3b")
    #expect((settings.validCategories + ["Uncategorized"]).contains(result.generatedCategory))
    asset.apply(result)
    try await fixture.repository.update(asset)
    let restored = try #require(try await fixture.repository.assets().first)
    #expect(restored.descriptionText == result.generatedDescription)
    #expect(restored.category == result.generatedCategory)
    print("LOCAL_VISION_RESULT " + String(decoding: try JSONEncoder().encode(result), as: UTF8.self))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["ATELIER_RUN_APPLE_VISION_TESTS"] == "1"))
func liveBuiltInRecognitionWorksWithoutOllama() async throws {
    let fixture = try Fixture()
    defer { fixture.clean() }
    guard case .imported(let asset) = try await fixture.repository.importFile(fixture.image()) else { throw LibraryError.missingAsset }
    var settings = AutomationSettings()
    settings.engine = .appleVision
    let result = try await AssetAnalyzer().analyze(asset: asset, fileURL: fixture.repository.fileURL(for: asset), settings: settings)
    #expect(result.engine == "Apple Vision")
    #expect(!result.generatedDescription.isEmpty)
    #expect(result.warning == nil)
}
