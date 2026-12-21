import CoreGraphics
import Foundation

/// Pure grid-geometry logic shared by the marquee selection and preview
/// navigation, kept out of the views so it is unit-testable.
public enum GridGeometry {
    /// A drag starting at `point` begins on empty space when no card frame
    /// contains it (frames expand by 2pt so borders count as the card).
    public static func startsOnEmptySpace(_ point: CGPoint, frames: [UUID: CGRect]) -> Bool {
        !frames.values.contains { $0.insetBy(dx: -2, dy: -2).contains(point) }
    }

    /// Ids of the cards whose frames intersect the marquee rectangle. A
    /// degenerate (zero-area) rect selects nothing — CGRect.intersects treats
    /// its origin corner as touching, which would single out one card.
    public static func selection(in rect: CGRect, frames: [UUID: CGRect]) -> Set<UUID> {
        guard !rect.isEmpty else { return [] }
        return Set(frames.filter { $0.value.intersects(rect) }.map(\.key))
    }

    /// The nearest card strictly below (or above) `frame`, preferring the
    /// closest to the same column. Ties on vertical distance resolve toward
    /// the horizontally nearest.
    public static func verticalNeighbor(of frame: CGRect, frames: [UUID: CGRect], down: Bool) -> UUID? {
        let midX = frame.midX
        let candidates = frames.filter { entry in
            down ? entry.value.minY >= frame.maxY - 1 : entry.value.maxY <= frame.minY + 1
        }
        return candidates.min { a, b in
            let va = down ? a.value.minY - frame.maxY : frame.minY - a.value.maxY
            let vb = down ? b.value.minY - frame.maxY : frame.minY - b.value.maxY
            return va == vb ? abs(a.value.midX - midX) < abs(b.value.midX - midX) : va < vb
        }?.key
    }
}

/// The anchor and measured cards stay in scroll-content coordinates for one drag.
public struct GridMarquee {
    private let anchor: CGPoint
    private var measuredFrames: [UUID: CGRect] = [:]

    public init(start: CGPoint, scrollOffset: CGFloat) {
        anchor = CGPoint(x: start.x, y: start.y + scrollOffset)
    }

    public func rect(at pointer: CGPoint, scrollOffset: CGFloat) -> CGRect {
        let y = pointer.y + scrollOffset
        return CGRect(x: min(anchor.x, pointer.x), y: min(anchor.y, y),
                      width: abs(anchor.x - pointer.x), height: abs(anchor.y - y))
    }

    public mutating func selection(in rect: CGRect, realizedFrames: [UUID: CGRect]) -> Set<UUID> {
        measuredFrames.merge(realizedFrames, uniquingKeysWith: { _, latest in latest })
        return GridGeometry.selection(in: rect, frames: measuredFrames)
    }
}
