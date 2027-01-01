import Foundation

/// A cumulative capacity check, independent of task ranking and slot placement. A shortfall identifies
/// work that cannot fit. A zero shortfall does not guarantee a schedule, especially with missing estimates,
/// earliest start dates, dependencies or fragmented time.
public struct DeadlineForecast: Sendable {
    public let days: [DeadlineCapacity]
    /// One row per distinct effective deadline or requested checkpoint, oldest first.
    public let risks: [Risk]

    public enum CoverageError: Error, Equatable {
        case missingDay(PlanDay)
        case duplicateDay(PlanDay)
    }

    public enum CalculationError: Error, Equatable {
        case minuteOverflow
    }

    /// The two scenarios use the same usable blocks and past work. Historical correction applies to
    /// the total estimate before subtracting those minutes.
    public struct Balance: Sendable, Equatable {
        public let freeMinutes: Int
        public let nominalOpenMinutes: Int
        public let correctedOpenMinutes: Int
        public var nominalShortfallMinutes: Int { max(0, nominalOpenMinutes - freeMinutes) }
        public var correctedShortfallMinutes: Int { max(0, correctedOpenMinutes - freeMinutes) }
    }

    public struct Risk: Sendable, Equatable {
        public let deadline: DueDate
        /// One-off tasks entering cumulative demand at this limit.
        public let taskIDs: [TaskID]
        /// Selected series reserving capacity at this limit, excluded from one-off demand.
        public let occurrenceIDs: [TaskID]
        public let isOverdue: Bool
        /// Counts absent and nonpositive estimates even when the simulation is enabled.
        public let missingEstimateCount: Int
        public let known: Balance
        /// Known estimates plus the remaining default duration of each unestimated task.
        public let simulated: Balance?
    }

