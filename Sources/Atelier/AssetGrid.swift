import SwiftUI

/// Custom order must keep each card's state while its slot changes. A lazy
/// grid can discard shifted cells during a long move, briefly leaving holes
/// while their thumbnails reload. Keep a flat, ID-keyed set of children for
/// reordering; other sorts still use lazy realization for large collections.
struct AssetGrid<Content: View>: View {
    let minimumCardWidth: CGFloat
    let retainsCards: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if retainsCards {
            RetainedAssetGrid(minimumCardWidth: minimumCardWidth) { content }.scrollTargetLayout()
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumCardWidth), spacing: 18)], spacing: 21) {
                content
            }.scrollTargetLayout()
        }
    }
}

/// Adaptive columns without row containers: putting cards into separate
/// ForEach/GridRow parents would recreate their state on cross-row moves.
struct RetainedAssetGrid: Layout {
    var minimumCardWidth: CGFloat
    var columnSpacing: CGFloat = 18
    var rowSpacing: CGFloat = 21

    private struct Metrics {
        let width: CGFloat
        let columns: Int
        let cardWidth: CGFloat
        let rowHeights: [CGFloat]

        func height(spacing: CGFloat) -> CGFloat {
            rowHeights.reduce(0, +) + CGFloat(max(0, rowHeights.count - 1)) * spacing
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let metrics = measure(width: proposal.width, subviews: subviews)
        return CGSize(width: metrics.width, height: metrics.height(spacing: rowSpacing))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let metrics = measure(width: bounds.width, subviews: subviews)
        let cardProposal = ProposedViewSize(width: metrics.cardWidth, height: nil)
        var y = bounds.minY
        for (index, subview) in subviews.enumerated() {
            let column = index % metrics.columns
            let row = index / metrics.columns
            if column == 0, row > 0 { y += metrics.rowHeights[row - 1] + rowSpacing }
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(column) * (metrics.cardWidth + columnSpacing), y: y),
                          anchor: .topLeading, proposal: cardProposal)
        }
    }

    private func measure(width proposedWidth: CGFloat?, subviews: Subviews) -> Metrics {
        let minimum = max(1, minimumCardWidth)
        let width = max(0, proposedWidth.flatMap { $0.isFinite ? $0 : nil } ?? minimum)
        let columns = max(1, Int((width + columnSpacing) / (minimum + columnSpacing)))
        let cardWidth = max(0, (width - CGFloat(columns - 1) * columnSpacing) / CGFloat(columns))
        let proposal = ProposedViewSize(width: cardWidth, height: nil)
        var heights: [CGFloat] = []
        for (index, subview) in subviews.enumerated() {
            let row = index / columns
            if row == heights.count { heights.append(0) }
            heights[row] = max(heights[row], subview.sizeThatFits(proposal).height)
        }
        return Metrics(width: width, columns: columns, cardWidth: cardWidth, rowHeights: heights)
    }
}

/// Retain Custom-sort rows for the same stable drop handoff as the grid.
/// Other sorts keep lazy realization for large collections.
struct AssetList<Content: View>: View {
    let retainsRows: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if retainsRows {
            VStack(spacing: 0) { content }.scrollTargetLayout()
        } else {
            LazyVStack(spacing: 0) { content }.scrollTargetLayout()
        }
    }
}
