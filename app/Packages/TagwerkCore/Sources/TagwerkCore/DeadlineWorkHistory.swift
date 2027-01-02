import Foundation

/// Elapsed work in explicitly linked blocks, indexed once for all task and occurrence windows.
/// Start at a local midnight. Rounding down both ends matches the future credit at the observation minute.
public struct DeadlineWorkHistory: Sendable {
    private let start: Date
    private let minutes: [TaskID: IndexSet]
    private let end: Int

    public init(from start: Date, until now: Date, blocks: [CalendarEvent], links: [String: TaskID]) {
        self.start = start
        let end = max(0, Int(now.timeIntervalSince(start) / 60))
        self.end = end
        var ranges: [TaskID: [Range<Int>]] = [:]
        for block in blocks where !block.isAllDay && !block.isCancelled {
            guard let id = links[block.id] else { continue }
            let lower = max(0, Int(block.start.timeIntervalSince(start) / 60))
            let upper = min(end, Int(block.end.timeIntervalSince(start) / 60))
            if lower < upper { ranges[id, default: []].append(lower..<upper) }
        }
        minutes = DeadlineDayInput.uncontestedMinutes(ranges, within: IndexSet(integersIn: 0..<end))
    }

    public func workedMinutes(for task: TaskID, since date: Date) -> Int {
        let lower = max(0, Int(date.timeIntervalSince(start) / 60))
        guard lower < end else { return 0 }
        return minutes[task]?.count(in: lower..<end) ?? 0
    }
}

/// Nominal session windows can overlap (e.g. Mondays and Wednesdays in one weekly rule).
/// Even a completed occurrence or one outside the requested range ends its own session.
/// Advancing a local series removes the previous occurrence from its rule. Its due day still closes the window.
public func deadlineSessionStarts(for recurrence: Recurrence, days: Set<PlanDay>, calendar: Calendar,
                                  previousOccurrence: PlanDay? = nil) -> [PlanDay: PlanDay] {
    guard let first = days.min(), let last = days.max() else { return [:] }
    let lower = sessionWindowStart(for: recurrence.rule, today: first, calendar: calendar) ?? first
    var afterPrevious = lower
    if let previousOccurrence, previousOccurrence < recurrence.start {
        afterPrevious = max(lower, previousOccurrence.adding(days: 1, calendar: calendar))
    }
    var result: [PlanDay: PlanDay] = [:]
    for day in occurrences(of: recurrence, in: lower...last, calendar: calendar) {
        if days.contains(day) {
            let start = sessionWindowStart(for: recurrence.rule, today: day, calendar: calendar) ?? day
            result[day] = max(start, afterPrevious)
        }
        afterPrevious = day.adding(days: 1, calendar: calendar)
    }
    return result
}