    /// Calendar integration
    /// - Read PlanningModel.dayPlansAndState(in:) from today through the last requested limit. Include
    ///   days off. Map each plan's capacityInput, blocks, links and recurring items into
    ///   DeadlineDayInput. Use the same calendar and observation time for the whole read.
    /// - Resolve event anchors with deadlineAnchors(for:taskID:) using the state's full links. DayPlan
    ///   links already exclude deadline events. Pass other calendar deadlines as checkpoints to see
    ///   the balance even where no task becomes due. Date-only limits include their entire day.
    /// - Pass PlanningModel.recurrenceRules for the same read. Explicit rules take precedence over
    ///   TaskItem.recurrence. Without a readable rule, only same-day blocks count. For each occurrence
    ///   pass the minutes remaining after work before now, including zero for completed or waived days.
    ///   Use occurrences(of:in:calendar:) with PlanningModel.recurrences to fill zero entries omitted
    ///   by DayPlan.recurring. Leave non-occurrence days out of the recurringMinutes dictionary.
    ///   The forecast assigns usable future blocks to the next supplied occurrence in its session window.
    ///   Do not also deduct those blocks in the calendar adapter.
    /// - Supply recurringDueDates for series outside the task selection. Their clock times still
    ///   constrain the calendar, while only selected series add their own timed checkpoints.
    /// - Supply EffortTracker.expectedMinutes(for:) keyed by TaskID.key. Empty history keeps the exact
    ///   estimate. workedMinutes covers work before now only. Do not pass blockedMinutesByTask, which
    ///   also contains future blocks. Each row credits only blocks usable by that point, including
    ///   work scheduled after an earlier missed deadline.
    /// - Pass defaultTaskMinutes only for an explicit simulation. Show missingEstimateCount alongside
    ///   either balance and surface daily recurring overflow separately.
    ///
    /// The caller selects the tasks and horizon. Missing calendar days are an error, never implicit days
    /// off. Overdue work needs no historical calendar read and has no remaining time at its own deadline.
    public init(days inputs: [DeadlineDayInput], asOf now: Date, calendar: Calendar, tasks: [TaskItem] = [],
                anchors: [TaskID: DueDate] = [:], checkpoints: [DueDate] = [], recurringTaskIDs: Set<TaskID> = [],
                expectedMinutes: [String: Int] = [:], workedMinutes: [TaskID: Int] = [:],
                defaultTaskMinutes: Int? = nil, recurrenceRules: [TaskID: RecurrenceRule] = [:],
                recurringDueDates: [TaskID: DueDate] = [:]) throws {
        let today = PlanDay(date: now, calendar: calendar)
        let snapshots = inputs.filter { $0.day >= today }.sorted { $0.day < $1.day }
        var expectedDay = today
        var rules = recurrenceRules
        for task in tasks where rules[task.id] == nil {
            if let recurrence = task.recurrence { rules[task.id] = recurrence.rule }
        }
        var recurring = recurringTaskIDs.union(rules.keys)
        for input in snapshots {
            guard input.day >= expectedDay else { throw CoverageError.duplicateDay(input.day) }
            guard input.day == expectedDay else { throw CoverageError.missingDay(expectedDay) }
            expectedDay = input.day.adding(days: 1, calendar: calendar)
            recurring.formUnion(input.recurringMinutes.keys)
        }

        var seen = Set<TaskID>()
        var groups: [DueDate: DeadlineGroup] = [:]
        for due in checkpoints { groups[due] = DeadlineGroup() }
        var seriesDates = recurringDueDates
        var selectedSeries = Set<TaskID>()
        for task in tasks where !task.isCompleted {
            if recurring.contains(task.id) {
                selectedSeries.insert(task.id)
                if seriesDates[task.id] == nil { seriesDates[task.id] = task.due }
                continue
            }
            let epic = task.epic?.isEpic == true ? task.epic?.due : nil
            let anchor = earlierLimit(anchors[task.id], epic)
            guard let due = earlierLimit(task.due, anchor), seen.insert(task.id).inserted else { continue }
            groups[due, default: DeadlineGroup()].tasks.append(task)
        }
        guard groups.keys.allSatisfy({ PlanDay($0) < expectedDay }) else { throw CoverageError.missingDay(expectedDay) }

        let days = try Self.capacities(snapshots, rules: rules, now: now, calendar: calendar)
        self.days = days
        var timeline = Timeline(days: days)
        // A series keeps its wall-clock time across occurrences, including daylight-saving changes.
        // Use the occurrence's remaining effort, never the estimate of the series as a second task.
        for capacity in days {
            let day = capacity.day
            for (id, effort) in capacity.recurringBeforeBlocks where effort > 0 {
                guard let date = seriesDates[id], let hour = date.hour else { continue }
                let wall = hour * 60 + (date.minute ?? 0)
                timeline.recurringCutoffs[day, default: [:]][id] = day.elapsedMinutes(forWallMinutes: wall, calendar: calendar)
                if selectedSeries.contains(id) {
                    let due = DueDate(year: day.year, month: day.month, day: day.day, hour: hour, minute: date.minute)
                    groups[due, default: DeadlineGroup()].occurrenceIDs.append(id)
                }
            }
        }
        var totals = Totals(credited: workedMinutes.mapValues { max(0, $0) })
        var risks: [Risk] = []
        let fallback = defaultTaskMinutes.flatMap { $0 > 0 ? $0 : nil }
        let ordered = groups.map { due, group in
            let day = PlanDay(due)
            let cutoff = due.hour.map {
                day.elapsedMinutes(forWallMinutes: $0 * 60 + (due.minute ?? 0), calendar: calendar)
            } ?? day.dayLengthMinutes(in: calendar)
            return (due: due, day: day, cutoff: cutoff, group: group)
        }.sorted { lhs, rhs in
            if lhs.day != rhs.day { return lhs.day < rhs.day }
            // Clock times in a spring gap can resolve to the same instant as a later wall time.
            if lhs.cutoff != rhs.cutoff { return lhs.cutoff < rhs.cutoff }
            return lhs.due != rhs.due && earlierLimit(lhs.due, rhs.due) == lhs.due
        }
        for (due, day, cutoff, group) in ordered {
            let available = try timeline.advance(to: day, cutoff: cutoff, calendar: calendar, totals: &totals)
            for task in group.tasks {
                try totals.add(task, expected: expectedMinutes[task.id.key], fallback: fallback)
            }
            let overdue = day < today || (due.hasTime && due.startDate(in: calendar) < now)
            let simulated = try fallback.map { _ in try totals.balance(free: available, extra: totals.simulatedMinutes) }
            risks.append(Risk(deadline: due, taskIDs: group.tasks.map(\.id).sorted { $0.key < $1.key },
                              occurrenceIDs: group.occurrenceIDs.sorted { $0.key < $1.key }, isOverdue: overdue,
                              missingEstimateCount: totals.missingCount, known: try totals.balance(free: available),
                              simulated: simulated))
        }
        self.risks = risks
    }

    private struct DeadlineGroup {
        var tasks: [TaskItem] = []
        var occurrenceIDs: [TaskID] = []
    }

    /// Compute an arbitrary contiguous interval without a cumulative forecast. Include any earlier
    /// future days in the first occurrence's session when their preparation should count.
    public static func dailyCapacities(_ inputs: [DeadlineDayInput], asOf now: Date, calendar: Calendar,
                                       recurrenceRules: [TaskID: RecurrenceRule]) throws -> [DeadlineCapacity] {
        let ordered = inputs.sorted { $0.day < $1.day }
        for (previous, next) in zip(ordered, ordered.dropFirst()) {
            try Task.checkCancellation()
            let expected = previous.day.adding(days: 1, calendar: calendar)
            guard next.day != previous.day else { throw CoverageError.duplicateDay(next.day) }
            guard next.day == expected else { throw CoverageError.missingDay(expected) }
        }
        return try capacities(ordered, rules: recurrenceRules, now: now, calendar: calendar)
    }

