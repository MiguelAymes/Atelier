import AppKit
import SwiftUI
import Testing
@testable import Atelier
@testable import AtelierCore

private func performanceAsset(_ index: Int, kind: AssetKind = .image, added: Date? = nil) -> Asset {
    Asset(id: UUID(), name: "Asset \(index)", originalName: "\(index).jpg", storedName: "\(index).jpg", kind: kind,
          byteCount: Int64(index + 1), width: 100, height: 100, added: added ?? Date().addingTimeInterval(Double(-index)),
          tags: ["Render", "Tag \(index)"], notes: "", rating: 0, isFavorite: false, isTrashed: false,
          folderIDs: [], digest: "\(index)")
}

@MainActor private final class FrameRenderCounter {
    var renders = 0
}

private struct FrameStoreProbeView: View {
    let store: CardFrameStore
    let counter: FrameRenderCounter
    var body: some View {
        let _ = counter.renders += 1
        Text("\(store.frames.count) frames")
    }
}

extension AtelierInteractionTests {
    @Test @MainActor func cachedLibraryResultsFollowEditsFiltersOrderingAndStacks() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(repository: try LibraryRepository(root: root))
        var a = performanceAsset(0), b = performanceAsset(1, kind: .video)
        a.tags = ["Render", "RENDER"]; a.rating = 4; a.isFavorite = true
        a.category = "Art"; a.colorHexes = ["#FF0000"]
        b.tags = ["Other"]; b.colorHexes = ["#0000FF"]
        model.assets = [a, b]
        #expect(model.tags == ["Other", "Render"])
        #expect(model.browserAssets.map(\.id) == [a.id, b.id])
        #expect(model.kindCounts == [.image: 1, .video: 1])

        model.selectedIDs = [b.id]
        #expect(model.browserAssets.map(\.id) == [a.id, b.id])
        model.query = "Other"
        #expect(model.browserAssets.map(\.id) == [b.id])
        model.query = ""
        model.kind = .image
        #expect(model.browserAssets.map(\.id) == [a.id])
        #expect(model.kindCounts == [.image: 1, .video: 1])
        model.kind = nil
        model.scope = .favorites
        #expect(model.browserAssets.map(\.id) == [a.id])
        model.scope = .category("Art")
        #expect(model.browserAssets.map(\.id) == [a.id])
        let folder = UUID()
        model.assets[1].folderIDs = [folder]
        model.scope = .folder(folder)
        #expect(model.browserAssets.map(\.id) == [b.id])
        model.scope = .all
        model.selectedTags = ["render", "Other"]
        #expect(model.browserAssets.isEmpty)
        model.tagMatchAll = false
        #expect(model.browserAssets.count == 2)
        model.selectedTags = []
        model.minRating = 3
        #expect(model.browserAssets.map(\.id) == [a.id])
        model.minRating = 0
        model.assets[1].reviewDecision = "keep"
        model.reviewFilter = "keep"
        #expect(model.browserAssets.map(\.id) == [b.id])
        model.reviewFilter = nil
        model.colorFilterHex = "#FF0000"
        #expect(model.browserAssets.map(\.id) == [a.id])
        model.clearColorFilter()
        model.sort = .oldest
        #expect(model.browserAssets.map(\.id) == [b.id, a.id])
        model.sort = .custom
        model.customOrder = [a.id, b.id]
        #expect(model.browserAssets.map(\.id) == [a.id, b.id])
        model.customOrder.reverse()
        #expect(model.browserAssets.map(\.id) == [b.id, a.id])

        let stack = UUID()
        model.assets[0].stackID = stack; model.assets[0].isStackCover = true
        model.assets[1].stackID = stack
        #expect(model.browserAssets.map(\.id) == [a.id])
        model.expandedStacks.insert(stack)
        #expect(model.browserAssets.map(\.id) == [b.id, a.id])
        model.expandedStacks = []
        model.assets[0].isStackCover = false; model.assets[1].isStackCover = true
        #expect(model.browserAssets.map(\.id) == [b.id])

