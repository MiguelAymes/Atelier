import CoreGraphics
import Foundation
import Testing
@testable import AtelierCore

private func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

/// A 3-wide grid: row 0 at y=0, row 1 at y=200, columns at x=0/210/420,
/// cards 180×170 — close to the real adaptive layout.
private let grid: [UUID: CGRect] = [
    id(1): CGRect(x: 0, y: 0, width: 180, height: 170),
    id(2): CGRect(x: 210, y: 0, width: 180, height: 170),
    id(3): CGRect(x: 420, y: 0, width: 180, height: 170),
    id(4): CGRect(x: 0, y: 200, width: 180, height: 170),
    id(5): CGRect(x: 210, y: 200, width: 180, height: 170),
    id(6): CGRect(x: 420, y: 200, width: 180, height: 170),
]

@Test func emptySpaceDetectionMatchesCardCoverage() {
    #expect(GridGeometry.startsOnEmptySpace(CGPoint(x: 90, y: 85), frames: grid) == false)   // center of card 1
    #expect(GridGeometry.startsOnEmptySpace(CGPoint(x: 195, y: 85), frames: grid) == true)   // gap between columns
    #expect(GridGeometry.startsOnEmptySpace(CGPoint(x: 500, y: 500), frames: grid) == true)  // below everything
    // The 2pt tolerance: just inside the card edge counts as the card.
    #expect(GridGeometry.startsOnEmptySpace(CGPoint(x: 1, y: 1), frames: grid) == false)
    #expect(GridGeometry.startsOnEmptySpace(CGPoint(x: -3, y: -3), frames: grid) == true)
    #expect(GridGeometry.startsOnEmptySpace(CGPoint(x: 0, y: 0), frames: [:]) == true)
}

@Test func marqueeSelectionIntersectsOnlyCoveredCards() {
    // A band over the first column of both rows.
    let rect = CGRect(x: 0, y: 0, width: 100, height: 380)
    #expect(GridGeometry.selection(in: rect, frames: grid) == [id(1), id(4)])
    // A band entirely in the gutter selects nothing.
    let gutter = CGRect(x: 185, y: 0, width: 20, height: 400)
    #expect(GridGeometry.selection(in: gutter, frames: grid).isEmpty)
    // A wide sweep over row 0.
    let topRow = CGRect(x: 0, y: 10, width: 600, height: 100)
    #expect(GridGeometry.selection(in: topRow, frames: grid) == [id(1), id(2), id(3)])
    #expect(GridGeometry.selection(in: .zero, frames: grid).isEmpty)
}

@Test func verticalNeighborStaysInTheColumnAndClampsAtEdges() {
    // Straight down from card 1 must land on card 4, not on 2 or 3.
    #expect(GridGeometry.verticalNeighbor(of: grid[id(1)]!, frames: grid, down: true) == id(4))
    // Straight up from card 5 must land on card 2.
    #expect(GridGeometry.verticalNeighbor(of: grid[id(5)]!, frames: grid, down: false) == id(2))
    // Nothing exists above row 0 or below row 1.
    #expect(GridGeometry.verticalNeighbor(of: grid[id(2)]!, frames: grid, down: false) == nil)
    #expect(GridGeometry.verticalNeighbor(of: grid[id(6)]!, frames: grid, down: true) == nil)
    // From a frame between columns, the horizontally nearest row partner
    // wins (midX 185 is decisively closer to column 0's midX 90).
    let between = CGRect(x: 95, y: 0, width: 180, height: 170)
    #expect(GridGeometry.verticalNeighbor(of: between, frames: grid, down: true) == id(4))
}

@Test func marqueeGestureContract() {
    // The gesture contract from LibraryView: additive mode unions with the
    // base selection; plain mode replaces it.
    let rect = CGRect(x: 0, y: 0, width: 600, height: 100) // row 0
    let base: Set<UUID> = [id(6)]
    #expect(base.union(GridGeometry.selection(in: rect, frames: grid)) == [id(1), id(2), id(3), id(6)])
    #expect(GridGeometry.selection(in: rect, frames: grid) == [id(1), id(2), id(3)])
}

@Test func marqueeKeepsRowsAfterLazyGridReleasesTheirFrames() {
    var drag = GridMarquee(start: CGPoint(x: 195, y: 170), scrollOffset: 0)
    let earlyFrame = CGRect(x: 0, y: 200, width: 180, height: 170)
    let lateFrame = CGRect(x: 0, y: 600, width: 180, height: 170)

    let first = drag.rect(at: CGPoint(x: 10, y: 350), scrollOffset: 0)
    #expect(drag.selection(in: first, realizedFrames: [id(1): earlyFrame]) == [id(1)])

    // After scrolling, only the newly realized card reports a frame. A pointer
    // update and release at the same offset must still include the earlier card.
    let afterScroll = drag.rect(at: CGPoint(x: 10, y: 160), scrollOffset: 500)
    let visible = [id(2): lateFrame]
    #expect(drag.selection(in: afterScroll, realizedFrames: visible) == [id(1), id(2)])
    #expect(drag.selection(in: afterScroll, realizedFrames: visible) == [id(1), id(2)])

    let reversed = drag.rect(at: CGPoint(x: 10, y: 320), scrollOffset: 0)
    #expect(drag.selection(in: reversed, realizedFrames: [id(1): earlyFrame]) == [id(1)])
}