    /// Close each session at its occurrence, even if adjacent session windows overlap. A block can
    /// reduce one reservation only. Same-day credit is handled by the single-day capacity calculation.
    private static func capacities(_ inputs: [DeadlineDayInput], rules: [TaskID: RecurrenceRule],
                                   now: Date, calendar: Calendar) throws -> [DeadlineCapacity] {
        var pending: [TaskID: [(day: PlanDay, minutes: Int)]] = [:]
        return try inputs.map { input in
            try Task.checkCancellation()
            var adjusted = input
            for (id, minutes) in input.recurringMinutes {
                guard let blocks = pending.removeValue(forKey: id), let rule = rules[id],
                      let start = sessionWindowStart(for: rule, today: input.day, calendar: calendar) else { continue }
                var remaining = max(0, minutes)
                for block in blocks where block.day >= start {
                    remaining = max(0, remaining - block.minutes)
                }
                adjusted.recurringMinutes[id] = remaining
            }
            let capacity = adjusted.netCapacity(asOf: now, calendar: calendar)
            guard capacity.recurringTotal <= Int.max else { throw CalculationError.minuteOverflow }
            for (id, blocks) in capacity.credits where rules[id] != nil && input.recurringMinutes[id] == nil {
                pending[id, default: []].append((input.day, blocks.count))
            }
            return capacity
        }
    }

    private static func sum(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (result, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else { throw CalculationError.minuteOverflow }
        return result
    }

    /// Advance once through the calendar. Inside a day only newly elapsed block minutes earn credit.
    private struct Timeline {
        let days: [DeadlineCapacity]
        var recurringCutoffs: [PlanDay: [TaskID: Int]] = [:]
        var index = 0
        var minute = 0
        var freeBeforeDay = 0

        mutating func advance(to limit: PlanDay, cutoff: Int, calendar: Calendar, totals: inout Totals) throws -> Int {
            while index < days.count && days[index].day < limit {
                let capacity = days[index]
                try totals.credit(capacity, from: minute, until: capacity.day.dayLengthMinutes(in: calendar))
                freeBeforeDay = try sum(freeBeforeDay, capacity.freeMinutes)
                index += 1
                minute = 0
            }
            guard index < days.count, days[index].day == limit else { return freeBeforeDay }
            let day = days[index]
            try totals.credit(day, from: minute, until: cutoff)
            minute = cutoff
            var reserved = 0
            for (id, due) in recurringCutoffs[limit] ?? [:] where due <= cutoff {
                let effort = day.recurringBeforeBlocks[id] ?? 0
                let covered = day.creditedMinutes(for: id, before: cutoff)
                reserved = try sum(reserved, max(0, effort - covered))
            }
            return try sum(freeBeforeDay, day.freeMinutes(before: cutoff, recurringDueMinutes: reserved))
        }
    }

    private struct Totals {
        var credited: [TaskID: Int]
        var counted: [TaskID: (nominal: Int, corrected: Int, simulated: Int)] = [:]
        var nominal = 0
        var corrected = 0
        var missingCount = 0
        var simulatedMinutes = 0

        mutating func add(_ task: TaskItem, expected: Int?, fallback: Int?) throws {
            let estimate = max(0, task.estimateMinutes ?? 0)
            let historical = expected.flatMap { $0 > 0 ? $0 : nil } ?? estimate
            let adjusted = estimate > 0 ? historical : 0
            let simulated = estimate > 0 ? 0 : (fallback ?? 0)
            let prior = credited[task.id] ?? 0
            counted[task.id] = (estimate, adjusted, simulated)
            if estimate == 0 { missingCount += 1 }
            nominal = try sum(nominal, max(0, estimate - prior))
            corrected = try sum(corrected, max(0, adjusted - prior))
            simulatedMinutes = try sum(simulatedMinutes, max(0, simulated - prior))
        }

        mutating func credit(_ day: DeadlineCapacity, from: Int, until: Int) throws {
            guard from < until else { return }
            for (id, blocks) in day.credits {
                let minutes = blocks.count(in: from..<until)
                let prior = credited[id] ?? 0
                credited[id] = try sum(prior, minutes)
                // Future tasks use the credit when they first enter the totals. For overdue tasks
                // subtract only the part still outstanding in each scenario, never another task's work.
                guard let effort = counted[id] else { continue }
                nominal -= min(minutes, max(0, effort.nominal - prior))
                corrected -= min(minutes, max(0, effort.corrected - prior))
                simulatedMinutes -= min(minutes, max(0, effort.simulated - prior))
            }
        }

        func balance(free: Int, extra: Int = 0) throws -> Balance {
            // A timed occurrence may exceed the entire prefix. Show the excess as open work
            // at this limit without carrying it into later limits as another task.
            let additional = try sum(extra, max(0, -free))
            return Balance(freeMinutes: max(0, free), nominalOpenMinutes: try sum(nominal, additional),
                           correctedOpenMinutes: try sum(corrected, additional))
        }
    }
}
