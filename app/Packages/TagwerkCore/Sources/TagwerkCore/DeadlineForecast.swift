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
        /// IDs becoming due at this limit only. All minute totals and counts are cumulative.
        public let taskIDs: [TaskID]
        public let isOverdue: Bool
        /// Counts absent and nonpositive estimates even when the simulation is enabled.
        public let missingEstimateCount: Int
        public let known: Balance
        /// Known estimates plus the remaining default duration of each unestimated task.
        public let simulated: Balance?
    }

    /// Calendar integration
    /// - Read PlanningModel.dayPlansAndState(in:) from today through the last requested limit. Include
    ///   days off. Map each plan's capacityInput, blocks, links and unfinished recurring items into
    ///   DeadlineDayInput. Use the same calendar and observation time for the whole read.
    /// - Resolve event anchors with deadlineAnchors(for:taskID:) using the state's full links. DayPlan
    ///   links already exclude deadline events. Pass other calendar deadlines as checkpoints to see
    ///   the balance even where no task becomes due. Date-only limits include their entire day.
    /// - Include recurringTaskIDs for series absent from TaskItem. For each unfinished occurrence,
    ///   deduct work already covered in its session window before passing its remaining minutes.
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
                defaultTaskMinutes: Int? = nil) throws {
        let today = PlanDay(date: now, calendar: calendar)
        let snapshots = inputs.filter { $0.day >= today }.sorted { $0.day < $1.day }
        var expectedDay = today
        var recurring = recurringTaskIDs
        for input in snapshots {
            guard input.day >= expectedDay else { throw CoverageError.duplicateDay(input.day) }
            guard input.day == expectedDay else { throw CoverageError.missingDay(expectedDay) }
            expectedDay = input.day.adding(days: 1, calendar: calendar)
            recurring.formUnion(input.recurringMinutes.keys)
        }

        var seen = Set<TaskID>()
        var groups: [DueDate: [TaskItem]] = [:]
        for due in checkpoints { groups[due] = [] }
        for task in tasks where !task.isCompleted && task.recurrence == nil && !recurring.contains(task.id) {
            let epic = task.epic?.isEpic == true ? task.epic?.due : nil
            let anchor = earlierLimit(anchors[task.id], epic)
            guard let due = earlierLimit(task.due, anchor), seen.insert(task.id).inserted else { continue }
            groups[due, default: []].append(task)
        }
        guard groups.keys.allSatisfy({ PlanDay($0) < expectedDay }) else { throw CoverageError.missingDay(expectedDay) }

        let days = snapshots.map { $0.netCapacity(asOf: now, calendar: calendar) }
        self.days = days
        var timeline = Timeline(days: days)
        var totals = Totals(credited: workedMinutes.mapValues { max(0, $0) })
        var risks: [Risk] = []
        let fallback = defaultTaskMinutes.flatMap { $0 > 0 ? $0 : nil }
        let ordered = groups.map { due, tasks in
            let day = PlanDay(due)
            let cutoff = due.hour.map {
                day.elapsedMinutes(forWallMinutes: $0 * 60 + (due.minute ?? 0), calendar: calendar)
            } ?? day.dayLengthMinutes(in: calendar)
            return (due: due, day: day, cutoff: cutoff, tasks: tasks)
        }.sorted { lhs, rhs in
            if lhs.day != rhs.day { return lhs.day < rhs.day }
            // Clock times in a spring gap can resolve to the same instant as a later wall time.
            if lhs.cutoff != rhs.cutoff { return lhs.cutoff < rhs.cutoff }
            return lhs.due != rhs.due && earlierLimit(lhs.due, rhs.due) == lhs.due
        }
        for (due, day, cutoff, group) in ordered {
            let available = timeline.advance(to: day, cutoff: cutoff, calendar: calendar, totals: &totals)
            for task in group {
                totals.add(task, expected: expectedMinutes[task.id.key], fallback: fallback)
            }
            let overdue = day < today || (due.hasTime && due.startDate(in: calendar) < now)
            risks.append(Risk(deadline: due, taskIDs: group.map(\.id).sorted { $0.key < $1.key }, isOverdue: overdue,
                              missingEstimateCount: totals.missingCount, known: totals.balance(free: available),
                              simulated: fallback.map { _ in totals.balance(free: available, extra: totals.simulatedMinutes) }))
        }
        self.risks = risks
    }

    /// Advance once through the calendar. Inside a day only newly elapsed block minutes earn credit.
    private struct Timeline {
        let days: [DeadlineCapacity]
        var index = 0
        var minute = 0
        var freeBeforeDay = 0

        mutating func advance(to limit: PlanDay, cutoff: Int, calendar: Calendar, totals: inout Totals) -> Int {
            while index < days.count && days[index].day < limit {
                let capacity = days[index]
                totals.credit(capacity, from: minute, until: capacity.day.dayLengthMinutes(in: calendar))
                freeBeforeDay += capacity.freeMinutes
                index += 1
                minute = 0
            }
            guard index < days.count, days[index].day == limit else { return freeBeforeDay }
            let day = days[index]
            totals.credit(day, from: minute, until: cutoff)
            minute = cutoff
            return freeBeforeDay + day.freeMinutes(before: cutoff)
        }
    }

    private struct Totals {
        var credited: [TaskID: Int]
        var counted: [TaskID: (nominal: Int, corrected: Int, simulated: Int)] = [:]
        var nominal = 0
        var corrected = 0
        var missingCount = 0
        var simulatedMinutes = 0

        mutating func add(_ task: TaskItem, expected: Int?, fallback: Int?) {
            let estimate = max(0, task.estimateMinutes ?? 0)
            let historical = expected.flatMap { $0 > 0 ? $0 : nil } ?? estimate
            let adjusted = estimate > 0 ? historical : 0
            let simulated = estimate > 0 ? 0 : (fallback ?? 0)
            let prior = credited[task.id] ?? 0
            counted[task.id] = (estimate, adjusted, simulated)
            if estimate == 0 { missingCount += 1 }
            nominal += max(0, estimate - prior)
            corrected += max(0, adjusted - prior)
            simulatedMinutes += max(0, simulated - prior)
        }

        mutating func credit(_ day: DeadlineCapacity, from: Int, until: Int) {
            guard from < until else { return }
            for (id, blocks) in day.credits {
                let minutes = blocks.count(in: from..<until)
                let prior = credited[id] ?? 0
                credited[id] = prior + minutes
                // Future tasks use the credit when they first enter the totals. For overdue tasks
                // subtract only the part still outstanding in each scenario, never another task's work.
                guard let effort = counted[id] else { continue }
                nominal -= min(minutes, max(0, effort.nominal - prior))
                corrected -= min(minutes, max(0, effort.corrected - prior))
                simulatedMinutes -= min(minutes, max(0, effort.simulated - prior))
            }
        }

        func balance(free: Int, extra: Int = 0) -> Balance {
            Balance(freeMinutes: free, nominalOpenMinutes: nominal + extra, correctedOpenMinutes: corrected + extra)
        }
    }
}
