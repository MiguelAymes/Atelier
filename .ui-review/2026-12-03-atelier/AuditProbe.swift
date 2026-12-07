import Foundation
import Testing
@testable import Atelier
@testable import AtelierCore

extension AtelierInteractionTests {
    @Test @MainActor func auditSmartFolderCountAndSidebarCost() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AtelierAudit-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let model = LibraryModel(repository: try LibraryRepository(root: root))
        func asset(_ i: Int) -> Asset {
            Asset(id: UUID(), name: "Asset \(i)", originalName: "\(i).jpg", storedName: "\(i).jpg", kind: .image,
                  byteCount: 1000, width: 100, height: 100, added: Date(), tags: ["Render", "Tag \(i % 200)"],
                  notes: "", rating: 0, isFavorite: false, isTrashed: false, folderIDs: [], digest: "\(i)")
        }
        model.assets = [asset(0)]
        let smart = SmartFolder(name: "Render", tags: ["render"])
        let badge = model.count(forSmart: smart)
        model.applySmartFolder(smart)
        let visible = model.visibleAssets.count
        print("AUDIT smart folder badge=\(badge), actual=\(visible)")
        #expect(badge == 0 && visible == 1) // confirms the current defect
        model.assets = (0..<10_000).map(asset)
        model.selectedTags = []
        let tags = model.tags
        for sample in 1...3 {
            let start = Date()
            let total = tags.reduce(0) { $0 + model.count(for: .tag($1)) }
            print("AUDIT sidebar 10k assets, \(tags.count) tags, sample \(sample): \(Date().timeIntervalSince(start) * 1000) ms, memberships=\(total)")
        }
    }
}
