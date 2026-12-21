import AppKit
import Observation
import SwiftUI
import Testing
@testable import Atelier
import AtelierCore

@MainActor @Observable
private final class GridProbe {
    var order = (0..<138).map { _ in UUID() }
    let drag = CardDragModel()
    var position = ScrollPosition()
    var hidden: UUID?
    var frames: [UUID: CGRect] = [:]
    var lifetimes: [UUID: UUID] = [:]
    var appearances = 0
    var disappearances = 0
}

private struct ProbeCard: View {
    let id: UUID
    let probe: GridProbe
    @State private var lifetime = UUID()

    var body: some View {
        Color.blue.frame(height: 222)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("grid")) } action: { probe.frames[id] = $0 }
            .onAppear {
                probe.lifetimes[id] = lifetime
                probe.appearances += 1
            }
            .onDisappear { probe.disappearances += 1 }
    }
}

private struct ProbeGrid: View {
    let probe: GridProbe
    var list = false

    var body: some View {
        ScrollView {
            if list {
                AssetList(retainsRows: true) { cards }
            } else {
                AssetGrid(minimumCardWidth: 190, retainsCards: true) {
                    cards
                }
            }
        }.coordinateSpace(name: "grid")
            .modifier(CardDragScrolling(drag: probe.drag, position: Bindable(probe).position))
    }

    private var cards: some View {
        ForEach(Array(probe.order.enumerated()), id: \.element) { index, id in
            ProbeCard(id: id, probe: probe)
                .modifier(CardShift(drag: probe.drag, index: index))
                .opacity(probe.hidden == id ? 0 : 1)
        }
    }
}

private struct MarqueeProbeGrid: View {
    let probe: GridProbe
    let store: CardFrameStore
    let selected: Set<UUID>

    var body: some View {
        ScrollView {
            AssetGrid(minimumCardWidth: 180, retainsCards: false) {
                ForEach(probe.order, id: \.self) { id in
                    (selected.contains(id) ? Color.green : Color.blue).frame(height: 150)
                        .modifier(MarqueeCardFrame(id: id, store: store))
                        .onDisappear { probe.disappearances += 1 }
                }
            }
            .padding(.horizontal, 28).padding(.top, 6)
            .coordinateSpace(name: "gridContent")
        }
        .coordinateSpace(name: "gridArea")
        .scrollPosition(Bindable(probe).position)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            probe.drag.scrollOffset = offset
        }
        .frame(width: 650, height: 350)
    }
}

