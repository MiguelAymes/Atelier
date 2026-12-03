import SwiftUI
import AppKit
import AtelierCore

/// Gesture-driven card reorder for the grid in Custom sort — the
/// SwiftPieces ReorderList choreography, generalized to a wrapping grid:
/// hold briefly to lift, the card follows the cursor 1:1 as a floating
/// copy, the cards between origin and target shift aside one slot on a
/// spring, and release settles the card into the gap before the order is
/// committed. The data never moves during the drag — every motion is a
/// transform, so no layout or model publishes happen until the drop.
@Observable
@MainActor
final class CardDragModel {
    struct Carry: Equatable {
        let id: UUID
        let frame: CGRect        // origin slot, gridArea space
        let grabOffset: CGPoint  // cursor inside the card at lift
    }

    /// What the drag carries; non-nil for the whole drag.
    var carry: Carry?
    /// Cursor in gridArea space. Observed by the float only — the cards
    /// never read it (the marquee/filter-pill isolation lesson).
    var cursor: CGPoint = .zero
    /// Slot the card lands in if released now. Drives the shifts.
    var target: Int?
    /// Where the float is heading on release; nil while tracking 1:1.
    var settleAt: CGPoint?

    var fromIndex: Int = 0
    /// browserAssets ids and their gridArea frames, snapshotted at lift.
    /// Unrendered (lazy) cards carry zero-rects and never match.
    var order: [UUID] = []
    var frames: [CGRect] = []
    /// Sidebar rows that accept a gesture-dragged card (categories, tags,
    /// folders), registered by the rows themselves in global coordinates.
    /// Nothing renders from this dict, so layout-time writes are free.
    var sidebarTargets: [String: (frame: CGRect, action: ([UUID]) -> Void)] = [:]
    /// Row the float currently hovers. Read by the rows for their
    /// highlight; written only on change.
    var hoveredSidebar: String?
    /// Latched at drop: the shift-clear must not spring (a value-scoped
    /// .animation beats a disabled transaction, so suppression has to live
    /// in the modifier itself).
    var suppressShiftAnimation = false
    /// Latched just before the float goes away, so the real card fades in
    /// underneath a fading float instead of a hard cut.
    var fading = false
    /// True for the commit window: cells report an identity transition so
    /// the grid's structural diffing cannot animate moved neighbours out
    /// and back in, no matter what animation context is live.
    var committing = false
    /// Grid viewport origin in global space. Read-only for two jobs:
    /// hit-testing sidebar rows (global frames) with a grid-space cursor,
    /// and converting a sidebar row's frame back into grid coordinates
    /// for the settle. The float and every drop calculation stay in
    /// gridArea space — the known-good math.
    var gridGlobalOrigin: CGPoint = .zero
    /// Re-reads the live card frames — a safety refresh at drop, so the
    /// settle target comes from current geometry rather than the lift-time
    /// snapshot.
    func refreshFrames(from dict: [UUID: CGRect]) {
        frames = order.map { dict[$0] ?? .zero }
    }

    /// Hit-testing for the current cursor: grid slot first, then sidebar
    /// filing rows. Haptic ticks on either target change.
    func updateTarget() {
        guard carry != nil else { return }
        var hit: Int?
        for (i, frame) in frames.enumerated() where frame.width > 0 && frame.contains(cursor) {
            hit = i
            break
        }
        var hoveredRow: String?
        if hit == nil {
            let globalCursor = CGPoint(x: cursor.x + gridGlobalOrigin.x, y: cursor.y + gridGlobalOrigin.y)
            for (key, target) in sidebarTargets where target.frame.contains(globalCursor) {
                hoveredRow = key
                break
            }
        }
        let next = hit == fromIndex ? nil : hit
        if next != target {
            target = next
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        if hoveredRow != hoveredSidebar {
            hoveredSidebar = hoveredRow
            if hoveredRow != nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    static let snap = Animation.spring(duration: 0.32, bounce: 0.25)
    static let settle = Animation.spring(duration: 0.42, bounce: 0.38)

    /// The offset one card slides while the gap travels between origin and
    /// target, read from the static layout: the neighbor's frame IS the
    /// adjacent slot, wrapping rows included. The dragged card itself and
    /// everything outside the traveled span stay put.
    func shift(for index: Int) -> CGSize {
        guard let target, index != fromIndex else { return .zero }
        let direction: Int
        if target > fromIndex {
            guard index > fromIndex, index <= target else { return .zero }
            direction = -1  // the span slides back into the vacated origin slot
        } else {
            guard index >= target, index < fromIndex else { return .zero }
            direction = 1
        }
        guard frames.indices.contains(index), frames[index].width > 0 else { return .zero }
        let neighbor = index + direction
        guard frames.indices.contains(neighbor), frames[neighbor].width > 0 else { return .zero }
        return CGSize(width: frames[neighbor].minX - frames[index].minX,
                      height: frames[neighbor].minY - frames[index].minY)
    }
}

/// Attaches the lift gesture to one grid card (Custom sort only). The
/// 10 pt travel threshold arms the drag, so plain and double clicks fall
/// through to the tap gestures untouched.
private struct CardDragSource: ViewModifier {
    let model: LibraryModel
    let drag: CardDragModel
    let assetID: UUID
    let index: Int
    @Binding var frames: [UUID: CGRect]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .named("gridArea"))
                .onChanged { gesture in
                    if drag.carry == nil { lift(with: gesture) }
                    guard drag.carry != nil else { return }
                    drag.cursor = gesture.location
                    drag.updateTarget()
                }
                .onEnded { _ in drop() }
        )
    }

