import SwiftUI
import AppKit
import AtelierCore
import Observation
import UniformTypeIdentifiers
import ImageIO

enum LibraryScope: Hashable {
    case all, favorites, recent, untagged, trash, folder(UUID), watched(UUID), tag(String), category(String)
}

enum AssetSort: String, CaseIterable {
    case newest = "Newest first", oldest = "Oldest first", name = "Name", size = "File size", color = "Color", custom = "Custom"
}

enum AssetDisplayMode: String, CaseIterable {
    case grid, list
}

enum AssetAnalysisState: Equatable {
    case idle, queued, processing, succeeded, failed
}

@MainActor @Observable
final class LibraryModel {
    var appearance: AutomationSettings?
    let repository: LibraryRepository
    var assets: [Asset] = [] { didSet { assetRevision &+= 1 } }
    private var assetRevision = 0
    @ObservationIgnored private var moodboardEligibilityCache: (revision: Int, ids: Set<UUID>)?

    /// A single library pass, shared by every card menu until assets change.
    var moodboardEligibleIDs: Set<UUID> {
        let revision = assetRevision
        if let cached = moodboardEligibilityCache, cached.revision == revision { return cached.ids }
        let visual = assets.filter { !$0.isTrashed && $0.isVisualImage }
        let stacks = Set(visual.compactMap(\.stackID))
        let ids = Set(assets.lazy.filter { !$0.isTrashed && ($0.isVisualImage || $0.stackID.map { stacks.contains($0) } == true) }.map(\.id))
        moodboardEligibilityCache = (revision, ids)
        return ids
    }
    @ObservationIgnored private var sidebarCountCache: (revision: Int, expires: Date, counts: [LibraryScope: Int])?
    @ObservationIgnored private var tagListCache: (revision: Int, tags: [String])?
    @ObservationIgnored private var visibleAssetCache: (key: BrowserFilterKey, expires: Date, assets: [Asset], counts: [AssetKind: Int])?
    @ObservationIgnored private var browserAssetCache: (generation: Int, expanded: Set<UUID>, assets: [Asset])?
    @ObservationIgnored private var visibleAssetGeneration = 0
    private var customOrderRevision = 0

    private struct BrowserFilterKey: Equatable {
        let revision: Int
        let scope: LibraryScope
        let query: String
        let kind: AssetKind?
        let tags: Set<String>
        let matchAll: Bool
        let review: String?
        let rating: Int
        let color: String?
        let accuracy: Int
        let grayscale: Bool
        let sort: AssetSort
        let orderRevision: Int
    }
    var folders: [AssetFolder] = []
    var watchedFolders: [WatchedFolder] = []
    var presentWatchedFolders = false
    var isScanningFolders = false
    var scanningFolderID: UUID?
    var watchedProgress: [UUID: WatchedScanProgress] = [:]
    var folderPauseRequests: [UUID: Bool] = [:]
    var watchedFolderError: String?
    @ObservationIgnored var folderWatchTask: Task<Void, Never>?
    @ObservationIgnored var watchedScanTask: Task<Void, Never>?
    var scope: LibraryScope = .all
    var query = ""
    var kind: AssetKind?
    /// Multi-tag filtering: selected tags combine by ALL (AND) or ANY (OR).
    var selectedTags: Set<String> = []
    /// Cards carried by an in-flight internal drag. The grid hides them, so
    /// only the drag ghost and the opening gap are visible.
    var draggingIDs: Set<UUID> = []
    var tagMatchAll = true
    /// Minimum star rating for the culling filter (0 = no filter).
    var reviewFilter: String?
    var minRating = 0
    var smartFolders: [SmartFolder] = []
    var colorFilterHex: String?
    var colorAccuracy = ColorSearch.defaultAccuracy
    var colorFilterGrayscale = false
    var sort: AssetSort = .newest
    var customOrder: [UUID] = [] { didSet { customOrderRevision &+= 1 } }
    private var orderSaveTask: Task<Void, Never>?
    var selectedIDs: Set<UUID> = []
    var thumbnailSize: Double = 190
    var displayMode: AssetDisplayMode = .grid
    var thumbnailRevision = 0
    var showInspector = true
    var expandedStacks: Set<UUID> = []
    var moodboards: [Moodboard] = []
    var activeMoodboardID: UUID?
    var boardSaveTask: Task<Void, Never>?
    var presentStudio = false
    var studioTab = StudioTab.compare
    var isLoading = true
    var isImporting = false
    var importProgress = 0.0
    var status = "Your ideas, in good company."
    var errorMessage: String?
    var previewURL: URL?
    var previewVideoAsset: Asset?
    var previewAnimatedAsset: Asset?
    var previewImageAsset: Asset?
    var presentNewFolder = false
    var settingsSection: AtelierSettingsSection?

    func openSettings(_ section: AtelierSettingsSection = .importStorage) {
        guard !isOrganizing, settingsSection == nil else { return }
        settingsSection = section
    }
    var presentCommandPalette = false
    var presentTour = false
    var libraryUndoActions: [LibraryUndoAction] = []
    var importState: ActivityState = .idle
    var exportState: ActivityState = .idle
    var exportMessage = ""
    var exportAssetID: UUID?
    var retryExport: (() -> Void)?
    var organizeState: ActivityState = .idle
    var retryOrganize: (() -> Void)?
    var operationState: ActivityState = .idle
    var retryImport: (() -> Void)?
    var operationMessage = ""
    var retryOperation: (() -> Void)?
    var toast: ToastMessage?
    private var toastDismissTask: Task<Void, Never>?
    var automationSettings = AutomationSettings()
    var isOrganizing = false
    var organizingStatus = ""
    var organizingProgress = 0.0
    var processingID: UUID?
    var recentAnalysisResults: [UUID: Bool] = [:]
    private var analysisResultTokens: [UUID: UUID] = [:]
    private let analyzer = AssetAnalyzer()
    private var analysisQueue: [UUID] = []
    private var queuedAnalysisIDs: Set<UUID> = []
    private var analysisTask: Task<Void, Never>?
    private var analysisTotal = 0
    private var analysisCompleted = 0
    private var automationSuspended = false
    private var saveTask: Task<Void, Never>?

