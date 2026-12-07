import SwiftUI
import AppKit
import AtelierCore

/// Gesture-driven card reorder for the grid in Custom sort — the
/// SwiftPieces ReorderList choreography, generalized to a wrapping grid:
/// drag to lift, the card follows the cursor 1:1 as a floating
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
    /// Cards without reported geometry carry zero-rects and never match.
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
    var scrollOffset: CGFloat = 0
    var viewportSize: CGSize = .zero
    var maximumScrollOffset: CGFloat = 0

    /// Only translate the original slots by actual scroll travel. Never
    /// sample shifted card reports: those contain the reorder transforms.
    func didScroll(to offset: CGFloat) {
        let delta = offset - scrollOffset
        scrollOffset = offset
        guard carry != nil, !committing, delta != 0 else { return }
        frames = frames.map { $0.width > 0 ? $0.offsetBy(dx: 0, dy: -delta) : $0 }
        updateTarget()
    }

    /// Points per second; remain still in the middle or over the sidebar.
    var edgeScrollVelocity: CGFloat {
        guard carry != nil, !committing, viewportSize.height > 0,
              cursor.x >= 0, cursor.x <= viewportSize.width else { return 0 }
        let edge = min(56, viewportSize.height / 3)
        if cursor.y < edge {
            return -720 * min(1, max(0, (edge - cursor.y) / edge))
        }
        if cursor.y > viewportSize.height - edge {
            return 720 * min(1, max(0, (cursor.y - viewportSize.height + edge) / edge))
        }
        return 0
    }

    /// Keep the lift-time SLOT geometry throughout the settle. Live card
    /// reports include CardShift's offsets: refreshing from them at mouse-up
    /// applies those transforms a second time, piles neighbours together,
    /// and sends the float to an occupied slot for the whole settle delay.
    func beginDrop() {
        suppressShiftAnimation = true
        committing = true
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

/// Attaches the lift gesture to one card or row (Custom sort only). The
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
                    guard drag.carry != nil, !drag.committing else { return }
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
        drag.beginDrop()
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
                // The retained grid preserves every card across the move.
                // Swap the layout and clear the shifts atomically: each
                // neighbour's new slot is exactly its old, shifted position.
                // A second layout animation can send wrapping cards outside
                // the viewport while their shift disappears.
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    drag.target = nil
                    commit(carry, to: target)
                    finish()
                }
            }
        } else {
            // Cancelled: everything springs home; no data moved.
            let home = drag.frames.indices.contains(drag.fromIndex)
                ? drag.frames[drag.fromIndex].origin : carry.frame.origin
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
            // Let the committed layout render under the float, then
            // crossfade it into the real card at the same slot.
            await Task.yield()
            model.draggingIDs = []
            drag.fading = true
            try? await Task.sleep(for: .milliseconds(180))
            drag.carry = nil
            drag.settleAt = nil
            drag.fading = false
            drag.suppressShiftAnimation = false
            // Keep the grid's restore animation disabled until the float
            // is gone. Task.yield is not a rendered-frame boundary; clearing
            // this flag with draggingIDs can reanimate the layout swap.
            drag.committing = false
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
    var listNamespace: Namespace.ID? = nil
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let carry = drag.carry,
           let asset = model.assets.first(where: { $0.id == carry.id }) {
            let topLeft = drag.settleAt ?? (drag.cursor - carry.grabOffset)
            floatingContent(asset)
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
    @ViewBuilder private func floatingContent(_ asset: Asset) -> some View {
        if let listNamespace {
            AssetListRow(asset: asset, repository: model.repository, selected: true,
                         thumbnailRevision: model.thumbnailRevision,
                         analysisState: model.analysisState(for: asset),
                         zoomNamespace: listNamespace, zoomed: false)
                .background(palette.canvas, in: RoundedRectangle(cornerRadius: PanelMetrics.cornerField))
        } else {
            AssetCard(asset: asset, repository: model.repository, selected: true,
                      thumbnailRevision: model.thumbnailRevision, query: model.query,
                      analysisState: model.analysisState(for: asset),
                      stackCount: model.stackCount(for: asset))
        }
    }
}

extension CGPoint {
    static func - (lhs: CGPoint, rhs: CGPoint) -> CGPoint {
        CGPoint(x: lhs.x - rhs.x, y: lhs.y - rhs.y)
    }
}

/// Routes a grid card or list row's drag by sort mode: Custom sort uses the gesture
/// reorder (lift, track, shift-aside, settle); every other sort keeps the
/// native drag for folder/tag filing and Finder exports.
struct AssetDragSystem: ViewModifier {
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

/// One viewport controller for both layouts. The task belongs to the scroll
/// view, so moving the source offscreen does not stop edge scrolling.
struct CardDragScrolling: ViewModifier {
    let drag: CardDragModel
    @Binding var position: ScrollPosition

    private struct Metrics: Equatable {
        let offset: CGFloat
        let size: CGSize
        let maximum: CGFloat
    }

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: Metrics.self) { geometry in
                Metrics(offset: geometry.contentOffset.y,
                        size: geometry.containerSize,
                        maximum: max(0, geometry.contentSize.height - geometry.containerSize.height))
            } action: { _, metrics in
                drag.viewportSize = metrics.size
                drag.maximumScrollOffset = metrics.maximum
                drag.didScroll(to: metrics.offset)
            }
            .task(id: drag.carry?.id) {
                while !Task.isCancelled, drag.carry != nil, !drag.committing {
                    let next = min(drag.maximumScrollOffset,
                                   max(0, drag.scrollOffset + drag.edgeScrollVelocity / 60))
                    if next != drag.scrollOffset {
                        var transaction = Transaction(animation: nil)
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            position.scrollTo(point: CGPoint(x: 0, y: next))
                        }
                    }
                    do { try await Task.sleep(for: .seconds(1.0 / 60)) }
                    catch { return }
                }
            }
    }
}
