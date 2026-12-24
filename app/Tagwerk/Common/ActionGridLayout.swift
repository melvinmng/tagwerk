import SwiftUI

/// Balance a short group of actions without duplicating views or accessibility elements.
/// A pair stacks if either label is too wide. Four choices can also form two complete rows.
struct ActionGridLayout: Layout {
    var gap: CGFloat = 8
    var maximumColumns: Int = .max

    static func columns(width: CGFloat, gap: CGFloat, idealWidths: [CGFloat], maximumColumns: Int = .max) -> Int {
        let count = idealWidths.count
        guard count > 1, let largest = idealWidths.max() else { return 1 }
        for columns in stride(from: min(count, maximumColumns), through: 2, by: -1) where count.isMultiple(of: columns) {
            let available = (width - CGFloat(columns - 1) * gap) / CGFloat(columns)
            if largest <= available { return columns }
        }
        return 1
    }

    private func arrangement(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        let natural = (widths.max() ?? 0) * CGFloat(widths.count) + CGFloat(max(0, widths.count - 1)) * gap
        let available = max(0, width.flatMap { $0.isFinite ? $0 : nil } ?? natural)
        let columns = Self.columns(width: available, gap: gap, idealWidths: widths, maximumColumns: maximumColumns)
        let column = (available - CGFloat(columns - 1) * gap) / CGFloat(columns)
        let proposal = ProposedViewSize(width: column, height: nil)
        var frames: [CGRect] = []
        var bottom: CGFloat = 0
        for start in stride(from: 0, to: subviews.count, by: columns) {
            let top = start == 0 ? 0 : bottom + gap
            let row = start..<(start + columns)
            let height = row.map { subviews[$0].sizeThatFits(proposal).height }.max() ?? 0
            for index in row {
                frames.append(CGRect(x: CGFloat(index - start) * (column + gap), y: top, width: column, height: height))
            }
            bottom = top + height
        }
        return (CGSize(width: available, height: bottom), frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // Preserve the measured row count even if the frame has been rounded to the pixel grid.
        let frames = arrangement(width: proposal.width, subviews: subviews).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }
}