    private func lift(with gesture: DragGesture.Value) {
        let browser = model.browserAssets
        guard let from = browser.firstIndex(where: { $0.id == assetID }),
              let frame = frames[assetID], frame.width > 0 else { return }
        drag.order = browser.map(\.id)
        drag.frames = drag.order.map { frames[$0] ?? .zero }
        drag.fromIndex = from
        drag.target = nil
        drag.settleAt = nil
        drag.suppressShiftAnimation = false
        drag.fading = false
        // The real card leaves the grid (existing hide path); the float is
        // what the user sees. Selection follows the carried card so the
        // inspector lands with it. Everything stays in gridArea space.
        model.draggingIDs = [assetID]
        model.selectedIDs = [assetID]
        withAnimation(.easeOut(duration: 0.15)) {
            drag.carry = CardDragModel.Carry(id: assetID, frame: frame,
                                             grabOffset: gesture.location - frame.origin)
            drag.cursor = gesture.location
        }
    }

    private func drop() {
        guard let carry = drag.carry else { return }
        drag.suppressShiftAnimation = true
        drag.committing = true
        drag.refreshFrames(from: frames)
        if let key = drag.hoveredSidebar, let row = drag.sidebarTargets[key] {
            // Filing: the float lands on the sidebar row, then the action
            // runs and the grid restores itself (no reorder happened).
            withAnimation(reduceMotion ? .snappy : CardDragModel.settle) {
                drag.settleAt = CGPoint(x: row.frame.midX - drag.gridGlobalOrigin.x - carry.frame.width / 2,
                                        y: row.frame.midY - drag.gridGlobalOrigin.y - carry.frame.height / 2)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 0.4))
                row.action([carry.id])
                finish()
            }
        } else if let target = drag.target, drag.frames.indices.contains(target), drag.frames[target].width > 0 {
            // Settle the float into the gap, then commit the move and swap
            // the real card in — visually nothing jumps.
            withAnimation(reduceMotion ? .snappy : CardDragModel.settle) {
                drag.settleAt = CGPoint(x: drag.frames[target].minX, y: drag.frames[target].minY)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 0.45))
                // ReorderList's one-frame trick: the shifted cards are
                // ALREADY at their final visual positions, so the layout
                // swap must land with animations disabled — otherwise the
                // returning shift offsets replay the move as a second
                // travel animation.
                // ANIMATED move, not a silent one: a large instant
                // permutation makes the lazy grid tear down and re-realize
                // the moved cells — the vanish band (verified in a screen
                // recording: slots intact, cells unpainted for ~0.25 s).
                // An animated move keeps every cell alive; and because each
                // span card's endpoints coincide (new layout == old layout
                // + cleared shift), the interpolation is invisible. The
                // hidden dragged card glides to the gap under the float.
                withAnimation(reduceMotion ? Animation.linear(duration: 0.05) : .spring(duration: 0.3, bounce: 0)) {
                    drag.target = nil
                    commit(carry, to: target)
                }
                finish()
            }
        } else {
            // Cancelled: everything springs home; no data moved.
            let home = frames[carry.id].map { $0.origin } ?? carry.frame.origin
            withAnimation(reduceMotion ? .snappy : CardDragModel.snap) {
                drag.settleAt = home
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(reduceMotion ? 0.2 : 0.4))
                finish()
            }
        }
    }

    /// List move semantics decide the final sequence; the battle-tested
    /// reorder path applies it through the dragged block's successor.
    private func commit(_ carry: CardDragModel.Carry, to slot: Int) {
        var sequence = drag.order
        sequence.move(fromOffsets: IndexSet(integer: drag.fromIndex),
                      toOffset: slot > drag.fromIndex ? slot + 1 : slot)
        guard let landed = sequence.firstIndex(of: carry.id) else { return }
        let after = sequence.index(after: landed)
        if after < sequence.endIndex {
            model.reorderSingleAsset(carry.id, before: sequence[after])
        } else {
            model.reorderSingleAssetToEnd(carry.id)
        }
    }

    private func finish() {
        drag.hoveredSidebar = nil
        drag.order = []
        drag.frames = []
        Task { @MainActor in
            // Let the glide land while the float covers the gap; then
            // crossfade float -> card at the final slot.
            try? await Task.sleep(for: .milliseconds(300))
            drag.committing = false
            model.draggingIDs = []
            drag.fading = true
            try? await Task.sleep(for: .milliseconds(180))
            drag.carry = nil
            drag.settleAt = nil
            drag.fading = false
            drag.suppressShiftAnimation = false
        }
    }
}