        model.assets[0].isTrashed = true
        #expect(model.tags == ["Other"])
        model.scope = .trash
        #expect(model.visibleAssets.map(\.id) == [a.id])
        model.assets[0].isTrashed = false
        model.assets[0].tags = ["New"]
        #expect(model.tags == ["New", "Other"])
        model.assets.append(performanceAsset(2))
        #expect(model.tags.contains("Tag 2"))
        model.assets.removeAll()
        #expect(model.tags.isEmpty && model.browserAssets.isEmpty && model.kindCounts.isEmpty)
    }

    @Test @MainActor func recentAssetCacheExpiresWithoutAnEdit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(repository: try LibraryRepository(root: root))
        let asset = performanceAsset(0, added: Date().addingTimeInterval(-7 * 86400 + 0.15))
        model.assets = [asset]; model.scope = .recent
        #expect(model.browserAssets.count == 1)
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.browserAssets.isEmpty && model.kindCounts.isEmpty)
    }

    @Test @MainActor func largeLibraryReusesDerivedResultsAcrossSelectionChanges() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(repository: try LibraryRepository(root: root))
        model.assets = (0..<3000).map { performanceAsset($0) }
        let start = Date()
        let expected = model.tags.count + model.browserAssets.count + model.kindCounts.values.reduce(0, +)
        let cold = Date().timeIntervalSince(start)
        let warmStart = Date()
        var total = 0
        for asset in model.assets.prefix(100) {
            model.selectedIDs = [asset.id]
            total += model.tags.count + model.browserAssets.count + model.kindCounts.values.reduce(0, +)
        }
        let warm = Date().timeIntervalSince(warmStart)
        #expect(total == expected * 100)
        // A broad relative guard detects recomputing the library 100 times,
        // without requiring a particular machine's frame budget.
        #expect(warm < cold * 10)
        print("PERF 3000 assets: cold derived results \(cold * 1000) ms; 100 selection refreshes \(warm * 1000) ms")
    }

    @Test @MainActor func scrollGeometryDoesNotInvalidateItsReader() async throws {
        _ = NSApplication.shared
        let store = CardFrameStore(), counter = FrameRenderCounter()
        let host = NSHostingView(rootView: FrameStoreProbeView(store: store, counter: counter))
        host.frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let renders = counter.renders
        let id = UUID()
        for offset in 0..<1000 {
            store.binding.wrappedValue = [id: CGRect(x: 0, y: -offset, width: 100, height: 100)]
        }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        #expect(counter.renders == renders)
        #expect(store.frames[id]?.minY == -999)
    }

    @Test @MainActor func largeTagSidebarRealizesOnlyNearbyRowsAndRemovesCollapsedTargets() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "AtelierLazySidebar-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = LibraryModel(repository: try LibraryRepository(root: root))
        model.assets = (0..<3000).map { performanceAsset($0) }
        model.isLoading = false
        let drag = CardDragModel()
        let host = NSHostingView(rootView: LibraryView(model: model, cardDrag: drag, sidebarDefaults: defaults))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1200, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderBack(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let realized = drag.sidebarTargets.keys.filter { $0.hasPrefix("tag:") }.count
        #expect(realized > 0 && realized < 100)
        defaults.set(false, forKey: "Atelier.sidebar.tagsExpanded")
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        #expect(!drag.sidebarTargets.keys.contains { $0.hasPrefix("tag:") })
        defaults.set(true, forKey: "Atelier.sidebar.tagsExpanded")
        try await Task.sleep(for: .milliseconds(350))
        host.layoutSubtreeIfNeeded()
        let reopened = drag.sidebarTargets.keys.filter { $0.hasPrefix("tag:") }.count
        #expect(reopened > 0 && reopened < 100)
        print("PERF 3001 sidebar tags: \(realized) realized initially; \(reopened) after reopening")
    }
}
