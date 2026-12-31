import Foundation
import TagwerkCore

/// Maps local suggestion times to the timeline's elapsed minutes since midnight.
struct TimelineSuggestionLayout {
    let day: PlanDay
    let calendar: Calendar

    private func elapsed(_ wallMinutes: Int) -> Int {
        day.elapsedMinutes(forWallMinutes: wallMinutes, calendar: calendar)
    }

    /// Current and previous blocks have a clock start and a real duration.
    func block(_ position: SuggestionPosition) -> Range<Int> {
        let start = elapsed(position.startMinutes ?? 0)
        let duration = max(0, position.minutes ?? 15)
        return start..<(start + duration)
    }

    /// Both work windows have explicit clock boundaries. A spring gap can collapse a window.
    func extensions(proposed: WorkHours, regular: WorkHours?) -> [Range<Int>] {
        let start = elapsed(proposed.startMinutes)
        let end = elapsed(proposed.endMinutes)
        guard start < end else { return [] }
        guard let regular, regular.minutes > 0 else { return [start..<end] }
        let workStart = elapsed(regular.startMinutes)
        let workEnd = elapsed(regular.endMinutes)
        guard workStart < workEnd else { return [start..<end] }

        var ranges: [Range<Int>] = []
        if start < workStart { ranges.append(start..<min(workStart, end)) }
        if end > workEnd { ranges.append(max(workEnd, start)..<end) }
        return ranges
    }
}
