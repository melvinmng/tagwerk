import Foundation
import RemindersKit
import SwiftData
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

    /// Occurrences from the same calendar read, before projection to date-only deadlines.
    var deadlineOccurrences: [CalendarEvent] = []
    var studyBlocks: [CalendarEvent] = []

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
                  forecastTasks: [TaskItem]? = nil, includeStudyEvents: Bool = false) async throws -> DeadlineCapacitySnapshot {
        try Task.checkCancellation()
        let reminders = await planning.planningReminders().filter { !$0.isCompleted }
        try Task.checkCancellation()
        let now = observation ?? planning.now()
        let calendar = planning.calendar
        let today = PlanDay(date: now, calendar: calendar)
        let records = Dictionary(reminders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<TaskID>()
        let open = planning.taskList.items.compactMap { task -> TaskItem? in
            guard !task.isCompleted, seen.insert(task.id).inserted else { return nil }
            guard task.id.source == .reminders else { return task }
            return currentReminder(records[task.id.rawValue], for: task)
        }
        let series = planning.recurringSeries(open: open, reminders: reminders)
        let rules = planning.recurrenceRules(for: series)
        let state = try await calendarRead(in: range, series: series, openTasks: open, yieldBetweenYears: includeStudyEvents)
        let events = state.plans.flatMap(\.deadlines).filter(\.isEvent)
        let anchors = planning.deadlineAnchors(for: events) { state.eventLinks[$0] }
        let ordinaryStart = today.adding(days: -60, calendar: calendar)
        let previous = try previousOccurrences(for: series)
        let windows = sessionStarts(plans: state.plans, series: series, previous: previous, today: today, calendar: calendar)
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
        var plans = state.plans
        if prefix < range.lowerBound {
            let before = prefix...range.lowerBound.adding(days: -1, calendar: calendar)
            let earlier = try await calendarRead(in: before, series: series, openTasks: open, withDeadlines: false)
            plans = earlier.plans + plans
        }
        let closed = Dictionary(grouping: previous, by: \.value)
        var inputs: [DeadlineDayInput] = []
        inputs.reserveCapacity(plans.count)
        for plan in plans {
            if includeStudyEvents, let previous = inputs.last, previous.day.year != plan.day.year { await Task.yield() }
            try Task.checkCancellation()
            var remaining = Dictionary(uniqueKeysWithValues: plan.recurringOccurrenceIDs.map { ($0, 0) })
            // An early completion also closes the session for blocks still ahead of the observation time.
            for (id, _) in closed[plan.day] ?? [] { remaining[id] = 0 }
            if range.contains(plan.day), plan.day >= today {
                for item in plan.recurring where !item.isDone {
                    let start = windows[item.taskID]?[plan.day] ?? plan.day
                    let worked = history.workedMinutes(for: item.taskID, since: start.startDate(in: calendar))
                    remaining[item.taskID] = max(0, item.minutes - worked)
                }
            }
            inputs.append(DeadlineDayInput(day: plan.day, capacityInput: planning.localCapacityInput(plan), calendar: calendar,
                                           blocks: plan.blocks, links: plan.links, recurringMinutes: remaining))
        }
        let capacities: [DeadlineCapacity]
        if includeStudyEvents {
            capacities = try await Self.studyCapacities(inputs, now: now, calendar: calendar, rules: rules)
        } else {
            capacities = try DeadlineForecast.dailyCapacities(inputs, asOf: now, calendar: calendar, recurrenceRules: rules)
        }
        var days: [DeadlineCapacitySnapshot.Day] = []
        for index in plans.indices where range.contains(plans[index].day) {
            try Task.checkCancellation()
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
        let access = planning.calendarStore.calendarAccessState == .fullAccess
        var exams: [CalendarEvent] = []
        var study: [CalendarEvent] = []
        if includeStudyEvents, access, planning.settings.studyGoalsModuleEnabled {
            var seen = Set<String>()
            for plan in state.plans {
                for event in plan.events where !event.isCancelled && seen.insert(event.id).inserted {
                    if StudyBlock.key(of: event) != nil { study.append(event) }
                    else if state.deadlineEventIDs.contains(event.id) { exams.append(event) }
                }
            }
        }
        return DeadlineCapacitySnapshot(calendar: calendar, asOf: now, hasCalendarAccess: access,
                                        days: days, tasks: selected, assignments: planning.planStore.assignments(in: allDays),
                                        recurrenceRules: rules, events: events, anchors: anchors,
                                        eventLinks: state.eventLinks, workedMinutes: worked,
                                        expectedMinutes: planning.settings.effortHistoryInPlanning ? expectations(selected, now) : [:],
                                        deadlineOccurrences: exams, studyBlocks: study)
    }

    /// Run the cross-year pass on the immutable inputs without holding the main actor.
    private nonisolated static func studyCapacities(_ inputs: [DeadlineDayInput], now: Date, calendar: Calendar,
                                                    rules: [TaskID: RecurrenceRule]) async throws -> [DeadlineCapacity] {
        try DeadlineForecast.dailyCapacities(inputs, asOf: now, calendar: calendar, recurrenceRules: rules)
    }

    /// Keep each calendar query within one year while preserving every day of long project horizons.
    /// Recurrence sessions and cumulative credits run across the joined plans, including year boundaries.
    private func calendarRead(in range: ClosedRange<PlanDay>, series: [RecurringSeries], openTasks: [TaskItem],
                              withDeadlines: Bool = true, yieldBetweenYears: Bool = false) async throws
        -> (plans: [DayPlan], eventLinks: [String: TaskID], deadlineEventIDs: Set<String>) {
        var plans: [DayPlan] = []
        var links: [String: TaskID] = [:]
        var deadlineIDs = Set<String>()
        var start = range.lowerBound
        while start <= range.upperBound {
            try Task.checkCancellation()
            let end = min(range.upperBound, PlanDay(year: start.year, month: 12, day: 31))
            let state = planning.resolvedDayPlans(in: start...end, series: series, withDeadlines: withDeadlines, openTasks: openTasks)
            plans += state.plans
            deadlineIDs.formUnion(state.deadlineEventIDs)
            for key in state.deadlineEventIDs {
                if let id = state.links[key] { links[key] = id }
            }
            if end == range.upperBound { break }
            let next = end.adding(days: 1, calendar: planning.calendar)
            guard next > end else { throw DeadlineForecast.CoverageError.missingDay(end) }
            start = next
            // Let the study screen cancel or replace its request before starting another year.
            if yieldBetweenYears { await Task.yield() }
        }
        return (plans, links, deadlineIDs)
    }

    /// The task list supplies visibility and the local estimate. Only a live record in the same
    /// selected list can supply reminder fields. A moved task needs a fresh list entry first.
    func currentReminder(_ record: ReminderRecord?, for task: TaskItem) -> TaskItem? {
        guard planning.reminderStore.accessState == .fullAccess,
              let record, record.id == task.id.rawValue, !record.isCompleted,
              record.listID == task.container.id, record.listID != planning.settings.shoppingListID,
              planning.settings.selectedReminderListIDs?.contains(record.listID) ?? true else { return nil }
        let list = ListInfo(id: record.listID, title: task.container.name, colorHex: task.container.colorHex, kind: .other)
        var current = ReminderMapping.taskItem(record, list: list)
        current.estimateMinutes = task.estimateMinutes
        current.editableFields = task.editableFields
        return current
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

    /// Completing a local task advances its stored start. Read the actual due days, so a first
    /// occurrence still credits preparation and undo immediately removes the boundary.
    private func previousOccurrences(for series: [RecurringSeries]) throws -> [TaskID: PlanDay] {
        let starts = Dictionary(uniqueKeysWithValues: series.filter { $0.id.source == .local }.map { ($0.id, $0.recurrence.start) })
        let ids = starts.keys.compactMap { UUID(uuidString: $0.rawValue) }
        guard !ids.isEmpty else { return [:] }
        let descriptor = FetchDescriptor<LocalOccurrenceCompletion>(predicate: #Predicate { ids.contains($0.taskID) })
        var previous: [TaskID: PlanDay] = [:]
        for completion in try planning.marks.modelContext.fetch(descriptor) {
            let id = TaskID(source: .local, rawValue: completion.taskID.uuidString)
            let day = PlanDay(completion.previousDue)
            guard let start = starts[id], day < start else { continue }
            previous[id] = max(previous[id] ?? day, day)
        }
        return previous
    }

    private func sessionStarts(plans: [DayPlan], series: [RecurringSeries], previous: [TaskID: PlanDay], today: PlanDay,
                               calendar: Calendar) -> [TaskID: [PlanDay: PlanDay]] {
        var targets: [TaskID: Set<PlanDay>] = [:]
        for plan in plans where plan.day >= today {
            for item in plan.recurring where !item.isDone { targets[item.taskID, default: []].insert(plan.day) }
        }
        var result: [TaskID: [PlanDay: PlanDay]] = [:]
        for item in series {
            guard let days = targets[item.id] else { continue }
            result[item.id] = deadlineSessionStarts(for: item.recurrence, days: days, calendar: calendar,
                                                    previousOccurrence: previous[item.id])
        }
        return result
    }
}
