import Foundation

// The fixed order of the candidates of the day planner (design §5.3). Titles and sources do not enter the order, so that no
// collation and no input order can change it; the task key decides last, compared byte by byte.

/// The class of a candidate in the rank; lower comes first.
enum DayPlanClass: Int, Sendable, Comparable {
    /// A deadline with a time on the planning day that has not passed yet.
    case timedDeadline = 0
    case overdue = 1
    /// Due on the planning day (without a time or with a time that has passed), or the latest start is reached.
    case dueToday = 2
    case other = 3

    static func < (lhs: DayPlanClass, rhs: DayPlanClass) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A task the planner may place, with everything the rank and the decoder need.
struct DayPlanCandidate: Sendable, Hashable {
    /// `TaskID.key`.
    var key: String
    /// Length of the block: at least 15 minutes.
    var minutes: Int
    var load: CognitiveLoad?
    /// 1 to 5; 9 without a priority.
    var priority: Int
    var rankClass: DayPlanClass
    /// The block has to end by this elapsed minute (deadline with a time on the planning day).
    var limit: Int?
    /// Earliest of due date and deadline; `nil` without one.
    var dueDay: PlanDay?
    /// A limit that is still enforced lies before the planning day: no block on this day can meet it.
    var limitIsUnreachable: Bool
}

enum DayPlannerRank {
    /// What a due date or deadline means for a block on the planning day. The same rule as the existing check of the
    /// suggestions: a limit that has passed, or lies before the first work day, is not enforced any more.
    private enum LimitState {
        case unlimited
        /// The block has to end by this wall-clock minute.
        case endsBy(Int)
        case unreachable
    }

    private static func limitState(_ limit: DueDate?, planningDay: PlanDay, input: PlanInput) -> LimitState {
        guard let limit else { return .unlimited }
        let limitDay = PlanDay(limit)
        let limitMinutes = limit.hour.map { $0 * 60 + (limit.minute ?? 0) }
        if limitDay < max(input.today, input.earliestWorkDay) { return .unlimited }
        if limitDay == input.today, let limitMinutes, limitMinutes <= input.nowMinutes { return .unlimited }
        if planningDay > limitDay { return .unreachable }
        if planningDay == limitDay, let limitMinutes { return .endsBy(limitMinutes) }
        return .unlimited
    }

    /// The candidates of the planning day in rank order. `loads` holds the resolved load per task key; a missing key
    /// means unrated.
    static func candidates(input: PlanInput, loads: [String: CognitiveLoad]) -> [DayPlanCandidate] {
        guard input.scope == .day, let day = input.days.first else { return [] }
        let planning = day.day
        let result = input.tasks.compactMap { task -> DayPlanCandidate? in
            if let first = task.earliestStartDay, planning < first { return nil }
            var limits: [Int] = []
            var unreachable = false
            for entry in [task.due, task.anchor] {
                switch limitState(entry, planningDay: planning, input: input) {
                case .unlimited: break
                case .endsBy(let wallMinutes): limits.append(day.elapsedMinutes(forWall: wallMinutes))
                case .unreachable: unreachable = true
                }
            }
            let limit = limits.min()
            let dueDay = [task.due.map(PlanDay.init), task.anchor.map(PlanDay.init)].compactMap { $0 }.min()
            let rankClass: DayPlanClass
            if limit != nil {
                rankClass = .timedDeadline
            } else if let dueDay, dueDay < planning {
                rankClass = .overdue
            } else if dueDay == planning || task.latestStart.map({ $0 <= planning }) == true {
                rankClass = .dueToday
            } else {
                rankClass = .other
            }
            // Direct callers may supply a total only. An explicit remainder always takes precedence.
            let open = task.remainingMinutes ?? task.expectedMinutes ?? task.minutes ?? input.defaultTaskMinutes
            if task.remainingMinutes == 0 { return nil }
            let minimum = task.usesExactDuration ? 1 : DayPlannerConstants.minimumBlockMinutes
            return DayPlanCandidate(
                key: task.id, minutes: max(minimum, min(task.sessionMinutes ?? .max, open)),
                load: loads[task.id], priority: task.priority?.rawValue ?? 9, rankClass: rankClass, limit: limit,
                dueDay: dueDay, limitIsUnreachable: unreachable)
        }
        return result.sorted(by: isOrdered)
    }

    /// Class, then the time of the deadline, then priority, then the due day (none last), then the key byte by byte.
    static func isOrdered(_ lhs: DayPlanCandidate, _ rhs: DayPlanCandidate) -> Bool {
        if lhs.rankClass != rhs.rankClass { return lhs.rankClass < rhs.rankClass }
        let lhsLimit = lhs.limit ?? .max, rhsLimit = rhs.limit ?? .max
        if lhsLimit != rhsLimit { return lhsLimit < rhsLimit }
        if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
        if lhs.dueDay != rhs.dueDay {
            guard let lhsDay = lhs.dueDay else { return false }
            guard let rhsDay = rhs.dueDay else { return true }
            return lhsDay < rhsDay
        }
        return lhs.key.utf8.lexicographicallyPrecedes(rhs.key.utf8)
    }
}
