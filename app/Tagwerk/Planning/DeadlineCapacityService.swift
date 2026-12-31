import Foundation
import RemindersKit
import TagwerkCore

/// A read of an inclusive local-day interval, independent of the currently displayed planning page.
struct DeadlineCapacitySnapshot {
    struct Day: Identifiable {
        var id: PlanDay { capacity.day }
        let input: DeadlineDayInput
        let capacity: DeadlineCapacity
        let isDayOff: Bool
        let blockTaskIDs: Set<TaskID>
        let pendingBlockTaskIDs: Set<TaskID>
        let occurrences: [RecurringItem]
        var completedOccurrenceIDs: Set<TaskID> = []
    }

    let calendar: Calendar
    let asOf: Date
    let hasCalendarAccess: Bool
    let days: [Day]
    let tasks: [TaskItem]
    let assignments: [TaskID: PlanDay]
    let recurrenceRules: [TaskID: RecurrenceRule]
    var recurringTaskIDs: Set<TaskID> { Set(recurrenceRules.keys) }
    let events: [ImportantDeadline]
    let anchors: [TaskID: DueDate]
    let eventLinks: [String: TaskID]
    let workedMinutes: [TaskID: Int]
    let expectedMinutes: [String: Int]

    var today: PlanDay { PlanDay(date: asOf, calendar: calendar) }

    /// The estimate still needing a slot within this read. Untimed assignments are never a credit.
    func effort(for task: TaskItem) -> PlanningEffort {
        let blocked = days.reduce(workedMinutes[task.id] ?? 0) { $0 + $1.capacity.creditedMinutes(for: task.id) }
        return PlanningEffort(estimateMinutes: task.estimateMinutes.flatMap { $0 > 0 ? $0 : nil },
                              expectedMinutes: expectedMinutes[task.id.key], blockedMinutes: blocked)
    }

    func deadline(for task: TaskItem) -> DueDate? {
        let epic = task.epic?.isEpic == true ? task.epic?.due : nil
        return earlierLimit(task.due, earlierLimit(anchors[task.id], epic))
    }

    /// Date-only calendar limits cover the entire local day.
    func checkpoint(for event: ImportantDeadline) -> DueDate {
        event.time.map { DueDate(date: $0, includeTime: true, calendar: calendar) }
            ?? DueDate(year: event.day.year, month: event.day.month, day: event.day.day)
    }

    var calendarCheckpoints: [DueDate] { events.map(checkpoint(for:)) }

    /// Forecasts require consecutive days starting today. Select the tasks and checkpoints explicitly.
    func forecast(for selected: [TaskItem], checkpoints: [DueDate] = [], defaultTaskMinutes: Int? = nil) throws -> DeadlineForecast {
        try DeadlineForecast(days: days.map(\.input), asOf: asOf, calendar: calendar, tasks: selected,
                             anchors: anchors, checkpoints: checkpoints, recurringTaskIDs: recurringTaskIDs,
                             expectedMinutes: expectedMinutes, workedMinutes: workedMinutes, defaultTaskMinutes: defaultTaskMinutes,
                             recurrenceRules: recurrenceRules)
    }
}

/// Uses the same calendar pipeline as the day view. No navigation, reminder writes or route requests.
@MainActor
struct DeadlineCapacityService {
    let planning: PlanningModel
    var expectations: ([TaskItem], Date) -> [String: Int] = { _, _ in [:] }

