import SwiftUI

/// Lays its children out in rows and starts a new row when the next one does not fit.
struct WrappingRowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The bounds can be narrower than the proposal by a fraction of a point after pixel rounding.
        // Reflowing at that width can push a label below the height reserved by sizeThatFits.
        let result = arrange(proposal: proposal, subviews: subviews)
        let childProposal = ProposedViewSize(width: proposal.width, height: nil)
        for (subview, origin) in zip(subviews, result.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: childProposal)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        let childProposal = ProposedViewSize(width: proposal.width, height: nil)
        return rows(width: proposal.width ?? .infinity, sizes: subviews.lazy.map { $0.sizeThatFits(childProposal) })
    }

    func rows(width: CGFloat, sizes: some Sequence<CGSize>) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, usedWidth: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            rowHeight = max(rowHeight, size.height)
            usedWidth = max(usedWidth, x + size.width)
            x += size.width + spacing
        }
        let fittedWidth = max(usedWidth, min(width, usedWidth.rounded(.up)))
        return (CGSize(width: fittedWidth, height: y + rowHeight), origins)
    }
}