/// Exercise SwiftUI's actual child lifetime and geometry, including cards
/// outside the viewport. Arithmetic-only tests cannot detect recycled cells.
extension AtelierInteractionTests {
    @Test @MainActor func marqueeReselectsTheSameCardsAfterScrollingAndClearing() async throws {
        _ = NSApplication.shared
        let probe = GridProbe(), store = CardFrameStore()
        let host = NSHostingView(rootView: MarqueeProbeGrid(probe: probe, store: store, selected: []))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 650, height: 350),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }

        func settle() async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(80))
            host.layoutSubtreeIfNeeded()
        }
        try await settle()
        // Three columns. Sweep the first column down six rows, clear, then
        // sweep back up through the same rows with a fresh gesture.
        let expected = Set(stride(from: 0, to: 18, by: 3).map { probe.order[$0] })
        for down in [true, false, true] {
            let start = CGPoint(x: 10, y: down ? 1 : 320)
            var drag = GridMarquee(start: start, scrollOffset: probe.drag.scrollOffset)
            let pointer = CGPoint(x: 80, y: down ? 320 : 1)
            var selected = Set<UUID>()
            for step in 0...4 {
                let offset = CGFloat(down ? step : 4 - step) * 171
                probe.position.scrollTo(point: CGPoint(x: 0, y: offset))
                try await settle()
                #expect(abs(probe.drag.scrollOffset - offset) < 1)
                let rect = drag.rect(at: pointer, scrollOffset: probe.drag.scrollOffset)
                selected = drag.selection(in: rect, realizedFrames: store.marqueeFrames)
            }
            #expect(probe.disappearances > 0)
            #expect(selected == expected)
            host.rootView = MarqueeProbeGrid(probe: probe, store: store, selected: selected)
            try await settle()
            host.rootView = MarqueeProbeGrid(probe: probe, store: store, selected: [])
            try await settle()
        }
    }

    @Test(arguments: [false, true]) @MainActor func retainedGridKeepsCardsAliveAcrossWrappingAndFarMoves(list: Bool) async throws {
        _ = NSApplication.shared
        let probe = GridProbe()
        let host = NSHostingView(rootView: ProbeGrid(probe: probe, list: list))
        host.frame = CGRect(x: 0, y: 0, width: 650, height: 500)

        func render() async throws {
            host.layoutSubtreeIfNeeded()
            // SwiftUI delivers lifecycle/geometry actions after the layout pass.
            try await Task.sleep(for: .milliseconds(50))
            host.layoutSubtreeIfNeeded()
        }

        try await render()
        #expect(probe.appearances == 138)
        let lifetimes = probe.lifetimes
        let slots = try probe.order.map { try #require(probe.frames[$0]) }
        if list {
            #expect(slots[1].minY == slots[0].maxY)
            #expect(slots[2].minY == slots[1].maxY)
        } else {
            #expect(slots[0].minY == slots[2].minY)
            #expect(slots[3].minY > slots[2].minY)
            #expect(abs(slots[1].minX - slots[0].maxX - 18) < 0.1)
            #expect(abs(slots[3].minY - slots[0].maxY - 21) < 0.1)
        }

        for (from, target) in [(0, 8), (8, 0), (1, 137), (137, 2), (2, 3), (3, 2)] {
            let carried = probe.order[from]
            probe.hidden = carried
            probe.drag.order = probe.order
            probe.drag.frames = slots
            probe.drag.fromIndex = from
            probe.drag.target = target
            try await render()

            // Geometry reports include the shift-aside transforms. Re-reading
            // them on mouse-up used to feed shifted slots back into shift(for:),
            // collapsing neighbours onto each other for the entire settle.
            let shiftsBeforeRelease = probe.order.indices.map { probe.drag.shift(for: $0) }
            let framesBeforeRelease = probe.frames
            probe.drag.beginDrop()
            #expect(probe.drag.frames == slots)
            #expect(probe.order.indices.map { probe.drag.shift(for: $0) } == shiftsBeforeRelease)
            try await render()
            #expect(probe.frames == framesBeforeRelease)

            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                probe.drag.target = nil
                probe.order.move(fromOffsets: IndexSet(integer: from), toOffset: target > from ? target + 1 : target)
            }
            try await render()
            probe.hidden = nil
            try await render()
            probe.drag.suppressShiftAnimation = false

            #expect(probe.order[target] == carried)
            #expect(probe.lifetimes == lifetimes)
            #expect(probe.appearances == 138)
            #expect(probe.disappearances == 0)
            for (index, id) in probe.order.enumerated() {
                #expect(probe.frames[id] == slots[index])
            }
        }

        // Resizing changes the number of columns without rebuilding row parents.
        host.frame.size.width = 410
        try await render()
        #expect(probe.lifetimes == lifetimes)
        #expect(probe.appearances == 138)
        #expect(probe.disappearances == 0)
        let first = try #require(probe.frames[probe.order[0]])
        let second = try #require(probe.frames[probe.order[1]])
        let third = try #require(probe.frames[probe.order[2]])
        if list {
            #expect(second.minY == first.maxY)
            #expect(third.minY == second.maxY)
        } else {
            #expect(first.minY == second.minY)
            #expect(third.minY > first.minY)
        }
    }


    @Test(arguments: [false, true]) @MainActor
    func edgeScrollingMovesContentUnderStationaryDragAndStopsOnDrop(list: Bool) async throws {
        _ = NSApplication.shared
        let probe = GridProbe()
        let host = NSHostingView(rootView: ProbeGrid(probe: probe, list: list))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 650, height: 500),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let slots = try probe.order.map { try #require(probe.frames[$0]) }
        let drag = probe.drag
        #expect(drag.viewportSize.height > 0)
        #expect(drag.maximumScrollOffset > 0)
        drag.order = probe.order
        drag.frames = slots
        drag.fromIndex = 0
        drag.cursor = CGPoint(x: slots[0].midX, y: 498)
        drag.carry = .init(id: probe.order[0], frame: slots[0], grabOffset: .zero)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        #expect(drag.scrollOffset > 0)
        let offset = drag.scrollOffset
        #expect(drag.cursor.y == 498)
        #expect(abs(drag.frames[0].minY - (slots[0].minY - offset)) < 0.1)
        // The stationary pointer may be over a grid row gap at this
        // instant. Choose actual newly revealed content before asserting
        // a drop target instead of relying on the scroll timer's phase.
        let revealed = try #require(drag.frames.indices.first { index in
            slots[index].minY >= 500 && drag.frames[index].minY < 499 && drag.frames[index].maxY > 1
        })
        let revealedFrame = drag.frames[revealed]
        drag.cursor = CGPoint(x: revealedFrame.midX,
            y: (max(1, revealedFrame.minY) + min(499, revealedFrame.maxY)) / 2)
        drag.updateTarget()
        #expect(drag.target == revealed)

        drag.cursor.y = 1
        try await Task.sleep(for: .milliseconds(180))
        #expect(drag.scrollOffset < offset)
        drag.cursor.y = 250
        try await Task.sleep(for: .milliseconds(60))
        let stopped = drag.scrollOffset
        try await Task.sleep(for: .milliseconds(100))
        #expect(drag.scrollOffset == stopped)

        // Reach content that was far outside the original viewport and hold
        // against the bottom boundary: no accumulated scroll overshoot.
        probe.position.scrollTo(point: CGPoint(x: 0, y: drag.maximumScrollOffset))
        try await Task.sleep(for: .milliseconds(100))
        drag.cursor.y = 498
        try await Task.sleep(for: .milliseconds(100))
        #expect(abs(drag.scrollOffset - drag.maximumScrollOffset) < 0.1)
        #expect(drag.target != nil)
        let atBottom = drag.scrollOffset
        drag.beginDrop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(drag.scrollOffset == atBottom)
        #expect(drag.edgeScrollVelocity == 0)
        #expect(probe.appearances == 138)
        #expect(probe.disappearances == 0)
        drag.carry = nil
    }

    @Test @MainActor func dragScrollTranslationPreservesSlotSpacingAndSidebarStopsScrolling() {
        let drag = CardDragModel()
        let ids = (0..<4).map { _ in UUID() }
        drag.viewportSize = CGSize(width: 600, height: 300)
        drag.frames = (0..<4).map { CGRect(x: 0, y: $0 * 64, width: 600, height: 64) }
        drag.order = ids
        drag.carry = .init(id: ids[0], frame: drag.frames[0], grabOffset: .zero)
        drag.cursor = CGPoint(x: 200, y: 299)
        drag.target = 3
        let shifts = (0..<4).map { drag.shift(for: $0) }
        drag.didScroll(to: 64)
        #expect(drag.frames[3].minY == 128)
        drag.target = 3
        #expect((0..<4).map { drag.shift(for: $0) } == shifts)
        drag.cursor.x = -20
        #expect(drag.edgeScrollVelocity == 0)
        drag.cursor.x = 200
        #expect(drag.edgeScrollVelocity > 0)
        drag.cursor.y = 0
        #expect(drag.edgeScrollVelocity < 0)
        drag.beginDrop()
        let frozen = drag.frames
        drag.didScroll(to: 90)
        #expect(drag.frames == frozen)
    }

    @Test @MainActor func scrollTargetsKeepFarAssetVisibleAcrossGridAndList() async throws {
        _ = NSApplication.shared
        let probe = GridProbe()
        let host = NSHostingView(rootView: ProbeGrid(probe: probe))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 650, height: 500),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        let selected = probe.order[120]
        for list in [false, true, false] {
            host.rootView = ProbeGrid(probe: probe, list: list)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
            probe.position.scrollTo(id: selected, anchor: .center)
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let frame = try #require(probe.frames[selected])
            #expect(frame.minY >= 0 && frame.maxY <= 500)
        }
    }
}