    /// A project may supply its own estimates and items outside the personal task selection.
    /// Keep calendar links and recurring reservations global even for a project-only balance.
    func snapshot(in range: ClosedRange<PlanDay>, asOf observation: Date? = nil,
                  forecastTasks: [TaskItem]? = nil) async throws -> DeadlineCapacitySnapshot {
        let reminders = await planning.planningReminders()
        let now = observation ?? planning.now()
        let calendar = planning.calendar
        let today = PlanDay(date: now, calendar: calendar)
        var seen = Set<TaskID>()
        let open = planning.taskList.items.filter { !$0.isCompleted && seen.insert($0.id).inserted }
        var series = planning.recurringSeries(open: open, reminders: reminders)
        let known = Set(series.map(\.id))
        for task in open where !known.contains(task.id) {
            if let recurrence = task.recurrence {
                series.append(RecurringSeries(id: task.id, title: task.title, recurrence: recurrence))
            }
        }
        let rules = planning.recurrenceRules(for: series)
        let state = try calendarRead(in: range, series: series)
        let events = state.plans.flatMap(\.deadlines).filter(\.isEvent)
        let anchors = planning.deadlineAnchors(for: events) { state.eventLinks[$0] }
        let ordinaryStart = today.adding(days: -60, calendar: calendar)
        let windows = sessionStarts(plans: state.plans, series: series, today: today, calendar: calendar)
        let first = windows.values.compactMap { $0.values.min() }.min() ?? max(today, range.lowerBound)
        let history = workHistory(from: min(first, ordinaryStart).startDate(in: calendar), until: now)
        let selected = forecastTasks ?? open
        let worked = selected.reduce(into: [TaskID: Int]()) { result, task in
            let minutes = history.workedMinutes(for: task.id, since: ordinaryStart.startDate(in: calendar))
            if minutes > 0 { result[task.id] = minutes }
        }

        // A session can begin before the first requested day. Include that prefix only in the
        // core calculation. The adapter deducts elapsed work, never future blocks.
        let prefix = max(first, today)
        var plans: [DayPlan] = []
        if prefix < range.lowerBound {
            let before = prefix...range.lowerBound.adding(days: -1, calendar: calendar)
            plans = try calendarRead(in: before, series: series, withDeadlines: false).plans
        }
        plans += state.plans
        let inputs = plans.map { plan in
            var remaining = Dictionary(uniqueKeysWithValues: plan.recurringOccurrenceIDs.map { ($0, 0) })
            if range.contains(plan.day), plan.day >= today {
                for item in plan.recurring where !item.isDone {
                    let start = windows[item.taskID]?[plan.day] ?? plan.day
                    let worked = history.workedMinutes(for: item.taskID, since: start.startDate(in: calendar))
                    remaining[item.taskID] = max(0, item.minutes - worked)
                }
            }
            return DeadlineDayInput(day: plan.day, capacityInput: planning.localCapacityInput(plan), calendar: calendar,
                                    blocks: plan.blocks, links: plan.links, recurringMinutes: remaining)
        }
        let capacities = try DeadlineForecast.dailyCapacities(inputs, asOf: now, calendar: calendar, recurrenceRules: rules)
        var days: [DeadlineCapacitySnapshot.Day] = []
        for index in plans.indices where range.contains(plans[index].day) {
            let plan = plans[index]
            let capacity = capacities[index]
            let occurrences = plan.recurring.filter { !$0.isDone && plan.day >= today }.map { item in
                RecurringItem(taskID: item.taskID, title: item.title, minutes: capacity.recurringByTask[item.taskID] ?? 0)
            }
            let blockIDs = plan.blocks.filter { $0.end > now }.compactMap { plan.links[$0.id] }
            days.append(.init(input: inputs[index], capacity: capacity, isDayOff: plan.capacity.isDayOff,
                              blockTaskIDs: Set(plan.links.values), pendingBlockTaskIDs: Set(blockIDs), occurrences: occurrences,
                              completedOccurrenceIDs: Set(plan.recurring.filter(\.isDone).map(\.taskID))))
        }
        let allDays = PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)
        return DeadlineCapacitySnapshot(calendar: calendar, asOf: now, hasCalendarAccess: planning.calendarStore.calendarAccessState == .fullAccess,
                                        days: days, tasks: selected, assignments: planning.planStore.assignments(in: allDays),
                                        recurrenceRules: rules, events: events, anchors: anchors,
                                        eventLinks: state.eventLinks, workedMinutes: worked,
                                        expectedMinutes: planning.settings.effortHistoryInPlanning ? expectations(selected, now) : [:])
    }

    /// Keep each calendar query within one year while preserving every day of long project horizons.
    /// Recurrence sessions and cumulative credits run across the joined plans, including year boundaries.
    private func calendarRead(in range: ClosedRange<PlanDay>, series: [RecurringSeries], withDeadlines: Bool = true) throws
        -> (plans: [DayPlan], eventLinks: [String: TaskID]) {
        var plans: [DayPlan] = []
        var links: [String: TaskID] = [:]
        var start = range.lowerBound
        while start <= range.upperBound {
            try Task.checkCancellation()
            let end = min(range.upperBound, PlanDay(year: start.year, month: 12, day: 31))
            let state = planning.resolvedDayPlans(in: start...end, series: series, withDeadlines: withDeadlines)
            plans += state.plans
            for key in state.deadlineEventIDs {
                if let id = state.links[key] { links[key] = id }
            }
            if end == range.upperBound { break }
            start = end.adding(days: 1, calendar: planning.calendar)
        }
        return (plans, links)
    }

    /// Treat explicit links as evidence of elapsed work. Matching a title alone in the past is ambiguous.
    private func workHistory(from start: Date, until now: Date) -> DeadlineWorkHistory {
        let raw = planning.readEvents(in: DateInterval(start: start, end: now), hypothetical: [])
        let marked = planning.deadlineMarks.markedIDs(in: raw)
        let (events, _) = planning.markedEvents(raw, keeping: marked, recordsMerges: false)
        let deadlines = planning.deadlineIDs(in: events, marked: marked)
        let links = resolveLinks(events: events, tasks: [], manual: planning.blocks.links.manualLinks())
            .filter { !deadlines.contains($0.eventID) }
        let ids = Dictionary(links.map { ($0.eventID, $0.taskID) }, uniquingKeysWith: { first, _ in first })
        return DeadlineWorkHistory(from: start, until: now, blocks: events, links: ids)
    }

    private func sessionStarts(plans: [DayPlan], series: [RecurringSeries], today: PlanDay,
                               calendar: Calendar) -> [TaskID: [PlanDay: PlanDay]] {
        var targets: [TaskID: Set<PlanDay>] = [:]
        for plan in plans where plan.day >= today {
            for item in plan.recurring where !item.isDone { targets[item.taskID, default: []].insert(plan.day) }
        }
        var result: [TaskID: [PlanDay: PlanDay]] = [:]
        for item in series {
            guard let days = targets[item.id] else { continue }
            result[item.id] = deadlineSessionStarts(for: item.recurrence, days: days, calendar: calendar)
        }
        return result
    }
}
