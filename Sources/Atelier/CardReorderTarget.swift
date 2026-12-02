import SwiftUI
import AtelierCore

private struct CardReorderDelegate: DropDelegate {
    let model: LibraryModel
    let assetID: UUID
    let enabled: Bool
    let onDrop: ([UUID]) -> Void
    let targeted: (Bool) -> Void
    func validateDrop(info: DropInfo) -> Bool { enabled && info.hasItemsConforming(to: [.atelierAssets]) }
    func dropEntered(info: DropInfo) {
        guard enabled else { return }
        targeted(true)
        // Live gap: move the dragged items (unsaved) the moment the drag
        // crosses a card, so the space opens where the drop would land
        // instead of everything snapping on release.
        let ids = AssetDragging.peekPendingIDs()
        guard !ids.isEmpty else { return }
        withAnimation(.spring(duration: 0.28, bounce: 0.12)) {
            model.reorderAssets(ids, before: assetID, persist: false)
        }
    }
    func dropExited(info: DropInfo) { targeted(false) }
    func dropUpdated(info: DropInfo) -> DropProposal? { enabled ? DropProposal(operation: .move) : nil }
    func performDrop(info: DropInfo) -> Bool {
        targeted(false)
        guard enabled, info.hasItemsConforming(to: [.atelierAssets]) else { return false }
        let ids = AssetDragging.takePendingIDs()
        guard !ids.isEmpty else { return false }
        onDrop(ids)
        model.dragEnded()
        return true
    }
}

struct CardReorderTarget: ViewModifier {
    let model: LibraryModel
    let assetID: UUID
    @State private var targeted = false
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                if targeted && model.sort == .custom {
                    Capsule().fill(Color.accentColor).frame(width: 4).padding(.vertical, 4).allowsHitTesting(false)
                }
            }
            .onDrop(of: [.atelierAssets], delegate: CardReorderDelegate(
                model: model,
                assetID: assetID,
                enabled: model.sort == .custom,
                onDrop: { ids in model.reorderAssets(ids, before: assetID) },
                targeted: { targeted = $0 }))
    }
}