    /// The macOS system appearance, read from the system preference rather
    /// than `NSApp.effectiveAppearance` — that value reflects any override
    /// this app applied via `preferredColorScheme`, so it cannot be used to
    /// resolve the "System" theme (e.g. Light → System while macOS is dark).
    var systemIsDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    // Token is only passed to the thread-safe removeObserver(_:), so the
    // unsafe isolation escape is bounded to that call in deinit.
    nonisolated(unsafe) private var systemAppearanceObserver: NSObjectProtocol?

    init(repository: LibraryRepository) {
        self.repository = repository
        systemAppearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
            MainActor.assumeIsolated { self?.systemIsDark = isDark }
        }
    }

    deinit {
        if let systemAppearanceObserver {
            DistributedNotificationCenter.default().removeObserver(systemAppearanceObserver)
        }
    }

    var visibleAssets: [Asset] {
        // Read every input even on a cache hit so Observation still tracks
        // filter changes. Selection, hover, and geometry are not inputs.
        let key = BrowserFilterKey(revision: assetRevision, scope: scope, query: query, kind: kind,
            tags: selectedTags, matchAll: tagMatchAll, review: reviewFilter, rating: minRating,
            color: colorFilterHex, accuracy: colorAccuracy, grayscale: colorFilterGrayscale,
            sort: sort, orderRevision: customOrderRevision)
        let now = Date()
        if let cached = visibleAssetCache, cached.key == key, now < cached.expires {
            return cached.assets
        }
        let filtered = assets.filter { matchesCurrentFilters($0) }
        var counts: [AssetKind: Int] = [:]
        for asset in filtered { counts[asset.kind, default: 0] += 1 }
        let result = kind.map { kind in filtered.filter { $0.kind == kind } } ?? filtered
        let positions = sort == .custom
            ? Dictionary(uniqueKeysWithValues: customOrder.enumerated().map { ($0.element, $0.offset) }) : [:]
        let sorted = result.sorted {
            switch sort {
            case .newest: return $0.added > $1.added
            case .oldest: return $0.added < $1.added
            case .name: return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case .size: return $0.byteCount > $1.byteCount
            case .color: return Self.byHue($0, $1)
            case .custom:
                if let a = positions[$0.id], let b = positions[$1.id] { return a < b }
                if positions[$0.id] != nil { return true }
                if positions[$1.id] != nil { return false }
                return $0.added == $1.added ? $0.id.uuidString < $1.id.uuidString : $0.added > $1.added
            }
        }
        // A Recent result must also expire as assets age out, without an edit.
        let expires = scope == .recent
            ? assets.lazy.filter { !$0.isTrashed }.map { $0.added.addingTimeInterval(7 * 86400) }.filter { $0 > now }.min() ?? .distantFuture
            : .distantFuture
        visibleAssetCache = (key, expires, sorted, counts)
        visibleAssetGeneration &+= 1
        return sorted
    }

    /// Counts reflect the current collection, search, and color filter, but
    /// ignore the chosen file type so every tab stays informative.
    var kindCounts: [AssetKind: Int] {
        _ = visibleAssets
        return visibleAssetCache?.counts ?? [:]
    }

    var browserAssets: [Asset] {
        let visible = visibleAssets
        let expanded = expandedStacks
        if let cached = browserAssetCache, cached.generation == visibleAssetGeneration, cached.expanded == expanded {
            return cached.assets
        }
        let grouped = Dictionary(grouping: visible.compactMap { asset in asset.stackID.map { ($0, asset) } }, by: { $0.0 })
        let covers = grouped.mapValues { members in members.first(where: { $0.1.isStackCover == true })?.1.id ?? members[0].1.id }
        let result = visible.filter { asset in
            guard let stack = asset.stackID else { return true }
            return expanded.contains(stack) || covers[stack] == asset.id
        }
        browserAssetCache = (visibleAssetGeneration, expanded, result)
        return result
    }

    private func matchesCurrentFilters(_ asset: Asset) -> Bool {
        let inScope: Bool
        switch scope {
        case .all: inScope = !asset.isTrashed
        case .favorites: inScope = !asset.isTrashed && asset.isFavorite
        case .recent: inScope = !asset.isTrashed && asset.added > Date().addingTimeInterval(-7 * 86400)
        case .untagged: inScope = !asset.isTrashed && asset.tags.isEmpty
        case .trash: inScope = asset.isTrashed
        case .folder(let id): inScope = !asset.isTrashed && asset.folderIDs.contains(id)
        case .watched(let id): inScope = !asset.isTrashed && (asset.watchedSources?.contains { $0.folderID == id } ?? false)
        case .tag(let tag): inScope = !asset.isTrashed && hasTag(asset, tag)
        case .category(let category): inScope = !asset.isTrashed && (asset.category ?? "Uncategorized") == category
        }
        return inScope && (query.isEmpty || asset.matches(query)) && matchesColorFilter(asset)
            && matchesTagFilter(asset) && asset.rating >= minRating
            && (reviewFilter == nil || (asset.reviewDecision ?? "unreviewed") == reviewFilter)
    }

    /// Tags are matched case-insensitively everywhere they filter or count,
    /// so "3D render" and "3d Render" read as one tag.
    private func hasTag(_ asset: Asset, _ tag: String) -> Bool {
        asset.tags.contains { Self.tagKey($0) == Self.tagKey(tag) }
    }

    private func matchesTagFilter(_ asset: Asset) -> Bool {
        guard !selectedTags.isEmpty else { return true }
        return tagMatchAll
            ? selectedTags.allSatisfy { hasTag(asset, $0) }
            : selectedTags.contains { hasTag(asset, $0) }
    }

    /// Toggles a tag into the multi-tag filter.
    func selectSidebarTag(_ tag: String, extending: Bool) {
        if extending { toggleTag(tag) } else { selectedTags = [tag] }
    }

    func toggleTag(_ tag: String) {
        if selectedTags.contains(tag) { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
    }

    func analysisState(for asset: Asset) -> AssetAnalysisState {
        if processingID == asset.id { return .processing }
        if queuedAnalysisIDs.contains(asset.id) { return .queued }
        if let succeeded = recentAnalysisResults[asset.id] { return succeeded ? .succeeded : .failed }
        if asset.analysisError != nil { return .failed }
        return .idle
    }

    private func showAnalysisResult(_ succeeded: Bool, for id: UUID) {
        let token = UUID()
        analysisResultTokens[id] = token
        recentAnalysisResults[id] = succeeded
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, self.analysisResultTokens[id] == token else { return }
            self.recentAnalysisResults[id] = nil
            self.analysisResultTokens[id] = nil
        }
    }

    var selectedAsset: Asset? { assets.first { selectedIDs.contains($0.id) } }
    var colorFilterActive: Bool { colorFilterHex != nil || colorFilterGrayscale }

    /// Compiled color query, rebuilt only when the hex or accuracy changes;
    /// swatch Lab values are memoized in ColorMath.
    @ObservationIgnored private var colorQuery: ColorSearch.PreparedQuery?
    @ObservationIgnored private var colorQueryKey = ""

    private func matchesColorFilter(_ asset: Asset) -> Bool {
        if colorFilterGrayscale { return ColorSearch.isGrayscale(hexes: asset.colorHexes) }
        guard colorFilterHex != nil else { return true }
        let key = "\(colorFilterHex ?? "")·\(colorAccuracy)"
        if colorQueryKey != key {
            colorQueryKey = key
            colorQuery = colorFilterHex.flatMap { ColorSearch.prepare(query: $0, accuracy: colorAccuracy) }
        }
        return colorQuery?.matches(hexes: asset.colorHexes) ?? false
    }

    func clearColorFilter() {
        colorFilterHex = nil
        colorFilterGrayscale = false
    }
    var activeAssets: [Asset] { assets.filter { !$0.isTrashed } }
    var tags: [String] {
        let revision = assetRevision
        if let cached = tagListCache, cached.revision == revision { return cached.tags }
        // Case-insensitive fold: variants of one tag share a sidebar row,
        // shown in the casing of the earliest asset that carried it.
        var seen = Set<String>()
        var folded: [String] = []
        for tag in activeAssets.flatMap(\.tags) where seen.insert(Self.tagKey(tag)).inserted {
            folded.append(tag)
        }
        let sorted = folded.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        tagListCache = (revision, sorted)
        return sorted
    }
    var categories: [String] {
        let configured = automationSettings.validCategories
        let observed = Set(activeAssets.compactMap(\.category)).subtracting(configured).subtracting(["Uncategorized"]).sorted()
        let available = configured + observed + ["Uncategorized"]
        guard let order = automationSettings.categoryOrder else { return available }
        return order.filter { available.contains($0) } + available.filter { !order.contains($0) }
    }
    var unorganizedIDs: [UUID] { activeAssets.filter { $0.analysis == nil }.map(\.id) }
    var title: String {
        switch scope {
        case .all: "All assets"
        case .favorites: "Favorites"
        case .recent: "Recently added"
        case .untagged: "Untagged"
        case .trash: "Trash"
        case .folder(let id): folders.first { $0.id == id }?.name ?? "Folder"
        case .watched(let id): watchedFolders.first { $0.id == id }?.name ?? "Watched folder"
        case .tag(let tag): tag
        case .category(let category): category
        }
    }

    private static func tagKey(_ tag: String) -> String {
        tag.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    func count(for scope: LibraryScope) -> Int {
        let revision = assetRevision // Keeps cached reads observed by SwiftUI.
        let now = Date()
        if sidebarCountCache?.revision != revision || now >= (sidebarCountCache?.expires ?? .distantPast) {
            var counts: [LibraryScope: Int] = [:]
            var expires = Date.distantFuture
            for asset in assets {
                if asset.isTrashed { counts[.trash, default: 0] += 1; continue }
                counts[.all, default: 0] += 1
                if asset.isFavorite { counts[.favorites, default: 0] += 1 }
                if asset.tags.isEmpty { counts[.untagged, default: 0] += 1 }
                let expiry = asset.added.addingTimeInterval(7 * 86400)
                if expiry > now {
                    counts[.recent, default: 0] += 1
                    expires = min(expires, expiry)
                }
                counts[.category(asset.category ?? "Uncategorized"), default: 0] += 1
                for folder in asset.folderIDs { counts[.folder(folder), default: 0] += 1 }
                for folder in Set((asset.watchedSources ?? []).map(\.folderID)) { counts[.watched(folder), default: 0] += 1 }
                for tag in Set(asset.tags.map(Self.tagKey)) { counts[.tag(tag), default: 0] += 1 }
            }
            sidebarCountCache = (revision, expires, counts)
        }
        let key: LibraryScope = if case .tag(let tag) = scope { .tag(Self.tagKey(tag)) } else { scope }
        return sidebarCountCache?.counts[key] ?? 0
    }

    /// Rainbow shelf: order by the hue of the first stored swatch; assets
    /// without palette data sit at the end in name order.
    nonisolated private static func byHue(_ lhs: Asset, _ rhs: Asset) -> Bool {
        let left = lhs.colorHexes?.first.flatMap(ColorMath.hue(hex:))
        let right = rhs.colorHexes?.first.flatMap(ColorMath.hue(hex:))
        switch (left, right) {
        case let (l?, r?): return l == r ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending : l < r
        case (nil, _?): return false
        case (_?, nil): return true
        default: return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// Match count for a smart folder without applying it.
    func count(forSmart folder: SmartFolder) -> Int {
        let prepared = folder.colorHex.flatMap { ColorSearch.prepare(query: $0, accuracy: colorAccuracy) }
        return assets.filter { asset in
            !asset.isTrashed
                && (folder.query.isEmpty || asset.matches(folder.query))
                && (folder.kindRawValue.flatMap(AssetKind.init(rawValue:)) == nil || asset.kind.rawValue == folder.kindRawValue)
                && (folder.colorHex == nil || prepared?.matches(hexes: asset.colorHexes) == true)
                && (!folder.grayscale || ColorSearch.isGrayscale(hexes: asset.colorHexes))
                && (folder.tags.isEmpty || (folder.matchAllTags
                    ? folder.tags.allSatisfy { hasTag(asset, $0) }
                    : folder.tags.contains { hasTag(asset, $0) }))
                && asset.rating >= folder.minRating
        }.count
    }

    func navigate(_ scope: LibraryScope) {
        // A fresh view starts from a clean filter slate; smart folders set
        // their own state right after navigating.
        selectedTags = []
        reviewFilter = nil
        minRating = 0
        self.scope = scope
        selectedIDs = []
    }

    // MARK: Smart folders

    /// Snapshots the current filters under a name.
    func createSmartFolder(named name: String) {
        let folder = SmartFolder(name: name, query: query, kindRawValue: kind?.rawValue,
            colorHex: colorFilterHex, grayscale: colorFilterGrayscale,
            tags: selectedTags.sorted(), matchAllTags: tagMatchAll, minRating: minRating)
        Task {
            do {
                try await repository.saveSmartFolder(folder)
                smartFolders.append(folder)
                smartFolders.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                showToast("Saved smart folder \(folder.name)")
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func applySmartFolder(_ folder: SmartFolder) {
        navigate(.all)
        query = folder.query
        kind = folder.kindRawValue.flatMap(AssetKind.init(rawValue:))
        colorFilterGrayscale = folder.grayscale
        colorFilterHex = folder.colorHex
        selectedTags = Set(folder.tags)
        tagMatchAll = folder.matchAllTags
        minRating = folder.minRating
        if sort == .color { sort = .newest }
    }

    func deleteSmartFolder(_ folder: SmartFolder) {
        smartFolders.removeAll { $0.id == folder.id }
        Task { try? await repository.deleteSmartFolder(id: folder.id) }
    }

    // MARK: Rating

    /// Rates every selected asset; 0 clears the rating.
    func rateSelected(_ rating: Int) {
        setRating(rating, for: Array(selectedIDs))
    }

    // MARK: Batch rename

    /// Tokens available to rename patterns.
    static let renameTokens: [(String, String)] = [
        ("{n}", "running number, 1…"), ("{nn}", "running number, 01…"),
        ("{name}", "current name"), ("{category}", "category"),
        ("{type}", "file type"), ("{date}", "date added"),
    ]

    func renderedRename(_ pattern: String, for asset: Asset, index: Int) -> String {
        pattern
            .replacingOccurrences(of: "{nn}", with: String(format: "%02d", index + 1))
            .replacingOccurrences(of: "{n}", with: String(index + 1))
            .replacingOccurrences(of: "{name}", with: asset.name)
            .replacingOccurrences(of: "{category}", with: asset.category ?? "Uncategorized")
            .replacingOccurrences(of: "{type}", with: asset.kind.label)
            .replacingOccurrences(of: "{date}", with: asset.added.formatted(.dateTime.year().month().day()))
    }

    /// Renames the given assets (sorted as displayed) using the pattern.
    func renameAssets(_ ids: [UUID], pattern: String) {
        let ordered = visibleAssets.filter { ids.contains($0.id) }
        guard !ordered.isEmpty else { return }
        var renamed = 0
        for (index, asset) in ordered.enumerated() {
            let newName = renderedRename(pattern, for: asset, index: index)
            guard !newName.isEmpty, newName != asset.name else { continue }
            mutate(asset.id) { $0.name = newName }
            renamed += 1
        }
        if renamed > 0 { showToast("Renamed \(renamed) \(renamed == 1 ? "asset" : "assets")") }
    }

    func load() async {
        do {
            assets = try await repository.assets()
            customOrder = try await repository.customOrder()
            folders = try await repository.folders()
            smartFolders = try await repository.smartFolders()
            moodboards = try await repository.moodboards()
            automationSettings = try await repository.automationSettings()
            appearance = automationSettings
        } catch { errorMessage = error.localizedDescription }
        isLoading = false
        if !UserDefaults.standard.bool(forKey: "Atelier.tourCompleted") { presentTour = true }
        await startWatchingFolders()
        backfillColors()
        backfillMediaThumbnails()
    }

    private func backfillMediaThumbnails() {
        let pending = assets.filter {
            !$0.isTrashed && ($0.kind == .video || ["WEBP", "GIF", "PDF", "SVG", "AI"].contains($0.fileExtension))
        }
        guard !pending.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            var repaired = 0
            for asset in pending {
                if await repository.repairThumbnail(for: asset) {
                    repaired += 1
                    thumbnailRevision += 1
                }
            }
            if repaired > 0 { status = "Prepared previews for \(repaired) media files." }
        }
    }

    /// Extracts swatch colors for images imported before color extraction
    /// existed, using their stored thumbnails. Runs quietly off the main
    /// actor and only fills assets that have no colors yet.
    private func backfillColors() {
        // PDFs participate too: their first-page thumbnail carries the palette.
        let pending = assets.filter {
            ($0.isVisualImage || $0.fileExtension == "PDF") && ($0.colorHexes ?? []).isEmpty
        }
        guard !pending.isEmpty else { return }
        Task { [weak self] in
            var changed = 0
            for asset in pending {
                guard let self else { return }
                let url = self.repository.thumbnailURL(for: asset)
                let hexes = await Task.detached(priority: .utility) { DominantColors.extract(fromFile: url) }.value
                guard var current = self.assets.first(where: { $0.id == asset.id }),
                      (current.colorHexes ?? []).isEmpty, !hexes.isEmpty else { continue }
                current.colorHexes = hexes
                self.update(current)
                changed += 1
            }
            if changed > 0, let self {
                self.status = "Extracted swatch colors from \(changed) \(changed == 1 ? "asset" : "assets")."
            }
        }
    }

    func chooseImport() {
        guard !isImporting else { return }
        let panel = NSOpenPanel()
        panel.title = "Add to Atelier"
        panel.message = "Files are copied into your library. Your originals stay where they are."
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.begin { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in await self.importURLs(urls) }
        }
    }

    // MARK: Browser drops

    /// Where browser-sourced content lands: a durable, user-visible folder,
    /// so imported entries can reference real files instead of copies that
    /// die with a temp directory.
    var downloadsFolder: URL {
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Atelier Downloads")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// A non-clobbering path in the downloads folder for the given name.
    private func uniqueDownloadURL(base: String, ext: String) -> URL {
        let fm = FileManager.default
        var candidate = downloadsFolder.appendingPathComponent(base).appendingPathExtension(ext)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = downloadsFolder.appendingPathComponent("\(base) \(counter)").appendingPathExtension(ext)
            counter += 1
        }
        return candidate
    }

    /// Collect all representations in one batch so multiple dropped images do
    /// not race the importer's isImporting guard and silently lose items.
    func importDroppedItems(_ items: [ImportedDrop], dragSources: [BrowserImageSource] = []) {
        Task {
            var files: [URL] = []
            var sources: [URL: BrowserImageSource] = [:]
            var failures: [String] = []
            for (index, item) in items.enumerated() {
                var source = dragSources.count == items.count ? dragSources[index] : BrowserImageSource()
                do {
                    switch item {
                    case .file(let url):
                        files.append(url); sources[url] = source
                    case .image(let data):
                        let saved = try saveDroppedImage(data, name: nil)
                        files.append(saved); sources[saved] = source
                    case .remote(let url):
                        status = "Downloading image…"
                        let (data, response) = try await URLSession.shared.data(from: url)
                        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                            throw WebImageError.downloadFailed(http.statusCode)
                        }
                        let saved = try saveDroppedImage(data, name: response.suggestedFilename ?? url.lastPathComponent)
                        files.append(saved)
                        source.imageURL = url.absoluteString
                        sources[saved] = source
                    }
                } catch { failures.append(error.localizedDescription) }
            }
            if !files.isEmpty { await importURLs(files, sources: sources) }
            if !failures.isEmpty { errorMessage = failures.joined(separator: "\n") }
            if files.isEmpty { status = "No images imported" }
        }
    }

    private enum WebImageError: LocalizedError {
        case notAnImage, downloadFailed(Int)
        var errorDescription: String? {
            switch self {
            case .notAnImage: "The dropped content isn't a readable image. Drag an image or a link directly to an image."
            case .downloadFailed(let code): "The image server returned HTTP \(code)."
            }
        }
    }

    private func saveDroppedImage(_ data: Data, name: String?) throws -> URL {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              let ext = type.preferredFilenameExtension else { throw WebImageError.notAnImage }
        // Keep the original encoding, including animation in GIF/WebP. TIFF
        // from browser pasteboards must never be written with a .png suffix.
        let base = Self.dropSafeName(name) ?? "Image \(UUID().uuidString.prefix(8))"
        let destination = uniqueDownloadURL(base: base, ext: ext)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    private static func dropSafeName(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw != "/" else { return nil }
        let cleaned = raw.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let base = (cleaned as NSString).deletingPathExtension
        return base.isEmpty ? nil : base
    }

    func importURLs(_ urls: [URL], into folder: UUID? = nil, forceCopy: Bool = false, sources: [URL: BrowserImageSource] = [:]) async {
        guard !isImporting else { return }
        isImporting = true
        errorMessage = nil
        retryImport = nil
        reportActivity(.importFiles, state: .working, message: "Importing assets…")
        importProgress = 0
        defer { isImporting = false }
        let folderID: UUID? = if let folder { folder } else if case .folder(let id) = scope { id } else { nil }
        var files: [URL] = []
        var failures: [String] = []
        var failedURLs: [URL] = []
        for url in urls where url.isFileURL {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                do { files.append(contentsOf: try await repository.files(in: url)) }
                catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)"); failedURLs.append(url) }
            } else { files.append(url) }
        }
        var added = 0
        var duplicates = 0
        var restored = 0
        var repaired = 0
        var firstID: UUID?
        for (index, url) in files.enumerated() {
            status = "Importing \(index + 1) of \(files.count) · \(url.lastPathComponent)"
            do {
                switch try await repository.importFile(url, folderID: folderID,
                    reference: forceCopy ? false : automationSettings.referencesOnImport) {
                case .imported(var asset):
                    if let source = sources[url] {
                        asset.sourceImageURL = source.imageURL
                        asset.sourcePageURL = source.pageURL
                        try await repository.update(asset)
                    }
                    withAnimation(.spring(duration: 0.35, bounce: 0.12)) {
                        assets.insert(asset, at: 0)
                    }
                    if automationSettings.automaticOnImport && !automationSuspended { organize(ids: [asset.id]) }
                    added += 1
                    if firstID == nil { firstID = asset.id }
                case .repaired(let existing):
                    thumbnailRevision += 1
                    if existing.isTrashed {
                        mutate(existing.id) { $0.isTrashed = false }
                        restored += 1
                    } else { repaired += 1 }
                    if firstID == nil { firstID = existing.id }
                case .duplicate(let existing):
                    if let source = sources[url], (existing.sourceImageURL == nil && source.imageURL != nil) || (existing.sourcePageURL == nil && source.pageURL != nil) {
                        mutate(existing.id) {
                            if $0.sourceImageURL == nil { $0.sourceImageURL = source.imageURL }
                            if $0.sourcePageURL == nil { $0.sourcePageURL = source.pageURL }
                        }
                    }
                    if existing.isTrashed {
                        mutate(existing.id) { $0.isTrashed = false }
                        restored += 1
                        if firstID == nil { firstID = existing.id }
                    } else { duplicates += 1 }
                }
            } catch { failures.append("\(url.lastPathComponent): \(error.localizedDescription)"); failedURLs.append(url) }
            importProgress = Double(index + 1) / Double(max(files.count, 1))
        }
        if let firstID { selectedIDs = [firstID] }
        var results: [String] = []
        if added > 0 { results.append("Imported \(added) \(added == 1 ? "asset" : "assets")") }
        if restored > 0 { results.append("Restored \(restored) from Trash") }
        if repaired > 0 { results.append("Repaired \(repaired) missing previews or originals") }
        if duplicates > 0 { results.append("Skipped \(duplicates) duplicates") }
        status = results.joined(separator: " · ")
        if files.isEmpty { status = "No files found to import." }
        if !failures.isEmpty {
            errorMessage = "\(failures.count) files could not be imported.\n\n" + failures.prefix(5).joined(separator: "\n")
            let retryURLs = failedURLs
            let retry: () -> Void = { [weak self] in
                guard let self else { return }
                Task { await self.importURLs(retryURLs, into: folder, forceCopy: forceCopy, sources: sources) }
            }
            retryImport = retry
            reportActivity(.importFiles, state: .failure, message: "\(failures.count) files could not be imported", retry: retry)
        } else {
            reportActivity(.importFiles, state: .success, message: status.isEmpty ? "Import complete" : status)
        }
    }

    /// A dragged selection expands to the full members of any stack it
    /// touches, so stacks never split during a reorder.
    private func expandedDragIDs(_ ids: [UUID]) -> Set<UUID> {
        let selected = Set(ids)
        let stacks = Set(assets.filter { selected.contains($0.id) }.compactMap(\.stackID))
        return Set(assets.filter { selected.contains($0.id) || $0.stackID.map { stacks.contains($0) } == true }.map(\.id))
    }

    func reorderAssets(_ ids: [UUID], before target: UUID, persist: Bool = true) {
        guard sort == .custom else { return }
        let expanded = expandedDragIDs(ids)
        let all = AssetOrder.normalized(customOrder, available: assets.sorted { $0.added > $1.added }.map(\.id))
        let reordered = AssetOrder.moving(expanded, before: target, in: all)
        // Preview passes apply novel moves only (re-entering the same slot
        // must not re-publish the grid); the committing drop always saves.
        guard reordered != all else { return }
        customOrder = reordered
        guard persist else { return }
        scheduleOrderSave(reordered)
        recordOrderUndo(all)
    }

    /// The grid gesture's commit: exactly the dragged card, no stack
    /// expansion — the drag's visual promise was one card moving, so the
    /// commit must not move anything the user did not see move.
    func reorderSingleAsset(_ id: UUID, before target: UUID) {
        applyOrderMove([id], before: target)
    }

    func reorderSingleAssetToEnd(_ id: UUID) {
        applyOrderMove([id], before: nil)
    }

    /// The grid drag's drop-at-end case: no successor exists to insert
    /// before, so the block moves to the very end of the custom order.
    func reorderAssetsToEnd(_ ids: [UUID]) {
        applyOrderMove(expandedDragIDs(ids), before: nil)
    }

    private func applyOrderMove(_ expanded: Set<UUID>, before target: UUID?) {
        guard sort == .custom else { return }
        let all = AssetOrder.normalized(customOrder, available: assets.sorted { $0.added > $1.added }.map(\.id))
        let reordered: [UUID]
        if let target, !expanded.contains(target), let index = all.firstIndex(of: target) {
            var remaining = all.filter { !expanded.contains($0) }
            let moved = all.filter { expanded.contains($0) }
            remaining.insert(contentsOf: moved, at: remaining.firstIndex(of: target) ?? index)
            reordered = remaining
        } else {
            reordered = all.filter { !expanded.contains($0) } + all.filter { expanded.contains($0) }
        }
        guard reordered != all else { return }
        customOrder = reordered
        scheduleOrderSave(reordered)
        recordOrderUndo(all)
    }

    func scheduleOrderSave(_ reordered: [UUID]) {
        let previous = orderSaveTask
        orderSaveTask = Task {
            await previous?.value
            do { try await repository.saveCustomOrder(reordered) }
            catch { errorMessage = error.localizedDescription }
        }
    }

    func select(_ asset: Asset) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selectedIDs.contains(asset.id) { selectedIDs.remove(asset.id) } else { selectedIDs.insert(asset.id) }
        } else if flags.contains(.shift), let current = selectedAsset,
            let start = visibleAssets.firstIndex(where: { $0.id == current.id }),
            let end = visibleAssets.firstIndex(where: { $0.id == asset.id }) {
            selectedIDs.formUnion(visibleAssets[min(start, end)...max(start, end)].map(\.id))
        } else { selectedIDs = [asset.id] }
    }

    func selectAllVisibleAssets() {
        selectedIDs = Set(visibleAssets.map(\.id))
    }

    func selectAllVisibleImages() {
        selectedIDs = Set(visibleAssets.filter { $0.isVisualImage }.map(\.id))
    }

    func deselectAll() { selectedIDs = [] }

    func update(_ asset: Asset) {
        guard let index = assets.firstIndex(where: { $0.id == asset.id }) else { return }
        assets[index] = asset
        let previous = saveTask
        saveTask = Task {
            await previous?.value
            do { try await repository.update(asset) }
            catch {
                errorMessage = error.localizedDescription
                await load()
            }
        }
    }

    func mutate(_ id: UUID, _ change: (inout Asset) -> Void) {
        guard var asset = assets.first(where: { $0.id == id }) else { return }
        let wasTrashed = asset.isTrashed
        change(&asset)
        update(asset)
        if wasTrashed && !asset.isTrashed && (asset.kind == .video || ["WEBP", "GIF", "SVG", "AI"].contains(asset.fileExtension)) {
            let restored = asset
            Task {
                if await repository.repairThumbnail(for: restored) { thumbnailRevision += 1 }
            }
        }
    }

    /// Files dragged assets into a folder (skipping existing members).
    func fileAssets(_ ids: [UUID], into folderID: UUID) {
        let name = folders.first(where: { $0.id == folderID })?.name ?? "folder"
        changeAssets(ids, field: \.folderIDs, title: "Added to \(name)") { $0.union([folderID]) }
    }

    func tagAssets(_ ids: [UUID], with tag: String) {
        changeAssets(ids, field: \.tags, title: "Tagged “\(tag)”") { TagEditing.unique($0 + [tag]) }
    }

    /// Maps dropped file URLs back to the assets they belong to — internal
    /// card drags carry their file URL, and drops resolve through it.
    func assetIDs(forURLs urls: [URL]) -> [UUID] {
        let byURL = Dictionary(uniqueKeysWithValues: assets.compactMap { asset -> (String, UUID)? in
            let url = repository.fileURL(for: asset)
            return url.isFileURL ? (url.standardizedFileURL.path, asset.id) : nil
        })
        return urls.compactMap { byURL[$0.standardizedFileURL.path] }
    }

    /// Files dragged assets under a sidebar category (dropping a card on a
    /// category row adopts that category).
    func assignCategory(_ category: String, to ids: [UUID]) {
        changeAssets(ids, field: \.category, title: "Moved to \(category)") { _ in category }
    }

    func trashSelected() {
        let ids = Array(selectedIDs)
        trashAssets(ids)
        selectedIDs = []
    }

    func trashAssets(_ ids: [UUID]) {
        changeAssets(ids, field: \.isTrashed, title: "Moved \(ids.count) assets to Trash") { _ in true }
        selectedIDs.subtract(ids)
    }

    func restoreSelected() {
        let ids = Array(selectedIDs)
        for id in ids { mutate(id) { $0.isTrashed = false } }
        selectedIDs = []
        showToast("Restored \(ids.count) \(ids.count == 1 ? "asset" : "assets")")
    }

    /// Permanently deletes assets — database rows, managed originals, and
    /// thumbnails. Unrecoverable; the UI confirms with the user first and
    /// should only pass trashed assets.
    func deletePermanently(ids: [UUID]) {
        let doomed = Set(ids)
        guard !doomed.isEmpty else { return }
        let count = doomed.count
        Task {
            do {
                try await repository.purgeAssets(ids: Array(doomed))
                assets.removeAll { doomed.contains($0.id) }
                selectedIDs.subtract(doomed)
                analysisQueue.removeAll { doomed.contains($0) }
                status = "Permanently deleted \(count) \(count == 1 ? "asset" : "assets")."
                showToast("Permanently deleted \(count) \(count == 1 ? "asset" : "assets")")
            } catch {
                errorMessage = "Could not delete permanently: \(error.localizedDescription)"
            }
        }
    }

    func emptyTrash() {
        deletePermanently(ids: assets.filter(\.isTrashed).map(\.id))
    }

    /// Shows a toast, replacing any current one; auto-dismisses after five
    /// seconds unless replaced or acted on first.
    func showToast(_ text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        toastDismissTask?.cancel()
        toast = ToastMessage(text: text, actionTitle: actionTitle, action: action)
        let id = toast!.id
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(actionTitle == nil ? 5 : 8))
            guard !Task.isCancelled, let self, self.toast?.id == id else { return }
            self.toast = nil
        }
    }

    /// Applies and persists a color scheme by name, for the command palette.
    func applyTheme(_ name: String) {
        var settings = automationSettings
        settings.colorSchemeName = name
        Task { await saveSettings(settings) }
    }

    func renameFolder(_ folder: AssetFolder, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = folder
        updated.name = trimmed
        do {
            try await repository.updateFolder(updated)
            if let index = folders.firstIndex(where: { $0.id == folder.id }) { folders[index] = updated }
            folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch { errorMessage = error.localizedDescription }
    }

    func deleteFolder(_ folder: AssetFolder) async {
        let members = assets.filter { $0.folderIDs.contains(folder.id) }
        do {
            for asset in members { mutate(asset.id) { $0.folderIDs.remove(folder.id) } }
            try await repository.deleteFolder(id: folder.id)
            folders.removeAll { $0.id == folder.id }
            if case .folder(let id) = scope, id == folder.id { navigate(.all) }
            showToast(members.isEmpty ? "Deleted folder “\(folder.name)”"
                : "Deleted folder “\(folder.name)” · \(members.count) \(members.count == 1 ? "asset" : "assets") left it")
        } catch { errorMessage = error.localizedDescription }
    }

    func createFolder(_ name: String) async {
        do {
            let folder = try await repository.createFolder(name: name)
            folders.append(folder)
            folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            navigate(.folder(folder.id))
        } catch { errorMessage = error.localizedDescription }
    }

    func preview(_ asset: Asset? = nil) {
        guard let asset = asset ?? selectedAsset else { return }
        if asset.kind == .video {
            let playable = ["MP4", "MOV", "M4V", "WEBM"]
            if playable.contains(asset.fileExtension) { previewVideoAsset = asset }
            else if !NSWorkspace.shared.open(repository.fileURL(for: asset)) {
                errorMessage = "No installed player could open this video format. The original file is still available through Export Original."
            }
        } else if asset.isVisualImage && ["GIF", "WEBP"].contains(asset.fileExtension) {
            previewAnimatedAsset = asset
        } else if asset.isVisualImage {
            previewImageAsset = asset
        } else { previewURL = repository.fileURL(for: asset) }
    }

    /// Steps through the visible images (or videos, when previewing a video)
    /// in their current sort order.
    func previewNeighbor(_ delta: Int) {
        guard let current = previewImageAsset ?? previewAnimatedAsset ?? previewVideoAsset else { return }
        let list = visibleAssets.filter { asset in
            if current.isVisualImage { return asset.isVisualImage }
            return asset.kind == .video && ["MP4", "MOV", "M4V", "WEBM"].contains(asset.fileExtension)
        }
        guard let index = list.firstIndex(where: { $0.id == current.id }) else { return }
        let next = list[min(max(index + delta, list.startIndex), list.index(before: list.endIndex))]
        guard next.id != current.id else { return }
        previewImageAsset = nil; previewVideoAsset = nil; previewAnimatedAsset = nil
        selectedIDs = [next.id]
        preview(next)
    }

    func export(_ asset: Asset) {
        guard exportState != .working else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = asset.originalName
        panel.title = "Export original"
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self.exportAssetID = asset.id
                self.errorMessage = nil
                self.reportActivity(.export, state: .working, message: "Exporting \(asset.name)…")
                do {
                    // NSSavePanel authorizes replacement, but the repository deliberately preserves existing files.
                    // Ask for another filename if one is already present.
                    try await self.repository.export(asset, to: url)
                    self.status = "Exported \(asset.originalName)"
                    self.reportActivity(.export, state: .success, message: self.status)
                } catch {
                    self.errorMessage = error.localizedDescription
                    self.reportActivity(.export, state: .failure, message: "Export failed: \(error.localizedDescription)") { [weak self] in self?.export(asset) }
                }
            }
        }
    }

    func saveSettings(_ settings: AutomationSettings) async {
        do { try await commitSettings(settings) }
        catch { errorMessage = error.localizedDescription }
    }

    func commitSettings(_ settings: AutomationSettings) async throws {
        var settings = settings
        settings.categories = settings.validCategories
        try await repository.saveAutomationSettings(settings)
        automationSettings = settings
        appearance = settings
        automationSuspended = false
    }

    func suggestName(for asset: Asset) async throws -> String {
        let result = try await analyzer.analyze(asset: asset, fileURL: repository.fileURL(for: asset), settings: automationSettings, thumbnailURL: repository.thumbnailURL(for: asset))
        try Task.checkCancellation()
        guard let name = AssetNameSuggestion.from(result) else { throw ProviderError.invalidResponse }
        return name
    }

    /// Live-applies the appearance fields while Organization Settings is open,
    /// so the theme preview updates without waiting for Save. Only the theme
    /// reads `appearance`; engine and provider changes stay draft-only.
    func previewAppearance(_ settings: AutomationSettings) {
        appearance = settings
    }

    /// After settings are saved, carries assets over to renamed categories
    /// and clears deleted ones to Uncategorized.
    func migrateCategories(renames: [String: String], deletions: [String]) {
        guard !renames.isEmpty || !deletions.isEmpty else { return }
        let deleted = Set(deletions)
        var changed = 0
        for id in assets.map(\.id) {
            guard var asset = assets.first(where: { $0.id == id }), let category = asset.category else { continue }
            if let renamed = renames[category] {
                asset.category = renamed; changed += 1; update(asset)
            } else if deleted.contains(category) {
                asset.category = nil; changed += 1; update(asset)
            }
        }
        if changed > 0 { status = "Updated categories on \(changed) \(changed == 1 ? "asset" : "assets")." }
    }

    func organize(ids: [UUID]) {
        let eligible = Set(activeAssets.map(\.id))
        var queued = Set(analysisQueue)
        if let processingID { queued.insert(processingID) }
        let additions = ids.filter { eligible.contains($0) && queued.insert($0).inserted }
        guard !additions.isEmpty else { return }
        automationSuspended = false
        if analysisTask == nil { analysisTotal = 0; analysisCompleted = 0 }
        analysisQueue.append(contentsOf: additions)
        queuedAnalysisIDs.formUnion(additions)
        for id in additions {
            recentAnalysisResults[id] = nil
            analysisResultTokens[id] = nil
        }
        analysisTotal += additions.count
        guard analysisTask == nil else { return }
        isOrganizing = true
        reportActivity(.organize, state: .working, message: "Organizing assets…")
        analysisTask = Task { await processAnalysisQueue() }
    }

    func cancelOrganization() {
        analysisQueue = []
        queuedAnalysisIDs = []
        analysisTask?.cancel()
        organizingStatus = "Stopping after the current recognition step…"
    }

    private func processAnalysisQueue() async {
        var failures = 0
        var retryIDs = Set<UUID>()
        defer {
            analysisTask = nil
            processingID = nil
            isOrganizing = false
            analysisQueue = []
            queuedAnalysisIDs = []
        }
        while !analysisQueue.isEmpty && !Task.isCancelled {
            let id = analysisQueue.removeFirst()
            queuedAnalysisIDs.remove(id)
            guard let asset = assets.first(where: { $0.id == id }), !asset.isTrashed else { continue }
            processingID = id
            organizingStatus = "Organizing \(analysisCompleted + 1) of \(analysisTotal) · \(asset.name)"
            organizingProgress = Double(analysisCompleted) / Double(max(analysisTotal, 1))
            do {
                let result = try await analyzer.analyze(asset: asset, fileURL: repository.fileURL(for: asset), settings: automationSettings, thumbnailURL: repository.thumbnailURL(for: asset))
                try Task.checkCancellation()
                if let latest = assets.first(where: { $0.id == id }), !latest.isTrashed {
                    mutate(id) { $0.apply(result) }
                    showAnalysisResult(true, for: id)
                }
            } catch {
                if Task.isCancelled { break }
                failures += 1
                retryIDs.insert(id)
                mutate(id) { $0.analysisError = error.localizedDescription }
                showAnalysisResult(false, for: id)
                // A missing/incompatible model affects the whole batch. Stop instead of repeating thousands of failed requests.
                if case AnalysisError.localModelUnavailable = error {
                    automationSuspended = true
                    errorMessage = error.localizedDescription
                    retryIDs.formUnion(analysisQueue)
                    analysisQueue = []
                    queuedAnalysisIDs = []
                }
                if let providerError = error as? ProviderError, providerError.stopsBatch {
                    automationSuspended = true
                    errorMessage = providerError.localizedDescription
                    analysisQueue = []
                    queuedAnalysisIDs = []
                }
            }
            analysisCompleted += 1
            organizingProgress = Double(analysisCompleted) / Double(max(analysisTotal, 1))
        }
        organizingStatus = Task.isCancelled ? "Organization stopped. Completed results are saved."
            : "Organized \(analysisCompleted - failures) \(analysisCompleted - failures == 1 ? "asset" : "assets")" + (failures > 0 ? " · \(failures) need attention" : "")
        status = organizingStatus
        if Task.isCancelled {
            reportActivity(.organize, state: .idle, message: organizingStatus)
        } else if !retryIDs.isEmpty {
            let ids = Array(retryIDs)
            reportActivity(.organize, state: .failure, message: organizingStatus) { [weak self] in self?.organize(ids: ids) }
        } else {
            reportActivity(.organize, state: .success, message: organizingStatus)
        }
    }

    func finishSaving() async {
        await saveTask?.value
        await boardSaveTask?.value
        await orderSaveTask?.value
    }

    func prepareToQuit() async {
        folderWatchTask?.cancel()
        watchedScanTask?.cancel()
        await watchedScanTask?.value
        cancelOrganization()
        await analysisTask?.value
        await finishSaving()
    }
}
