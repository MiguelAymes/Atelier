import SwiftUI
import AtelierCore

enum StudioTab: String, CaseIterable, Identifiable {
    case compare = "Compare", cull = "Cull", boards = "Moodboards", duplicates = "Duplicates"
    var id: String { rawValue }
}

extension LibraryModel {
    var browserAssets: [Asset] {
        let visible = visibleAssets
        let grouped = Dictionary(grouping: visible.compactMap { asset in asset.stackID.map { ($0, asset) } }, by: { $0.0 })
        let covers = grouped.mapValues { members in members.first(where: { $0.1.isStackCover == true })?.1.id ?? members[0].1.id }
        return visible.filter { asset in
            guard let stack = asset.stackID else { return true }
            return expandedStacks.contains(stack) || covers[stack] == asset.id
        }
    }

    func stackCount(for asset: Asset) -> Int {
        guard let id = asset.stackID else { return 0 }
        return assets.filter { !$0.isTrashed && $0.stackID == id }.count
    }

    func stackSelection() {
        let selected = visibleAssets.filter { selectedIDs.contains($0.id) }
        guard selected.count > 1 else { return }
        let id = UUID()
        for (index, asset) in selected.enumerated() {
            mutate(asset.id) { $0.stackID = id; $0.isStackCover = index == 0 }
        }
        selectedIDs = [selected[0].id]
    }

    func dissolveStack(_ asset: Asset) {
        guard let id = asset.stackID else { return }
        for member in assets.filter({ $0.stackID == id }) {
            mutate(member.id) { $0.stackID = nil; $0.isStackCover = nil }
        }
        expandedStacks.remove(id)
    }

    func setStackCover(_ asset: Asset) {
        guard let id = asset.stackID else { return }
        for member in assets.filter({ $0.stackID == id }) {
            mutate(member.id) { $0.isStackCover = member.id == asset.id }
        }
    }

    func openStudio(_ tab: StudioTab) { studioTab = tab; presentStudio = true }

    /// Adding a stack uses all active members, including collapsed cards and
    /// members outside the current search. Single cards remain single images.
    func moodboardImageIDs(for ids: Set<UUID>) -> [UUID] {
        let stacks = Set(assets.filter { ids.contains($0.id) && !$0.isTrashed }.compactMap(\.stackID))
        return assets.filter {
            !$0.isTrashed && $0.kind == .image && (ids.contains($0.id) || $0.stackID.map { stacks.contains($0) } == true)
        }.map(\.id)
    }

    var boardAspectRatios: [UUID: Double] {
        Dictionary(uniqueKeysWithValues: assets.map { asset in
            (asset.id, Double(asset.width ?? 1) / Double(max(1, asset.height ?? 1)))
        })
    }

    func addToMoodboard(_ ids: [UUID], boardID: UUID) {
        guard let i = moodboards.firstIndex(where: { $0.id == boardID }) else { return }
        let count = moodboards[i].addImages(ids, aspectRatios: boardAspectRatios)
        activeMoodboardID = boardID
        saveBoards()
        let name = moodboards[i].name
        showToast(count == 0 ? "These images are already on \(name)" : "Added \(count) \(count == 1 ? "image" : "images") to \(name)", actionTitle: "Open board") { [weak self] in
            self?.activeMoodboardID = boardID; self?.openStudio(.boards)
        }
    }

    func arrangeMoodboard(_ id: UUID) {
        guard let i = moodboards.firstIndex(where: { $0.id == id }) else { return }
        let previous = moodboards[i].items
        moodboards[i].arrange(aspectRatios: boardAspectRatios)
        guard moodboards[i].items != previous else { return }
        saveBoards()
        registerLibraryUndo("Arranged moodboard") { [weak self] in
            guard let self, let index = self.moodboards.firstIndex(where: { $0.id == id }) else { return }
            let positions = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0) })
            for itemIndex in self.moodboards[index].items.indices {
                guard let old = positions[self.moodboards[index].items[itemIndex].id] else { continue }
                self.moodboards[index].items[itemIndex].x = old.x
                self.moodboards[index].items[itemIndex].y = old.y
                self.moodboards[index].items[itemIndex].width = old.width
                self.moodboards[index].items[itemIndex].height = old.height
            }
            self.saveBoards()
        }
    }

    func saveBoards() {
        let snapshot = moodboards
        let previous = boardSaveTask
        boardSaveTask = Task {
            await previous?.value
            do { try await repository.saveMoodboards(snapshot) }
            catch { errorMessage = error.localizedDescription }
        }
    }
}