/// One card's shift-aside offset. A tiny observer over the drag model so
/// the cards themselves never re-evaluate during the drag; the wrapped
/// content is an unchanged view value and SwiftUI skips it.
struct CardShift: ViewModifier {
    let drag: CardDragModel
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(drag.shift(for: index))
            .animation(drag.suppressShiftAnimation ? nil : (reduceMotion ? .snappy : CardDragModel.snap), value: drag.target)
    }
}

/// The lifted card: a floating copy over the grid that tracks the cursor
/// 1:1 — tracking is deliberately never animated, so the card stays under
/// the pointer — and springs to the landing slot on release.
struct CardDragFloat: View {
    let model: LibraryModel
    let drag: CardDragModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let carry = drag.carry,
           let asset = model.assets.first(where: { $0.id == carry.id }) {
            let topLeft = drag.settleAt ?? (drag.cursor - carry.grabOffset)
            AssetCard(asset: asset, repository: model.repository, selected: true,
                      thumbnailRevision: model.thumbnailRevision, query: model.query,
                      analysisState: model.analysisState(for: asset),
                      stackCount: model.stackCount(for: asset))
                .frame(width: carry.frame.width, height: carry.frame.height)
                .scaleEffect(reduceMotion ? 1 : 1.03)
                .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                .opacity(drag.fading ? 0 : 1)
                .animation(.easeOut(duration: 0.15), value: drag.fading)
                .position(x: topLeft.x + carry.frame.width / 2, y: topLeft.y + carry.frame.height / 2)
                .animation(nil, value: drag.cursor)
                .animation(drag.settleAt == nil ? nil : (reduceMotion ? .snappy : CardDragModel.settle), value: drag.settleAt)
                .animation(.easeOut(duration: 0.15), value: drag.carry)
                .allowsHitTesting(false)
        }
    }
}

extension CGPoint {
    static func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }
}

/// Routes the grid card's drag by sort mode: Custom sort uses the gesture
/// reorder (lift, track, shift-aside, settle); every other sort keeps the
/// native drag for folder/tag filing and Finder exports.
struct GridDragSystem: ViewModifier {
    let model: LibraryModel
    let drag: CardDragModel
    let asset: Asset
    let index: Int
    @Binding var frames: [UUID: CGRect]

    func body(content: Content) -> some View {
        if model.sort == .custom {
            content
                .modifier(CardShift(drag: drag, index: index))
                .modifier(CardDragSource(model: model, drag: drag, assetID: asset.id, index: index, frames: $frames))
        } else {
            content.onDrag {
                let ids = model.selectedIDs.contains(asset.id) ? Array(model.selectedIDs) : [asset.id]
                return AssetDragging.provider(ids: ids, fileURL: model.repository.fileURL(for: asset))
            }
        }
    }
}
