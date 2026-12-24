import CoreGraphics
import TagwerkCore

/// A horizontal slot in the day grid. All entries in an overlap chain share the same column boundaries.
/// A shorter entry may use columns to its right if they remain vacant for its entire duration.
struct TimelineColumn: Equatable {
    let start: Int
    let span: Int
    let count: Int

    static let full = TimelineColumn(start: 0, span: 1, count: 1)

    static func positions(for intervals: [Range<Int>]) -> [TimelineColumn] {
        let indices = TagwerkCore.columns(for: intervals)
        var slots = Array(repeating: full, count: intervals.count)
        for group in TagwerkCore.overlapGroups(for: intervals) where group.count > 1 {
            let count = (group.map { indices[$0] }.max() ?? 0) + 1
            for index in group {
                let start = indices[index]
                var end = count
                for other in group where indices[other] > start && indices[other] < end {
                    if intervals[index].overlaps(intervals[other]) { end = indices[other] }
                }
                slots[index] = TimelineColumn(start: start, span: end - start, count: count)
            }
        }
        return slots
    }

    func offset(in width: CGFloat) -> CGFloat { width / CGFloat(count) * CGFloat(start) }
    func width(in width: CGFloat) -> CGFloat { width / CGFloat(count) * CGFloat(span) }
}
