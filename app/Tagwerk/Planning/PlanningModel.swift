import Foundation
import Observation
import RemindersKit
import TagwerkCore

extension PlanScope {
    var title: String {
        switch self {
        case .day: String(localized: "Tag")
        case .week: String(localized: "Woche")
        case .month: String(localized: "Monat")
        }
    }
}

/// Effort a repeating task (recurring reminder or local task) reserves on one day.
struct RecurringItem: Hashable, Identifiable {
    var id: String { taskID.key }
    let taskID: TaskID
    let title: String
    let minutes: Int
    /// Completed in Tagwerk on this day: the effort no longer reserves time.
    var isDone = false
}

/// One row of the day timeline, in time order.
enum TimelineRow: Identifiable, Equatable {
    case event(CalendarEvent)
    case block(CalendarEvent, TaskID)
    case lunch(startMinutes: Int, minutes: Int)
    /// A free stretch to drop tasks into (list mode, design §13.4 C2).
    case gap(Range<Int>)
    /// The way to the event that follows (#168).
    case travel(TravelSegment)

    var id: String {
        switch self {
        case .event(let event), .block(let event, _): event.id
        case .lunch: "lunch"
        case .gap(let range): "gap-\(range.lowerBound)"
        case .travel(let segment): "travel-\(segment.id)"
        }
    }

    var label: String {
        switch self {
        case .event(let event), .block(let event, _): event.title
        case .lunch: String(localized: "Mittagspause")
        case .gap: String(localized: "frei")
        case .travel: String(localized: "Fahrzeit")
        }
    }
}

/// Everything one day shows in the planning views.
struct DayPlan: Identifiable, Equatable {
    var id: PlanDay { day }
    let day: PlanDay
    let capacity: DayCapacity
    /// What `capacity` was computed from, to answer "what if" questions with `freedMinutes`.
    let capacityInput: CapacityInput
    let deadlines: [ImportantDeadline]
    /// Events of the day that are not linked to a task.
    let events: [CalendarEvent]
    /// Events linked to a task (own blocks and recognised or manual links).
    let blocks: [CalendarEvent]
    /// Tasks planned for this day (day assignment).
    let assigned: [TaskItem]
    /// Today only: open tasks due today (recurring ones too) that are not planned for today and have no block
    /// today ("Heute offen, nicht zugeordnet"); non-recurring ones count as load (design §13.9).
    let openToday: [TaskItem]
    /// Event ID → task for `blocks`.
    let links: [String: TaskID]
    /// Assigned tasks whose planned day lies after their due date.
    let isPastDue: Set<TaskID>
    /// Recurring effort reserved on this day.
    let recurring: [RecurringItem]
    /// The day as the AI planner sees it, built from the same numbers as `capacity` (design §8.2).
    var planInput: PlanInputDay? = nil
    /// Open AI suggestions for this day (blue, dashed; mockup a).
    var suggestions: [PlanSuggestion] = []
    /// The day lies before today.
    let isPast: Bool
    /// Travel time before events with a place, in time order (#168).
    var travel: [TravelSegment] = []
    /// A calendar name only for rows that would otherwise appear identical.
    var copySources: [String: String] = [:]
}

/// Planning changes made in the task editor; applied together with "Sichern" (design §13.4 C4, §13.8 G4).
struct PlannedEdit: Equatable {
    struct Block: Equatable, Identifiable {
        var id: String { event.id }
        let event: CalendarEvent
        var start: Date
        var minutes: Int
        var isDeleted = false
    }

    struct NewBlock: Equatable, Identifiable {
        let id = UUID()
        var start: Date
        var minutes: Int
    }

    var day: PlanDay?
    /// Moving to another day moves future blocks along (otherwise they are deleted).
    var moveBlocks = true
    var blocks: [Block]
    var newBlocks: [NewBlock] = []
    /// Recurring reminders only: effort in minutes and whether it applies from this day on.
    var recurringMinutes: Int?
    var recurringForAll = false
    let originalDay: PlanDay?
    let originalRecurringMinutes: Int?
}

/// Moving a task with future time blocks needs a decision: move the blocks along or delete them.
struct PendingBlockDecision: Equatable {
    let taskID: TaskID
    let day: PlanDay
}

/// State of the planning tab: capacity, deadlines, assignments and blocks for day, week or month.
@MainActor
@Observable
final class PlanningModel {
    var scope: PlanScope = .day
    var anchor: PlanDay
    /// Bumped by "Heute" and by a return after `NowMarker.realignAfter`; the day views align to "now" when it changes.
    private(set) var nowAlignmentToken = 0
    /// Bumped whenever the model finishes a reload or rejects a write, clearing pending grid commits.
    private(set) var pendingClearToken = 0
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var reloadPending = false
    @ObservationIgnored private var remindersInvalidated = false
    @ObservationIgnored var previewAccess: PageAccess?
    /// Bumped when a day is opened by a jump (date picker, month, "Zeigen"), never by paging.
    private(set) var dayOpeningToken = 0
    /// The day a jump opened, until its day view took it over to scroll to the first entry (`openingHandled()`).
    /// Paging, "Heute" and a jump to today clear it.
    private(set) var pendingOpeningDay: PlanDay?
    /// When the plan tab went out of sight (another tab or the background); the first one counts until it returns.
    @ObservationIgnored private var hiddenSince: Date?
    /// The planned days that the reload dropped together with completed tasks, oldest first. Only kept in memory for "Rückgängig":
    /// it serves the undo of a completion, it is no history of the plan.
    @ObservationIgnored private var droppedAssignments: [(id: TaskID, day: PlanDay, at: Date)] = []
    private static let droppedAssignmentLimit = 50
    /// How long after the completion a reopening still puts the planned day back.
    private static let droppedAssignmentLifetime: TimeInterval = 3600
    /// The cognitive-load ratings the reload dropped together with completed tasks; like `droppedAssignments`, for "Rückgängig" only.
    @ObservationIgnored private var droppedLoads: [TaskID: (value: StoredTaskLoad, at: Date)] = [:]
    private(set) var days: [DayPlan] = []
    /// Plans of the neighbouring days (day scope) or weeks (week scope) for the page previews while swiping. They
    /// carry no AI suggestions; see `loadNeighbours()`.
    var neighbourPlans: [PlanDay: DayPlan] = [:]
    /// The day-relative state the day page shows besides its plan (day scope only), for the plans of `neighbourPlans`.
    var neighbourExtras: [PlanDay: DayPageExtras] = [:]
    @ObservationIgnored var neighbourLoad: Task<Void, Never>?
    @ObservationIgnored var travelTimeRefresh: Task<Void, Never>?
    /// The app turns this on; tests leave it off, so no background load (neighbour plans, travel times) outlives a
    /// test's store.
    @ObservationIgnored var runsBackgroundLoads = false
    /// Travel times for the trips before events with a place; `nil` in tests that do not need them.
    let travelTimes: TravelTimeService?
    /// Tasks that are the open focus of today (phase 7); set by `RoutinesModel`. The day view puts a star on them.
    var focusTaskIDs: Set<TaskID> = []
    private(set) var unplanned: [TaskItem] = []
    /// Open tasks planned before today or due before today without a planned day; not counted as load until
    /// they are moved to a day (design §13.9).
    private(set) var overdue: [TaskItem] = []
    /// Due follow-ups of waiting tasks that would not stand on today's page otherwise (no due day up to today, not planned from
    /// today on, no time block today); section "Nachfassen" of the day page. They count towards the load only once committed.
    private(set) var followUps: [TaskItem] = []
    /// Number of resting waiting tasks ("n wartende Aufgaben ruhen") and the nearest follow-up day among them.
    private(set) var dormantCount = 0
    private(set) var nextFollowUpDay: PlanDay?
    /// Important deadlines from the anchor day over the next 14 days (deadline card of the day view).
    private(set) var upcomingDeadlines: [ImportantDeadline] = []
    /// Tasks with a repetition: reminders with a rule and local tasks (for "Aufwand ändern …" and ↻).
    private(set) var recurringTaskIDs: Set<TaskID> = []
    private var resolvedLinks: [String: ResolvedLink] = [:]
    private(set) var pendingBlockDecision: PendingBlockDecision?
    private(set) var lastError: String?

    let taskList: TaskListModel
    private let calendarStore: CalendarStore
    private let reminderStore: ReminderStore
    let planStore: PlanStore
    let efforts: RecurringEffortStore
    let blocks: BlockPlanner
    let settings: AppSettings
    let now: () -> Date
    let calendar: Calendar
    let marks: EventMarkStore
    let suggestionStore: SuggestionStore?

    /// Minutes in blocks against the effort of a task (user rule 2026-11-18).
    struct SessionProgress: Equatable {
        let blocked: Int
        let estimate: Int
        var remaining: Int { max(0, estimate - blocked) }
    }

    /// Progress of every open task with an effort that already has blocks.
    private(set) var sessionProgress: [TaskID: SessionProgress] = [:]
    /// Tasks whose blocks hold less time than their effort ("Noch einzuplanen", mockup RZ1).
    private(set) var toSchedule: [TaskItem] = []
    /// Minutes already in blocks per task (session window), for the AI's remaining effort.
    private(set) var blockedMinutesByTask: [TaskID: Int] = [:]
    /// A different occurrence can have a different effort and session window on each page.
    private var recurringBlocks: [TaskID: [DateInterval]] = [:]
    private var loadedEfforts: RecurringEffortStore.Snapshot?
    /// Repetition rules of repeating tasks, for their session window.
    private var recurrenceRules: [TaskID: RecurrenceRule] = [:]
    /// Full recurrences of open repeating tasks, to compare a changed rule with the current one.
    private var recurrences: [TaskID: Recurrence] = [:]
    /// The block created by the last "Duplizieren", for "Widerrufen".
    private(set) var lastDuplicate: CalendarEvent?
    /// Open AI suggestion batches that touch the shown range.
    private(set) var suggestionBatches: [SuggestionBatch] = []
    /// Duration counted for tasks without effort.
    var defaultTaskMinutes: Int { settings.defaultTaskMinutes }
    /// Placeholder events of the shown days that may belong to a real event (design §13.15 M1).
    private(set) var mergeSuggestions: [MergeSuggestion] = []
    /// Kept event ID → the accepted merges whose copies it hides.
    private var appliedMerges: [String: [MergeSuggestion]] = [:]

    // MARK: Deadline marks state (plan deadline-marking)

    /// Events marked as deadlines in Tagwerk and the calendar events that prepare for a deadline.
    let deadlineMarks: DeadlineMarkStore
    /// Local ratings of the cognitive load of tasks (day planner); cleaned together with the planned days.
    let taskLoads: TaskLoadStore
    /// The blocks the day planner wrote for a day, kept for "Rückgängig"; cleaned up when the day is over.
    let appliedPlans: AppliedDayPlanStore
    let experiments: ExperimentStore
    /// Events of the shown range that are deadlines: from a deadline calendar or marked.
    private(set) var deadlineEventIDs: Set<String> = []
    /// Marks whose event could not be found again; shown in the deadline card, never deleted silently.
    private(set) var orphanedMarks: [OrphanedMark] = []
    /// Preparation of the deadlines in `upcomingDeadlines` that have linked events (key: `preparationKey`).
    private(set) var preparation: [String: PreparationSummary] = [:]
    /// Upcoming events whose title looks like an exam or a submission (keyword card DL3).
    private(set) var deadlineSuggestions: [CalendarEvent] = []
    /// Event ID → the deadline it prepares for, for the shown range.
    private var preparationTargets: [String: PreparationTarget] = [:]
    /// Time blocks of the shown range that were cut when their task was completed, by event ID (FO15b).
    private(set) var trimmedBlocks: [String: TrimmedBlock] = [:]
    /// Finds the cut blocks among events; set by the app environment (the effort tracker knows the samples).
    var trimmedBlockLookup: (@MainActor ([CalendarEvent]) -> [String: TrimmedBlock])?
    /// Called after marks change, so notifications and the widget follow.
    var onDeadlinesChanged: (() -> Void)?

    // MARK: Reminder marks state (the bell of events and time blocks, see PlanningModel+ReminderMarks.swift)

    /// The reminder lists of all entries by item key; set by the environment, as `TaskListModel.reminderMarkInputs`.
    @ObservationIgnored var eventReminderOverrides: (() -> [String: [ReminderOverride]])?
    /// The Tagwerk notification lists of calendar events (key space "event:") as `refreshEventReminderLists()` read them; empty
    /// in the normal case. Written only there.
    var eventReminderLists: [String: [ReminderOverride]] = [:]

    init(taskList: TaskListModel, calendarStore: CalendarStore, reminderStore: ReminderStore, planStore: PlanStore,
         efforts: RecurringEffortStore, blocks: BlockPlanner, settings: AppSettings, marks: EventMarkStore,
         deadlineMarks: DeadlineMarkStore? = nil,
         suggestions: SuggestionStore? = nil, now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk,
         travelTimes: TravelTimeService? = nil) {
        self.travelTimes = travelTimes
        self.deadlineMarks = deadlineMarks ?? DeadlineMarkStore(context: marks.modelContext)
        self.taskLoads = TaskLoadStore(context: marks.modelContext)
        self.appliedPlans = AppliedDayPlanStore(context: marks.modelContext)
        self.experiments = ExperimentStore(container: marks.modelContext.container, now: now, calendar: calendar)
        self.suggestionStore = suggestions
        self.marks = marks
        self.taskList = taskList
        self.calendarStore = calendarStore
        self.reminderStore = reminderStore
        self.planStore = planStore
        self.efforts = efforts
        self.blocks = blocks
        self.settings = settings
        self.now = now
        self.calendar = calendar
        self.anchor = PlanDay(date: now(), calendar: calendar)
    }

    var today: PlanDay { PlanDay(date: now(), calendar: calendar) }

    /// Day: the anchor; week: Monday–Sunday around it; month: full weeks covering its month.
    var range: ClosedRange<PlanDay> { range(for: anchor) }

    /// The range the shown scope covers for `anchor` (see `range`).
    func range(for anchor: PlanDay) -> ClosedRange<PlanDay> {
        switch scope {
        case .day:
            return anchor...anchor
        case .week:
            let start = weekStart(of: anchor)
            return start...start.adding(days: 6, calendar: calendar)
        case .month:
            return Self.monthGridRange(anchor: anchor, calendar: calendar)
        }
    }

    /// Whole weeks around the month of `anchor`: the range the month scope loads.
    private static func monthGridRange(anchor: PlanDay, calendar: Calendar) -> ClosedRange<PlanDay> {
        let first = PlanDay(year: anchor.year, month: anchor.month, day: 1)
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: first.startDate(in: calendar)) ?? first.startDate(in: calendar)
        let last = PlanDay(date: nextMonth, calendar: calendar).adding(days: -1, calendar: calendar)
        return weekStart(of: first, calendar: calendar)...weekStart(of: last, calendar: calendar).adding(days: 6, calendar: calendar)
    }

    /// The days of the month grid for `anchor` (whole weeks around the month), the same range the month scope loads.
    /// The page of a neighbouring month needs nothing else (PL7b).
    static func monthGridDays(anchor: PlanDay, calendar: Calendar) -> [PlanDay] {
        let range = monthGridRange(anchor: anchor, calendar: calendar)
        var days: [PlanDay] = []
        var day = range.lowerBound
        while day <= range.upperBound {
            days.append(day)
            day = day.adding(days: 1, calendar: calendar)
        }
        return days
    }

    /// Set while a neighbour page prevails during a drag: the header shows that period. Never stored, never read by the
    /// views of the pages.
    var titlePreviewStep: Int?

    /// Anchor the header shows: the neighbour while `titlePreviewStep` is set.
    var titleAnchor: PlanDay {
        guard let step = titlePreviewStep else { return anchor }
        return PlanHeaderText.shiftedAnchor(scope: scope, anchor: anchor, step: step, calendar: calendar)
    }

    /// Range the header shows: that of `titleAnchor`.
    var titleRange: ClosedRange<PlanDay> {
        titlePreviewStep == nil ? range : range(for: titleAnchor)
    }

    /// Open reminders of all lists, read past the list selection to recognize recurring ones; the shopping
    /// list is left out, because its entries are not tasks.
    private func planningReminders() async -> [ReminderRecord] {
        guard reminderStore.accessState == .fullAccess else { return [] }
        let records = await reminderStore.openReminders(in: nil)
        guard reminderStore.accessState == .fullAccess else { return [] }
        let shoppingListID = settings.shoppingListID
        return records.filter { $0.listID != shoppingListID }
    }

    struct PageAccess: Equatable {
        let calendars: Set<String>?
        let deadlines: Set<String>
        let shoppingList: String?
        let calendarAccess: AccessState
        let reminderAccess: AccessState
        let timeZone: String
    }

    /// Valid only for one reload and its immediately following previews.
    struct PageRead {
        let anchor: PlanDay
        let scope: PlanScope
        let access: PageAccess
        let events: CalendarEventWindow
        let series: [RecurringSeries]
    }

    var pageAccess: PageAccess {
        PageAccess(calendars: readableCalendarIDs(), deadlines: Set(settings.deadlineCalendarIDs ?? []),
                   shoppingList: settings.shoppingListID, calendarAccess: calendarStore.calendarAccessState,
                   reminderAccess: reminderStore.accessState, timeZone: calendar.timeZone.identifier)
    }

    private func pageRead(series: [RecurringSeries], includeNeighbours: Bool) -> PageRead {
        let access = pageAccess
        let shown = range
        let neighbours = includeNeighbours
            ? Self.neighbourRanges(scope: scope, anchor: anchor, weekStart: shown.lowerBound, calendar: calendar) : []
        let first = neighbours.first?.lowerBound ?? shown.lowerBound
        let last = neighbours.last?.upperBound ?? shown.upperBound
        // The current deadline panel covers 14 local days. Only daily previews have a panel of their own.
        let lastPanel = scope == .day ? last : anchor
        let end = max(last.adding(days: 1, calendar: calendar), lastPanel.adding(days: 14, calendar: calendar))
        let interval = DateInterval(start: first.startDate(in: calendar), end: end.startDate(in: calendar))
        let ids = access.calendars.map {
            $0.union(deadlineMarks.marks().map(\.calendarID)).union(deadlineMarks.allLinks().map(\.calendarID))
        }
        let events = access.calendarAccess == .fullAccess
            ? calendarStore.eventWindow(in: interval, calendarIDs: ids)
            : CalendarEventWindow(interval: interval, calendarIDs: ids, events: [])
        return PageRead(anchor: anchor, scope: scope, access: access, events: events, series: series)
    }

    func neighbourRead() async -> PageRead {
        let reminders = await planningReminders()
        let series = recurringSeries(open: taskList.items.filter { !$0.isCompleted }, reminders: reminders)
        return pageRead(series: series, includeNeighbours: true)
    }

    /// Each consumer keeps its own calendar selection and local date boundaries.
    private func events(in interval: DateInterval, calendarIDs: Set<String>?, window: CalendarEventWindow?) -> [CalendarEvent] {
        guard calendarStore.calendarAccessState == .fullAccess else { return [] }
        return window?.events(in: interval, calendarIDs: calendarIDs)
            ?? calendarStore.events(in: interval, calendarIDs: calendarIDs)
    }

    /// Share the asynchronous reminder read across callers. Page, tasks, waiting marks and
    /// calendar events are sampled afterwards, so changes during that read are included.
    func reload(remindersChanged: Bool = false) async {
        neighbourLoad?.cancel()
        if let previewAccess, previewAccess != pageAccess {
            neighbourPlans = [:]
            neighbourExtras = [:]
        }
        if let running = reloadTask {
            reloadPending = true
            if remindersChanged { remindersInvalidated = true }
            await running.value
            return
        }
        let task = Task { @MainActor in
            defer { reloadTask = nil }
            repeat {
                remindersInvalidated = false
                let before = taskList.items
                let records = await planningReminders()
                if remindersInvalidated { continue }
                if reloadPending, before.filter({ $0.id.source == .reminders }) != taskList.items.filter({ $0.id.source == .reminders }) {
                    continue
                }
                // Requests during the final evening calculation need one more pass.
                reloadPending = false
                let read = await applyReload(reminders: records)
                if !reloadPending { scheduleBackgroundLoads(using: read) }
            } while reloadPending
        }
        reloadTask = task
        await task.value
    }

    private func applyReload(reminders: [ReminderRecord]) async -> PageRead {
        let range = self.range
        let open = taskList.items.filter { !$0.isCompleted }
        // The places of "today" read the active view: resting tasks (waiting marks) are left out there. Everything that must keep
        // knowing every open task (links, blocks, deadlines, assignments) reads `open`.
        let active = taskList.activeItems.filter { !$0.isCompleted }
        pruneAssignments(open: open)
        // The undo state of the day planner ends with its day. Housekeeping only; it plans nothing.
        appliedPlans.prune(before: today)

        let series = recurringSeries(open: open, reminders: reminders)
        let recurringIDs = Set(series.map(\.id))
        refreshEventReminderLists()
        let interval = DateInterval(start: range.lowerBound.startDate(in: calendar),
                                    end: range.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
        // Marks first: follow moved events and report vanished ones before anything reads the marked IDs.
        deadlineMarks.prune(now: now())
        orphanedMarks = resolveDeadlineMarks()
        let read = pageRead(series: series, includeNeighbours: runsBackgroundLoads)
        if previewAccess != read.access {
            neighbourPlans = [:]
            neighbourExtras = [:]
            previewAccess = read.access
        }
        let raw = self.events(in: interval, calendarIDs: read.access.calendars, window: read.events)
        let marked = deadlineMarks.markedIDs(in: raw)
        let (events, suggestions) = markedEvents(raw, keeping: marked)
        mergeSuggestions = suggestions
        let deadlineIDs = deadlineIDs(in: events, marked: marked)
        deadlineEventIDs = deadlineIDs
        preparationTargets = deadlineMarks.preparationTargets(for: events)
        trimmedBlocks = trimmedBlockLookup?(events) ?? [:]
        let resolved = resolveLinks(events: events, tasks: open, manual: blocks.links.manualLinks())
        resolvedLinks = Dictionary(resolved.map { ($0.eventID, $0) }, uniquingKeysWith: { first, _ in first })
        recurringTaskIDs = recurringIDs
        recurrenceRules = Dictionary(series.map { ($0.id, $0.recurrence.rule) }, uniquingKeysWith: { first, _ in first })
        recurrences = Dictionary(series.map { ($0.id, $0.recurrence) }, uniquingKeysWith: { first, _ in first })
        let effortSnapshot = efforts.snapshot()
        loadedEfforts = effortSnapshot
        let current = now()
        let sessionStart = self.today.adding(days: -60, calendar: calendar).startDate(in: calendar)
        let blockRead = blocks.blocksForReload(since: sessionStart, now: current)
        updateSessions(open: open, all: blockRead.sessions, start: sessionStart)
        let links = resolvedLinks.mapValues(\.taskID)
        let deadlines = importantDeadlines(tasks: open, events: events,
                                           deadlineCalendarIDs: Set(settings.deadlineCalendarIDs ?? []),
                                           markedEventIDs: marked, in: range, calendar: calendar)
        let everything = PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)
        let allAssignments = planStore.assignments(in: everything)
        let assignments = allAssignments.filter { range.contains($0.value) }
        let overrides = planStore.overrides(in: range)
        let tasksByID = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lunches = marks.lunches(in: range)
        let travelOverrides = settings.travelTimeEnabled ? TravelOverrideStore(context: marks.modelContext).all() : []
        let occurrencesByTask = Dictionary(series.map { ($0.id, Set(TagwerkCore.occurrences(of: $0.recurrence, in: range, calendar: calendar))) },
                                           uniquingKeysWith: { first, _ in first })

        suggestionBatches = suggestionStore?.batches(in: range) ?? []
        // A move shows on the day the task leaves, where the user decides about it.
        let suggestionsByDay = Dictionary(grouping: suggestionBatches.flatMap(\.suggestions)) { suggestion in
            suggestion.kind == .move ? (suggestion.fromDay ?? suggestion.day) : suggestion.day
        }
        var result: [DayPlan] = []
        var day = range.lowerBound
        while day <= range.upperBound {
            var plan = dayPlan(day, events: events, links: links, deadlines: deadlines, assignments: assignments,
                               overrides: overrides, lunches: lunches, tasksByID: tasksByID, series: series,
                               recurringIDs: recurringIDs, open: active, allAssignments: allAssignments,
                               deadlineIDs: deadlineIDs, effortSnapshot: effortSnapshot,
                               occurrencesByTask: occurrencesByTask, travelOverrides: travelOverrides,
                               includeTravel: true)
            plan.suggestions = suggestionsByDay[day] ?? []
            result.append(plan)
            day = day.adding(days: 1, calendar: calendar)
        }
        days = result
        pendingClearToken &+= 1

        // Left over from a past day ("liegen geblieben") counts as unplanned again, also in week and month.
        unplanned = active.filter { task in UnplannedRule.isUnplanned(assignedDay: allAssignments[task.id], today: self.today) }
        upcomingDeadlines = loadUpcomingDeadlines(open: open, window: read.events)
        let today = self.today
        // Overdue: due before today, or planned for an earlier day and not due today or later ("liegen geblieben").
        // Planned for today or later, or due today, is not overdue.
        overdue = sortedTasks(active.filter { task in
            let due = task.due.map(PlanDay.init)
            if let planned = allAssignments[task.id], planned >= today { return false }
            if let due, due >= today { return false }
            if let due { return due < today }
            return allAssignments[task.id].map { $0 < today } ?? false
        }, calendar: calendar)
        updateWaiting(recurringIDs: recurringIDs, allAssignments: allAssignments, window: read.events)
        await updateEvening(open: active, allAssignments: allAssignments, recurringIDs: recurringIDs, series: series,
                            window: read.events, current: current, futureBlocks: blockRead.future)
        return read
    }

    /// Derives `followUps`, `dormantCount` and `nextFollowUpDay` from the waiting marks; the clock decides what is due.
    private func updateWaiting(recurringIDs: Set<TaskID>, allAssignments: [TaskID: PlanDay], window: CalendarEventWindow) {
        let today = self.today
        let dormant = taskList.dormantItems.filter { !$0.isCompleted }
        dormantCount = dormant.count
        nextFollowUpDay = dormant.compactMap { taskList.waitingMarks[$0.id.key]?.followUp }.min()
        let inOverdue = Set(overdue.map(\.id))
        let candidates = taskList.items.filter { task in
            guard !task.isCompleted, !recurringIDs.contains(task.id), taskList.waitingState(of: task) == .followUpDue else { return false }
            // A due day up to today keeps the task in "Heute offen" or "Überfällig", where it carries the waiting badge.
            if let dueDate = task.due, PlanDay(dueDate) <= today { return false }
            if let planned = allAssignments[task.id], planned >= today { return false }
            return !inOverdue.contains(task.id)
        }
        guard !candidates.isEmpty else { followUps = []; return }
        let blockedToday = taskIDsWithBlocks(on: today, window: window)
        let due = candidates.filter { !blockedToday.contains($0.id) }
        followUps = WaitingRule.followUpOrder(sortedTasks(due, calendar: calendar)) { taskList.waitingMarks[$0.id.key]?.followUp }
    }

    /// Open tasks with a time block (own or linked event) on `day`, read without changing what is shown.
    func taskIDsWithBlocks(on day: PlanDay, window: CalendarEventWindow? = nil) -> Set<TaskID> {
        let open = taskList.items.filter { !$0.isCompleted }
        let interval = DateInterval(start: day.startDate(in: calendar),
                                    end: day.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let events = self.events(in: interval, calendarIDs: readableCalendarIDs(), window: window)
        return Set(resolveLinks(events: events, tasks: open, manual: blocks.links.manualLinks()).map(\.taskID))
    }

    /// The AI view of days outside the shown range (e.g. the next week as targets for moving tasks away
    /// from a full day). Computed like `reload()` without changing what is shown.
    func planInputs(in range: ClosedRange<PlanDay>, preloadedSeries: [RecurringSeries]? = nil,
                    preloadedAssignments: [TaskID: PlanDay]? = nil, window: CalendarEventWindow? = nil) async -> [PlanInputDay] {
        let open = taskList.items.filter { !$0.isCompleted }
        let active = taskList.activeItems.filter { !$0.isCompleted }
        let series: [RecurringSeries]
        if let preloadedSeries { series = preloadedSeries } else { series = await recurringSeries(open: open) }
        let recurringIDs = Set(series.map(\.id))
        let interval = DateInterval(start: range.lowerBound.startDate(in: calendar),
                                    end: range.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let raw = self.events(in: interval, calendarIDs: readableCalendarIDs(), window: window)
        let marked = deadlineMarks.markedIDs(in: raw)
        let (events, _) = markedEvents(raw, keeping: marked)
        let deadlineIDs = deadlineIDs(in: events, marked: marked)
        let links = Dictionary(resolveLinks(events: events, tasks: open, manual: blocks.links.manualLinks()).map { ($0.eventID, $0.taskID) },
                               uniquingKeysWith: { first, _ in first })
        let everything = PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)
        let allAssignments = preloadedAssignments ?? planStore.assignments(in: everything)
        let assignments = allAssignments.filter { range.contains($0.value) }
        let overrides = planStore.overrides(in: range)
        let tasksByID = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lunches = marks.lunches(in: range)
        let travelOverrides = settings.travelTimeEnabled ? TravelOverrideStore(context: marks.modelContext).all() : []
        let effortSnapshot = efforts.snapshot()
        let occurrencesByTask = Dictionary(series.map { ($0.id, Set(TagwerkCore.occurrences(of: $0.recurrence, in: range, calendar: calendar))) },
                                           uniquingKeysWith: { first, _ in first })
        var result: [PlanInputDay] = []
        var day = range.lowerBound
        while day <= range.upperBound {
            let plan = dayPlan(day, events: events, links: links, deadlines: [], assignments: assignments,
                               overrides: overrides, lunches: lunches, tasksByID: tasksByID, series: series,
                               recurringIDs: recurringIDs, open: active, allAssignments: allAssignments,
                               deadlineIDs: deadlineIDs, effortSnapshot: effortSnapshot,
                               occurrencesByTask: occurrencesByTask, travelOverrides: travelOverrides, includeTravel: true)
            if let input = plan.planInput { result.append(input) }
            day = day.adding(days: 1, calendar: calendar)
        }
        return result
    }

    /// The plans of days outside (or inside) the shown range, computed like `reload()` without changing what is shown.
    /// Page previews ask for the deadlines too; the AI view does not need them.
    ///
    /// `hypothetical` are events that exist in memory only (the event probe): they are added to the events read from the
    /// calendar, in calendars that are read, and go through every rule a stored event goes through. `extraTravelOverrides`
    /// are travel decisions that exist in memory only, added to the stored ones. Nothing is written; with the empty
    /// defaults the result is the one of a plain call.
    func dayPlans(in range: ClosedRange<PlanDay>, withDeadlines: Bool = true, hypothetical: [CalendarEvent] = [],
                  extraTravelOverrides: [TravelOverride] = []) async -> [DayPlan] {
        await dayPlansAndState(in: range, withDeadlines: withDeadlines, hypothetical: hypothetical,
                               extraTravelOverrides: extraTravelOverrides).plans
    }

    /// The plans of `range` with the derived state of its events that the pages show: merge suggestions, deadline
    /// event IDs and preparation targets. Changes nothing that is shown. `links` are the links of the events of the range
    /// as they were resolved, including those of deadline events (a plan lists only the blocks of its day).
    func dayPlansAndState(in range: ClosedRange<PlanDay>, withDeadlines: Bool = true, hypothetical: [CalendarEvent] = [],
                          extraTravelOverrides: [TravelOverride] = [], pageRead: PageRead? = nil) async
        -> (plans: [DayPlan], mergeSuggestions: [MergeSuggestion], deadlineEventIDs: Set<String>,
            preparationTargets: [String: PreparationTarget], trimmedBlocks: [String: TrimmedBlock], links: [String: TaskID]) {
        let open = taskList.items.filter { !$0.isCompleted }
        let active = taskList.activeItems.filter { !$0.isCompleted }
        let series: [RecurringSeries]
        if let pageRead { series = pageRead.series } else { series = await recurringSeries(open: open) }
        let recurringIDs = Set(series.map(\.id))
        let interval = DateInterval(start: range.lowerBound.startDate(in: calendar),
                                    end: range.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let raw = readEvents(in: interval, hypothetical: hypothetical, window: pageRead?.events)
        let marked = deadlineMarks.markedIDs(in: raw)
        // Events that exist in memory only must not leave their ID in the state of the shown merges.
        let (events, merges) = markedEvents(raw, keeping: marked, recordsMerges: hypothetical.isEmpty)
        let deadlineIDs = deadlineIDs(in: events, marked: marked)
        let links = Dictionary(resolveLinks(events: events, tasks: open, manual: blocks.links.manualLinks()).map { ($0.eventID, $0.taskID) },
                               uniquingKeysWith: { first, _ in first })
        let deadlines = withDeadlines
            ? importantDeadlines(tasks: open, events: events, deadlineCalendarIDs: Set(settings.deadlineCalendarIDs ?? []),
                                 markedEventIDs: marked, in: range, calendar: calendar)
            : []
        let everything = PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)
        let allAssignments = planStore.assignments(in: everything)
        let assignments = allAssignments.filter { range.contains($0.value) }
        let overrides = planStore.overrides(in: range)
        let tasksByID = Dictionary(open.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let lunches = marks.lunches(in: range)
        let travelOverrides = settings.travelTimeEnabled
            ? TravelOverrideStore(context: marks.modelContext).all() + extraTravelOverrides : []
        let effortSnapshot = efforts.snapshot()
        let occurrencesByTask = Dictionary(series.map { ($0.id, Set(TagwerkCore.occurrences(of: $0.recurrence, in: range, calendar: calendar))) },
                                           uniquingKeysWith: { first, _ in first })
        var result: [DayPlan] = []
        var day = range.lowerBound
        while day <= range.upperBound {
            result.append(dayPlan(day, events: events, links: links, deadlines: deadlines, assignments: assignments,
                                  overrides: overrides, lunches: lunches, tasksByID: tasksByID, series: series,
                                  recurringIDs: recurringIDs, open: active, allAssignments: allAssignments,
                                  deadlineIDs: deadlineIDs, effortSnapshot: effortSnapshot,
                                  occurrencesByTask: occurrencesByTask, travelOverrides: travelOverrides,
                                  includeTravel: true))
            day = day.adding(days: 1, calendar: calendar)
        }
        return (result, merges, deadlineIDs, deadlineMarks.preparationTargets(for: events), trimmedBlockLookup?(events) ?? [:], links)
    }

    /// The events the plans are made of: the events of the read calendars in `interval` and, as if they were stored,
    /// `hypothetical` events that lie in `interval` and in a calendar that is read. Reads only.
    private func readEvents(in interval: DateInterval, hypothetical: [CalendarEvent], window: CalendarEventWindow? = nil) -> [CalendarEvent] {
        let readable = readableCalendarIDs()
        var raw = events(in: interval, calendarIDs: readable, window: window)
        raw += hypothetical.filter { event in
            event.end > interval.start && event.start < interval.end && (readable?.contains(event.calendarID) ?? true)
        }
        return raw
    }

    /// Event ID → task for the events of `interval` (with `hypothetical` ones), resolved like the plans resolve them: also
    /// the links of deadline events, which a `DayPlan` leaves out of its blocks. Reads only.
    func resolvedTaskLinks(in interval: DateInterval, open: [TaskItem], hypothetical: [CalendarEvent] = []) -> [String: TaskID] {
        let raw = readEvents(in: interval, hypothetical: hypothetical)
        let (events, _) = markedEvents(raw, keeping: deadlineMarks.markedIDs(in: raw), recordsMerges: false)
        return Dictionary(resolveLinks(events: events, tasks: open, manual: blocks.links.manualLinks()).map { ($0.eventID, $0.taskID) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Deadline events (deadline calendars and marked events) linked to a task are that task's anchor (§11.7); the earlier
    /// one wins. `taskID` maps an event ID to the task it is linked to.
    func deadlineAnchors(for deadlines: [ImportantDeadline], taskID: (String) -> TaskID?) -> [TaskID: DueDate] {
        var anchors: [TaskID: DueDate] = [:]
        for deadline in deadlines where deadline.kind == .deadlineCalendar || deadline.kind == .markedEvent {
            guard let eventID = deadline.eventID, let id = taskID(eventID) else { continue }
            let due = deadline.time.map { DueDate(date: $0, includeTime: true, calendar: calendar) }
                ?? DueDate(year: deadline.day.year, month: deadline.day.month, day: deadline.day.day)
            if let existing = anchors[id], existing.startDate(in: calendar) <= due.startDate(in: calendar) { continue }
            anchors[id] = due
        }
        return anchors
    }

    /// The state of the shown day page besides `days`.
    var currentExtras: DayPageExtras {
        DayPageExtras(upcomingDeadlines: upcomingDeadlines, deadlineSuggestions: deadlineSuggestions, preparation: preparation,
                      mergeSuggestions: mergeSuggestions, deadlineEventIDs: deadlineEventIDs,
                      preparationTargets: preparationTargets, suggestionBatches: suggestionBatches, trimmedBlocks: trimmedBlocks)
    }

    /// The plan of one day with everything its page shows, computed like `reload()` does for the shown day but
    /// without changing what is shown (neighbour pages, #134 follow-up). The open AI suggestions come from the
    /// local store; nothing is asked of the AI.
    func dayPage(_ day: PlanDay, using read: PageRead? = nil) async -> (plan: DayPlan, extras: DayPageExtras)? {
        let state = await dayPlansAndState(in: day...day, pageRead: read)
        guard var plan = state.plans.first else { return nil }
        let batches = suggestionStore?.batches(in: day...day) ?? []
        // A move shows on the day the task leaves, where the user decides about it (as in `reload()`).
        plan.suggestions = batches.flatMap(\.suggestions).filter { suggestion in
            (suggestion.kind == .move ? (suggestion.fromDay ?? suggestion.day) : suggestion.day) == day
        }
        let open = taskList.items.filter { !$0.isCompleted }
        let upcoming = upcomingState(from: day, open: open, refreshesLinks: false, window: read?.events)
        let extras = DayPageExtras(upcomingDeadlines: upcoming.deadlines, deadlineSuggestions: upcoming.suggestions,
                                   preparation: upcoming.preparation, mergeSuggestions: state.mergeSuggestions,
                                   deadlineEventIDs: state.deadlineEventIDs, preparationTargets: state.preparationTargets,
                                   suggestionBatches: batches, trimmedBlocks: state.trimmedBlocks)
        return (plan, extras)
    }

    /// Events, time blocks and deadlines of `count` days from `first` for the widget snapshot (phase 4).
    /// Read-only: anchor, scope, `days` and the merge suggestions stay as they are; EventKit only, no network.
    func snapshotInput(from first: PlanDay, days count: Int) -> [SnapshotDayInput] {
        let open = taskList.items.filter { !$0.isCompleted }
        let range = first...first.adding(days: max(0, count - 1), calendar: calendar)
        let interval = DateInterval(start: range.lowerBound.startDate(in: calendar),
                                    end: range.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let raw = calendarStore.events(in: interval, calendarIDs: readableCalendarIDs())
        let marked = deadlineMarks.markedIDs(in: raw)
        let (events, _) = markedEvents(raw, keeping: marked)
        let deadlineIDs = deadlineIDs(in: events, marked: marked)
        // A deadline event linked to a task is that task's anchor, not a time block (decision 5).
        let links = Set(resolveLinks(events: events, tasks: open, manual: blocks.links.manualLinks()).map(\.eventID))
            .subtracting(deadlineIDs)
        let deadlines = importantDeadlines(tasks: open, events: events, deadlineCalendarIDs: Set(settings.deadlineCalendarIDs ?? []),
                                           markedEventIDs: marked, in: range, calendar: calendar)
        let colors = Dictionary(calendarStore.eventCalendars().map { ($0.id, $0.colorHex) }, uniquingKeysWith: { first, _ in first })
        return (0..<count).map { offset in
            let day = first.adding(days: offset, calendar: calendar)
            let start = day.startDate(in: calendar)
            let end = day.adding(days: 1, calendar: calendar).startDate(in: calendar)
            let dayEvents = events.filter { $0.end > start && $0.start < end }
            let isBlock = { (event: CalendarEvent) in links.contains(event.id) && !event.isAllDay }
            return SnapshotDayInput(day: day, events: dayEvents.filter { !isBlock($0) }, blocks: dayEvents.filter(isBlock),
                                    deadlines: deadlines.filter { $0.day == day }, colorHex: { colors[$0] ?? nil })
        }
    }

    /// The unplanned tasks for the widget snapshot: the number and the first titles, by the same rule as the drawer
    /// "Ungeplant" (`UnplannedRule`). Read-only like `snapshotInput`; `unplanned` and `days` stay as they are.
    func snapshotUnplanned(today: PlanDay) -> SnapshotUnplanned {
        let open = taskList.activeItems.filter { !$0.isCompleted }
        let everything = PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)
        return SnapshotUnplanned.make(open: open, assignments: planStore.assignments(in: everything), today: today, calendar: calendar)
    }

    /// Day picked in the month grid (mockup E1); see `monthSelection`.
    var selectedDay: PlanDay?

    /// The picked day when it lies in the shown month, else today when it does, else the first of the month.
    var monthSelection: PlanDay {
        let inMonth = { (day: PlanDay) in day.year == self.anchor.year && day.month == self.anchor.month }
        if let selectedDay, inMonth(selectedDay) { return selectedDay }
        if inMonth(today) { return today }
        return PlanDay(year: anchor.year, month: anchor.month, day: 1)
    }

    /// Count of unplanned tasks due within the shown range without sorting.
    var unplannedDueInRangeCount: Int {
        let range = self.range
        return unplanned.reduce(0) { count, task in
            count + ((task.due.map { range.contains(PlanDay($0)) } ?? false) ? 1 : 0)
        }
    }

    /// Unplanned tasks for the drawer (mockup D1): due within the shown range first, then the rest
    /// (by due date, then title); `search` filters both.
    func unplannedSections(search: String) -> (dueInRange: [TaskItem], other: [TaskItem]) {
        let query = search.trimmingCharacters(in: .whitespaces)
        let matching = unplanned.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
        let range = self.range
        let sorted = sortedTasks(matching, calendar: calendar)
        let inRange = { (task: TaskItem) in task.due.map { range.contains(PlanDay($0)) } ?? false }
        return (sorted.filter(inRange), sorted.filter { !inRange($0) })
    }

    // MARK: Actions

    /// The day picked in the month moves one day; leaving the month shows the neighbouring month.
    func stepSelectedDay(_ direction: Int) {
        let next = monthSelection.adding(days: direction, calendar: calendar)
        if next.month != anchor.month || next.year != anchor.year { anchor = next }
        selectedDay = next
    }

    /// "Heute": shows today and aligns the day view to "now" (again).
    func showToday() {
        anchor = today
        pendingOpeningDay = nil
        nowAlignmentToken += 1
    }

    /// Opens `day` by a jump (date picker, month, search, "Zeigen"): today aligns to "now", another day starts at its
    /// first entry. Paging with `step(_:)` never does this.
    func jump(to day: PlanDay) {
        anchor = day
        unplannedDrawerRequestServed()
        if day == today {
            pendingOpeningDay = nil
            nowAlignmentToken += 1
        } else {
            pendingOpeningDay = day
            dayOpeningToken += 1
        }
    }

    /// The day view has taken over the opening of the jumped-to day.
    func openingHandled() {
        pendingOpeningDay = nil
    }

    // MARK: Drawer "Ungeplant" on request

    /// How many times the drawer "Ungeplant" was asked for (link `plan/unplanned`, widget "Ungeplant"). The drawer reacts to every
    /// request, also to a second one while the week is already shown.
    private(set) var unplannedDrawerRequests = 0
    /// A request that no drawer has served yet. The week view may not exist when the request arrives, and a drawer without
    /// unplanned tasks is not on screen; the drawer that appears next serves it. Dropped when a day is opened (`jump`), so a late
    /// drawer never opens for a request of the past. Leaving the tab or the app does not drop it: a link that arrives while the
    /// app returns from the background changes the visibility of the tab around the same time.
    private(set) var unplannedDrawerRequestIsOpen = false

    func requestUnplannedDrawer() {
        unplannedDrawerRequests += 1
        unplannedDrawerRequestIsOpen = true
    }

    /// The drawer took the request over, or it became obsolete.
    func unplannedDrawerRequestServed() {
        unplannedDrawerRequestIsOpen = false
    }

    /// The week of today with the drawer "Ungeplant" at medium height: the view in which tasks are dragged onto days. Like
    /// `openPlanWeek` of the weekly review; the drawer appears only while there are unplanned tasks.
    func showUnplanned() {
        scope = .week
        anchor = today
        requestUnplannedDrawer()
    }

    /// The plan tab left the screen (another tab, or the app went to the background).
    func planBecameHidden(at time: Date) {
        if hiddenSince == nil { hiddenSince = time }
    }

    /// Follow today across midnight, even on a short absence. Keep any other day
    /// the reader selected, including an explicit jump while the tab was hidden.
    func planBecameVisible(at time: Date) {
        defer { hiddenSince = nil }
        if scope == .day, let hiddenSince, pendingOpeningDay == nil,
           anchor == PlanDay(date: hiddenSince, calendar: calendar), anchor != today {
            showToday()
            return
        }
        guard anchor == today, NowMarker.realignsOnReturn(hiddenSince: hiddenSince, now: time) else { return }
        nowAlignmentToken += 1
    }

    /// One day, week or month forward (`1`) or back (`-1`), for arrows and swiping.
    func step(_ direction: Int) {
        pendingOpeningDay = nil
        titlePreviewStep = nil
        switch scope {
        case .day:
            let target = anchor.adding(days: direction, calendar: calendar)
            // The page that is left becomes a neighbour of the new one; the new page's plan and cards are adopted
            // at once when they were loaded beforehand, so the day changes in one step (no wait for `reload()`).
            if let current = days.first, current.day == anchor {
                neighbourPlans[current.day] = current
                neighbourExtras[current.day] = currentExtras
            }
            anchor = target
            adoptCachedPage()
        case .week: anchor = anchor.adding(days: 7 * direction, calendar: calendar)
        case .month:
            let moved = calendar.date(byAdding: .month, value: direction, to: anchor.startDate(in: calendar))
            anchor = moved.map { PlanDay(date: $0, calendar: calendar) } ?? anchor
        }
    }

    /// Shows the cached page of the anchor (day scope) without waiting for `reload()`. `false` when it was not loaded.
    /// The reload that follows computes the same values again.
    @discardableResult
    func adoptCachedPage() -> Bool {
        guard scope == .day, previewAccess == pageAccess,
              let plan = neighbourPlans[anchor], let extras = neighbourExtras[anchor] else { return false }
        days = [plan]
        upcomingDeadlines = extras.upcomingDeadlines
        deadlineSuggestions = extras.deadlineSuggestions
        preparation = extras.preparation
        mergeSuggestions = extras.mergeSuggestions
        deadlineEventIDs = extras.deadlineEventIDs
        preparationTargets = extras.preparationTargets
        suggestionBatches = extras.suggestionBatches
        trimmedBlocks = extras.trimmedBlocks
        return true
    }

    /// Plans `id` for `day` (Tagwerk only). Future time blocks require a decision first.
    private func canAssign(_ id: TaskID, to day: PlanDay) -> Bool {
        if id.source == .github, let first = taskList.items.first(where: { $0.id == id })?.earliestStartDay, day < first {
            lastError = String(localized: "Dieser Tag liegt vor dem persönlichen Startdatum.")
            return false
        }
        return true
    }

    func assign(_ id: TaskID, to day: PlanDay) async {
        guard canAssign(id, to: day) else { return }
        if !blocks.futureBlocks(for: id, after: now()).isEmpty {
            pendingBlockDecision = PendingBlockDecision(taskID: id, day: day)
            return
        }
        planStore.assign(id, to: day)
        await reload()
    }

    /// Assigns multiple tasks to `day` in one batch and reloads once.
    func assignTasks(_ ids: [TaskID], to day: PlanDay) async {
        let current = now()
        var assignedAny = false
        for id in ids {
            guard canAssign(id, to: day) else { continue }
            if !blocks.futureBlocks(for: id, after: current).isEmpty {
                pendingBlockDecision = PendingBlockDecision(taskID: id, day: day)
                continue
            }
            planStore.assign(id, to: day)
            assignedAny = true
        }
        if assignedAny { await reload() }
    }

    /// Assigns with a decision made beforehand (editor switch "Zeitblöcke mitverschieben").
    func assign(_ id: TaskID, to day: PlanDay, moveBlocks: Bool) async {
        guard canAssign(id, to: day) else { return }
        do {
            if moveBlocks {
                try blocks.moveFutureBlocks(of: id, to: day, after: now())
            } else {
                try blocks.deleteFutureBlocks(of: id, after: now())
            }
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        planStore.assign(id, to: day)
        await reload()
    }

    /// Current planning of a task for the editor.
    func plannedEdit(for task: TaskItem) -> PlannedEdit {
        let info = plannedInfo(for: task.id)
        let recurring = recurringItem(for: task, on: today)
        return PlannedEdit(day: info.day, blocks: info.blocks.map {
            PlannedEdit.Block(event: $0, start: $0.start, minutes: Int($0.end.timeIntervalSince($0.start) / 60))
        }, recurringMinutes: recurring?.minutes, originalDay: info.day, originalRecurringMinutes: recurring?.minutes)
    }

    /// Writes only what changed: changed blocks first (so moving the day sees their new times), then the day, then new blocks and effort.
    func applyPlanning(_ edit: PlannedEdit, for task: TaskItem) async {
        if let day = edit.day, day != edit.originalDay, !canAssign(task.id, to: day) { return }
        for block in edit.blocks where !block.isDeleted && block.start != block.event.start {
            guard canAssign(task.id, to: PlanDay(date: block.start, calendar: calendar)) else { return }
        }
        for block in edit.newBlocks {
            guard canAssign(task.id, to: PlanDay(date: block.start, calendar: calendar)) else { return }
        }
        for block in edit.blocks {
            let original = Int(block.event.end.timeIntervalSince(block.event.start) / 60)
            do {
                if block.isDeleted {
                    try calendarStore.deleteBlock(id: block.event.id, expectedVersion: block.event.version)
                } else if block.start != block.event.start || block.minutes != original {
                    _ = try calendarStore.moveBlock(id: block.event.id, to: block.start,
                                                    end: block.start.addingTimeInterval(TimeInterval(max(15, block.minutes) * 60)),
                                                    expectedVersion: block.event.version)
                }
            } catch {
                lastError = TaskListModel.message(for: error)
            }
        }
        // The day change comes before the new blocks: moving the day moves or deletes the future blocks of the task, which
        // must only touch the blocks that existed before this edit, never the ones written below.
        if edit.day != edit.originalDay {
            if let day = edit.day {
                await assign(task.id, to: day, moveBlocks: edit.moveBlocks)
            } else {
                planStore.unassign(task.id)
            }
        }
        for new in edit.newBlocks {
            do {
                try blocks.createBlock(for: task, start: new.start, minutes: max(15, new.minutes))
            } catch {
                lastError = TaskListModel.message(for: error)
            }
        }
        // Writing a block plans the task for the day of the block; a working day the user changed in this edit wins.
        if !edit.newBlocks.isEmpty, edit.day != edit.originalDay, let day = edit.day {
            planStore.assign(task.id, to: day)
        }
        if edit.recurringMinutes != edit.originalRecurringMinutes, recurringItem(for: task, on: today) != nil {
            await setRecurringEffort(edit.recurringMinutes, task: task.id, day: today, forAll: edit.recurringForAll)
        }
        await reload()
    }

    /// Plans a selection for `day`; future blocks move along without asking (one decision for many tasks).
    func plan(_ ids: [TaskID], to day: PlanDay) async {
        for id in ids where canAssign(id, to: day) {
            do {
                try blocks.moveFutureBlocks(of: id, to: day, after: now())
            } catch {
                lastError = TaskListModel.message(for: error)
            }
            planStore.assign(id, to: day)
        }
        await reload()
    }

    /// "Für heute einplanen" from the task list selection: planned day only, the source stays unchanged.
    func planToday(_ ids: [TaskID]) async {
        await plan(ids, to: today)
    }

    /// Current planned day for the menu row (mockup F1).
    func plannedText(for id: TaskID) -> String {
        guard let day = planStore.assignment(for: id) else { return String(localized: "noch nicht eingeplant") }
        return String(localized: "Arbeitstag: \(day.startDate(in: calendar).formatted(.dateTime.weekday(.abbreviated).day().month()))")
    }

    /// Block menu and dragging only for Tagwerk's own blocks in a writable calendar; other linked events
    /// open their event detail (with the series question) instead.
    func canEditAsBlock(_ event: CalendarEvent) -> Bool {
        event.url.flatMap(TaskLinkURL.parse) != nil && event.isEditable && !event.isInvitation
    }

    /// Effort of the given tasks, counting tasks without effort with the default duration.
    func plannedMinutes(for ids: [TaskID]) -> Int {
        let wanted = Set(ids)
        return taskList.items.filter { wanted.contains($0.id) }.reduce(0) { $0 + ($1.estimateMinutes ?? settings.defaultTaskMinutes) }
    }

    /// Completes a pending `assign`: move future blocks to the new day or delete them.
    func resolveBlocks(move: Bool) async {
        guard let decision = pendingBlockDecision else { return }
        pendingBlockDecision = nil
        do {
            if move {
                try blocks.moveFutureBlocks(of: decision.taskID, to: decision.day, after: now())
            } else {
                try blocks.deleteFutureBlocks(of: decision.taskID, after: now())
            }
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        planStore.assign(decision.taskID, to: decision.day)
        await reload()
    }

    /// "Einplanen: Heute / Morgen / …" – sets only the planned day, never the source's due date.
    func plan(_ id: TaskID, option: RescheduleOption) async {
        await assign(id, to: planDay(for: option))
    }

    func link(eventID: String, to taskID: TaskID) async {
        blocks.links.link(eventID: eventID, to: taskID)
        await reload()
    }

    func unlink(eventID: String) async {
        blocks.links.unlink(eventID: eventID)
        await reload()
    }

    func linkOrigin(eventID: String) -> LinkOrigin? {
        resolvedLinks[eventID]?.origin
    }

    func linkedTask(eventID: String) -> TaskItem? {
        resolvedLinks[eventID].flatMap { link in taskList.items.first { $0.id == link.taskID } }
    }

    /// The time block of `plan` that carries the focus button now (FO4b): the running one with a linked task, else the
    /// next that starts after now; `nil` on another day than today.
    func focusBlockID(in plan: DayPlan) -> String? {
        let current = now()
        guard PlanDay(date: current, calendar: calendar) == plan.day else { return nil }
        let candidates = plan.blocks.filter { plan.links[$0.id] != nil && !$0.isAllDay }
        let dayStart = plan.day.startDate(in: calendar)
        let ranges = candidates.map { block -> Range<Int> in
            let start = max(0, Int(block.start.timeIntervalSince(dayStart) / 60))
            return start..<max(start + 1, Int(block.end.timeIntervalSince(dayStart) / 60))
        }
        let nowMinutes = max(0, Int(current.timeIntervalSince(dayStart) / 60))
        return NowMarker.focusBlockIndex(blockRanges: ranges, nowMinutes: nowMinutes).map { candidates[$0].id }
    }

    /// "Nur dieser Tag" (`forAll == false`) or "Alle" from this day on.
    func setRecurringEffort(_ minutes: Int?, task: TaskID, day: PlanDay, forAll: Bool) async {
        if forAll {
            efforts.setForAll(minutes, task: task, from: day)
        } else {
            efforts.setForDay(minutes ?? 0, task: task, day: day)
        }
        await reload()
    }

    /// The recurring-effort entry of a repeating task on `day`; `nil` for other tasks. A task carrying a rule counts
    /// before the next reload (a local task that just got one).
    func recurringItem(for task: TaskItem, on day: PlanDay) -> RecurringItem? {
        guard task.recurrence != nil || recurringTaskIDs.contains(task.id) else { return nil }
        return RecurringItem(taskID: task.id, title: task.title, minutes: efforts.minutes(for: task.id, on: day) ?? 0)
    }

    /// Future blocks of `task` whose occurrence disappears under `recurrence`. A block prepares the occurrence of
    /// the current rule on or after its day (a Tuesday block for Thursday's occurrence); it is listed when the new
    /// rule has no occurrence on that day. Without a current rule the block's own day counts. Empty for rules
    /// Tagwerk cannot read. Blocks are never changed here (decision 2026-11-18: they stay in the calendar; the
    /// save question names them).
    func blocksOffSeries(for task: TaskItem, recurrence: Recurrence) -> [CalendarEvent] {
        if case .unsupported = recurrence.rule { return [] }
        let current = task.recurrence ?? recurrences[task.id]
        return blocks.futureBlocks(for: task.id, after: now()).filter { block in
            let day = PlanDay(date: block.start, calendar: calendar)
            let served: PlanDay = if let current, case .unsupported = current.rule { day }
                else { current.flatMap { nextOccurrence(of: $0, onOrAfter: day, calendar: calendar) } ?? day }
            return nextOccurrence(of: recurrence, onOrAfter: served, calendar: calendar) != served
        }
    }

    /// Completing a repeating task in Tagwerk frees today's effort; reopening reserves it again (design §13.3).
    /// Reopening also puts the task back on the day it was planned for: the reload after the completion dropped that day (`pruneAssignments`).
    func didChangeCompletion(_ id: TaskID, isCompleted: Bool) async {
        guard !isCompleted else {
            guard recurringTaskIDs.contains(id) else { return }
            efforts.markDone(task: id, day: today)
            await reload()
            return
        }
        let restoredDay = restoreDroppedAssignment(of: id)
        restoreDroppedLoad(of: id)
        // Not tied to `recurringTaskIDs`: the reload after the completion has rebuilt it from the open tasks, and a series that moved
        // on to a new occurrence (a reminder gets a new identifier) no longer lists the task that is reopened now.
        let unmarked = efforts.isDone(task: id, day: today)
        if unmarked { efforts.unmarkDone(task: id, day: today) }
        if restoredDay || unmarked { await reload() }
    }

    /// A completion failed after its row had left the list: the planned day the plan dropped with the row comes back.
    func didFailCompletion(_ id: TaskID) async {
        restoreDroppedLoad(of: id)
        if restoreDroppedAssignment(of: id) { await reload() }
    }

    /// Puts the planned day back that `pruneAssignments` dropped with the completed task. Returns whether a day was restored.
    @discardableResult
    private func restoreDroppedAssignment(of id: TaskID) -> Bool {
        guard let index = droppedAssignments.lastIndex(where: { $0.id == id }) else { return false }
        let dropped = droppedAssignments.remove(at: index)
        // A day chosen since the completion is newer than the one that was dropped.
        guard now().timeIntervalSince(dropped.at) <= Self.droppedAssignmentLifetime, planStore.assignment(for: id) == nil else { return false }
        planStore.assign(id, to: dropped.day)
        return true
    }

    /// Puts the rating back that `pruneAssignments` dropped with the completed task, unless the task got a rating in the meantime.
    private func restoreDroppedLoad(of id: TaskID) {
        guard let dropped = droppedLoads.removeValue(forKey: id),
              now().timeIntervalSince(dropped.at) <= Self.droppedAssignmentLifetime else { return }
        taskLoads.restore(dropped.value, for: id)
    }

    /// Blocks of a task that start after this moment; exactly those a hand-over deletes.
    func futureBlockCount(for id: TaskID) -> Int {
        blocks.futureBlocks(for: id, after: now()).count
    }

    /// The issue left the user's lists: its planned day and its future blocks go, past blocks stay.
    func didHandOver(_ id: TaskID) async {
        planStore.unassign(id)
        do {
            try blocks.deleteFutureBlocks(of: id, after: now())
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
    }

    /// The planned day of a task, if it has one.
    func plannedDay(of id: TaskID) -> PlanDay? {
        planStore.assignment(for: id)
    }

    /// "Warte auf": the tasks go to rest. Their planned day from today on is removed (a day in the past stays, it is history), and on
    /// request their future time blocks go too. Reloads once. Returns the removed days, so "Rückgängig" can put them back; deleted
    /// blocks do not come back.
    func releaseForWaiting(_ ids: [TaskID], deleteFutureBlocks: Bool) async -> [TaskID: PlanDay] {
        var removed: [TaskID: PlanDay] = [:]
        let firstDay = today
        for id in ids {
            if let day = planStore.assignment(for: id), day >= firstDay {
                removed[id] = day
                planStore.unassign(id)
            }
            if deleteFutureBlocks {
                do {
                    try blocks.deleteFutureBlocks(of: id, after: now())
                } catch {
                    lastError = TaskListModel.message(for: error)
                }
            }
        }
        await reload()
        return removed
    }

    /// Puts the planned days back to what they were (`nil` = not planned); the counterpart of `releaseForWaiting` and of planning a
    /// task out of a waiting mark. Reloads once.
    func restorePlannedDays(_ days: [TaskID: PlanDay?]) async {
        for (id, day) in days {
            if let day { planStore.restore(id, to: day) } else { planStore.unassign(id) }
        }
        if !days.isEmpty { await reload() }
    }

    /// Planned day and future blocks of a task, for the editor's "Geplant" section.
    func plannedInfo(for id: TaskID) -> (day: PlanDay?, blocks: [CalendarEvent]) {
        (planStore.assignment(for: id), blocks.futureBlocks(for: id, after: today.startDate(in: calendar)))
    }

    /// Writes a time block for `task` into the plan calendar (and plans the task for that day).
    func createBlock(for task: TaskItem, start: Date, minutes: Int) async {
        guard canAssign(task.id, to: PlanDay(date: start, calendar: calendar)) else { return }
        do {
            try blocks.createBlock(for: task, start: start, minutes: minutes)
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
    }

    /// Timed rows of a day: events, linked blocks and the lunch break, ordered by start time.
    func timeline(for plan: DayPlan) -> [TimelineRow] {
        let dayStart = plan.day.startDate(in: calendar)
        var rows: [(Int, TimelineRow)] = plan.events.filter { !$0.isAllDay }.map { (minutes($0.start, from: dayStart), .event($0)) }
        rows += plan.blocks.compactMap { block in plan.links[block.id].map { (minutes(block.start, from: dayStart), .block(block, $0)) } }
        if !plan.capacity.isDayOff, let lunch = lunch(on: plan.day) {
            rows.append((lunch.lowerBound, .lunch(startMinutes: lunch.lowerBound, minutes: lunch.count)))
        }
        rows += plan.travel.map { ($0.range.lowerBound, .travel($0)) }
        return rows.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// All-day events of the day; all-day events from deadline calendars appear as deadlines instead.
    /// The timeline with free stretches between the rows, ordered by start time.
    func timelineWithGaps(for plan: DayPlan) -> [TimelineRow] {
        let dayStart = plan.day.startDate(in: calendar)
        func start(_ row: TimelineRow) -> Int {
            switch row {
            case .event(let event), .block(let event, _): minutes(event.start, from: dayStart)
            case .lunch(let start, _): start
            case .gap(let range): range.lowerBound
            case .travel(let segment): segment.range.lowerBound
            }
        }
        let rows = timeline(for: plan) + gaps(for: plan).map(TimelineRow.gap)
        return rows.enumerated().sorted { lhs, rhs in
            let left = start(lhs.element), right = start(rhs.element)
            return left != right ? left < right : lhs.offset < rhs.offset
        }
        .map(\.element)
    }

    /// Dropping a task on a free stretch or the hour grid creates a block there (effort or 60 min).
    func dropTask(key: String, atMinutes startMinutes: Int, on day: PlanDay) async {
        guard let id = TaskID(key: key), let task = taskList.items.first(where: { $0.id == id }) else { return }
        let length = suggestedBlockMinutes(for: task, on: day)
        let range = clampedBlock(startMinutes: snapped(minutes: startMinutes), duration: length, dayLength: dayLength(day))
        await createBlock(for: task, start: day.startDate(in: calendar).addingTimeInterval(TimeInterval(range.lowerBound * 60)),
                          minutes: range.count)
    }

    /// All-day events of the day; all-day deadline events (deadline calendars and marked) appear as deadlines instead.
    func allDayEvents(for plan: DayPlan) -> [CalendarEvent] {
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        return (plan.events + plan.blocks).filter {
            $0.isAllDay && !deadlineCalendars.contains($0.calendarID) && !deadlineEventIDs.contains($0.id)
        }
    }

    /// Tasks without a time planned for this day, for the "Ohne Uhrzeit" panel (design §13.15 D1): only what the
    /// user committed to the day; due-today, recurring and overdue tasks wait in their own sections below.
    func timelessTasks(for plan: DayPlan) -> [TaskItem] {
        plan.assigned
    }

    /// Events whose time can change by dragging: writable, timed and not someone else's invitation.
    func canDrag(_ event: CalendarEvent) -> Bool {
        event.isEditable && !event.isInvitation && !event.isAllDay
    }

    /// EventKit can refresh the modification date after a drop. Only adopt that version if
    /// the entire appointment still matches. Merged calendar IDs belong to the day view.
    /// A single occurrence cannot tell us whether the rest of a series has changed.
    private func moveSource(_ displayed: CalendarEvent) -> CalendarEvent {
        guard !displayed.isRecurring, let current = calendarStore.event(id: displayed.id),
              current.version != displayed.version else { return displayed }
        var comparison = displayed
        comparison.version = current.version
        comparison.mergedCalendarIDs = current.mergedCalendarIDs
        return comparison == current ? current : displayed
    }

    /// Shift the original event, including any part outside the visible day. A vertical
    /// move keeps the scroll position. Only moving to another day opens a new page.
    func moveEvent(_ event: CalendarEvent, days: Int, minutes: Int, span: EventSpan, undo: UndoCenter? = nil) async {
        guard canDrag(event),
              let shifted = calendar.date(byAdding: .day, value: days, to: event.start)
        else { return }
        var draft = EventDraft(event)
        // The finger moved along the destination's time axis, including its daylight-saving transition.
        draft.moveStart(to: shifted.addingTimeInterval(TimeInterval(minutes * 60)))
        do {
            let source = moveSource(event)
            let updated = try calendarStore.updateEvent(id: event.id, with: draft, span: span, expectedVersion: source.version)
            if days != 0 {
                // A drop keeps the visible slot. A date jump would scroll to the first event or to "now".
                scope = .day
                titlePreviewStep = nil
                pendingOpeningDay = nil
                anchor = anchor.adding(days: days, calendar: calendar)
            }
            await reload()
            guard days != 0 else { return }
            if let undo, !event.isRecurring {
                var notice = UndoCenter.Notice(title: event.title) { [weak self] in
                    guard let self else { return }
                    Task {
                        do {
                            let source = self.moveSource(updated)
                            let restored = try await self.updateEventReportingErrors(source, with: EventDraft(event), span: .thisEvent)
                            self.showDay(of: restored)
                        } catch {
                            self.lastError = TaskListModel.message(for: error)
                        }
                    }
                }
                notice.caption = "Termin verschoben"
                notice.actionHint = "Ursprüngliche Zeit wiederherstellen"
                notice.symbol = "calendar"
                undo.show(notice)
            }
        } catch {
            lastError = TaskListModel.message(for: error)
            pendingClearToken &+= 1
        }
    }

    /// Sets start and end of an event on its day in one write (snapped to 15 min, at least 15 min, inside the
    /// day). Other fields stay. A Tagwerk block keeps its task's planned day in step.
    func setTime(of event: CalendarEvent, startMinutes: Int, endMinutes: Int, span: EventSpan) async {
        let day = PlanDay(date: event.start, calendar: calendar)
        let start = snapped(minutes: startMinutes)
        let range = clampedBlock(startMinutes: start, duration: snapped(minutes: endMinutes) - start, dayLength: dayLength(day))
        var draft = EventDraft(event)
        draft.start = day.startDate(in: calendar).addingTimeInterval(TimeInterval(range.lowerBound * 60))
        draft.end = draft.start.addingTimeInterval(TimeInterval(range.count * 60))
        do {
            _ = try calendarStore.updateEvent(id: event.id, with: draft, span: span, expectedVersion: event.version)
        } catch {
            lastError = TaskListModel.message(for: error)
            pendingClearToken &+= 1
        }
        await reload()
    }

    // MARK: Lunch per day (design §13.15 L1)

    /// The lunch break of a day: a day's own value, else the setting; `nil` without a break.
    func lunch(on day: PlanDay) -> Range<Int>? {
        let value = marks.lunch(on: day) ?? (settings.lunchStartMinutes, settings.lunchDurationMinutes)
        return value.minutes > 0 ? value.startMinutes..<(value.startMinutes + value.minutes) : nil
    }

    /// Moves or resizes the break on this day only (snapped to 15 min, kept inside the day).
    func setLunch(startMinutes: Int, minutes: Int, on day: PlanDay) async {
        let range = clampedBlock(startMinutes: snapped(minutes: startMinutes), duration: snapped(minutes: minutes),
                                 dayLength: dayLength(day))
        marks.setLunch(startMinutes: range.lowerBound, minutes: range.count, on: day)
        await reload()
    }

    /// No break on this day.
    func removeLunch(on day: PlanDay) async {
        marks.setLunch(startMinutes: settings.lunchStartMinutes, minutes: 0, on: day)
        await reload()
    }

    /// "Widerrufen": back to the setting for this day.
    func resetLunch(on day: PlanDay) async {
        marks.clearLunch(on: day)
        await reload()
    }

    /// "Für alle Tage": the day's break becomes the setting.
    func applyLunchToAllDays(from day: PlanDay) async {
        if let value = marks.lunch(on: day) {
            settings.lunchStartMinutes = value.startMinutes
            settings.lunchDurationMinutes = value.minutes
            marks.clearLunch(on: day)
        }
        await reload()
    }

    /// The day has its own break that differs from the setting.
    func hasOwnLunch(on day: PlanDay) -> Bool { marks.lunch(on: day) != nil }

    // MARK: Free marks and merge suggestions (design §13.15 F1, M1)

    /// Marks events as "Frei" (`free`) or "Belegt" in Tagwerk only; `series` applies to all later occurrences.
    func setFree(_ events: [CalendarEvent], free: Bool, series: Bool) async {
        for event in events { marks.mark(event, isFree: free, series: series && event.isRecurring) }
        await reload()
    }

    /// Time the selection gives back to the capacity of its day (shown before "Auf Frei setzen"). Overlaps, events
    /// outside the working hours and events inside the lunch break free nothing; the trips of freed events go too, so
    /// the text matches the card afterwards.
    func freedMinutes(of events: [CalendarEvent], in plan: DayPlan) -> Int {
        let selected = busyIntervals(events: events, on: plan.day, calendar: calendar, excluding: Set(plan.links.keys))
        // A free event has no trip: the trips of the day are worked out again without the selected events.
        let chosen = Set(events.map(\.id))
        let remaining = (plan.events + plan.blocks).map { event -> CalendarEvent in
            var copy = event
            if chosen.contains(event.id) { copy.isBusy = false }
            return copy
        }.sorted { $0.start < $1.start }
        let travel = travelSegments(for: plan.day, events: remaining).map(\.range)
        return TagwerkCore.freedMinutes(plan.capacityInput, removing: selected, travelIntervals: travel)
    }

    /// Stored merge rules ("künftig immer"): title, calendar name and whether they merge or keep apart.
    func mergeRules() -> [(key: String, title: String, calendar: String, merges: Bool)] {
        marks.mergeDecisions().compactMap { decision in
            guard let title = decision.ruleTitle, let calendarID = decision.ruleCalendarID else { return nil }
            return (decision.key, title, calendarTitle(calendarID) ?? "Kalender", decision.isMerged)
        }
        .sorted { $0.title < $1.title }
    }

    func deleteMergeRule(key: String, undo: UndoCenter? = nil, onRestore: @escaping @MainActor () -> Void = {}) async {
        guard let decision = marks.mergeDecisions().first(where: { $0.key == key }) else { return }
        let copy = EventMergeDecision(key: key, placeholderEventID: decision.placeholderEventID, ruleTitle: decision.ruleTitle,
                                      ruleCalendarID: decision.ruleCalendarID, isMerged: decision.isMerged)
        marks.deleteMergeDecision(key: key)
        undo?.showDeletion(copy.ruleTitle ?? key) { [self] in
            marks.restoreDecision(copy)
            onRestore()
            Task { await self.reload() }
        }
        await reload()
    }

    /// Forgets every "Zusammenfassen / Getrennt lassen" decision, including "künftig immer" rules.
    func resetMergeDecisions() async {
        marks.clearMergeDecisions()
        await reload()
    }

    /// Per calendar over the next 7 days: whether Tagwerk reads it, how many events it has, how many the
    /// day views show and why the others are hidden (settings › "Kalender-Diagnose").
    func calendarDiagnostics() -> [CalendarDiagnostic] {
        let start = today.startDate(in: calendar)
        let interval = DateInterval(start: start, end: today.adding(days: 7, calendar: calendar).startDate(in: calendar))
        let all = calendarStore.events(in: interval, calendarIDs: nil)
        let readable = readableCalendarIDs()
        let read = all.filter { readable?.contains($0.calendarID) ?? true }
        let deadlineMarked = deadlineMarks.markedIDs(in: read)
        let (marked, _) = markedEvents(read, keeping: deadlineMarked)
        let markedIDs = Set(marked.map(\.id))
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        let isAllDayDeadline = { (event: CalendarEvent) in
            event.isAllDay && (deadlineCalendars.contains(event.calendarID) || deadlineMarked.contains(event.id))
        }
        var shownIDs = Set<String>()
        var day = today
        while day < today.adding(days: 7, calendar: calendar) {
            let dayStart = day.startDate(in: calendar), dayEnd = day.adding(days: 1, calendar: calendar).startDate(in: calendar)
            let dayEvents = marked.filter { $0.end > dayStart && $0.start < dayEnd }
            let merged = dayEvents
            shownIDs.formUnion(merged.filter { !isAllDayDeadline($0) }.map(\.id))
            day = day.adding(days: 1, calendar: calendar)
        }
        return calendarStore.eventCalendars().map { info in
            let own = all.filter { $0.calendarID == info.id }
            let isRead = readable?.contains(info.id) ?? true
            let hiddenByPlaceholder = isRead ? own.filter { !markedIDs.contains($0.id) }.count : 0
            let shown = isRead ? own.filter { shownIDs.contains($0.id) }.count : 0
            let asDeadline = isRead ? own.filter(isAllDayDeadline).count : 0
            return CalendarDiagnostic(calendarID: info.id, title: info.title, kind: info.kind, isRead: isRead,
                                      isDeadlineCalendar: deadlineCalendars.contains(info.id), events: own.count, shown: shown,
                                      hiddenByMerge: isRead ? max(0, own.count - shown - asDeadline - hiddenByPlaceholder) : 0,
                                      hiddenByPlaceholderDecision: hiddenByPlaceholder, shownAsDeadline: asDeadline)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    #if DEBUG
    /// Local and server identifiers of a few events of one calendar (Kalender-Diagnose, debug builds only).
    struct IdentifierSample: Equatable {
        struct Entry: Equatable, Identifiable {
            let id: String
            let externalID: String?
            let start: Date
        }

        let calendarID: String
        let calendarTitle: String
        let events: [Entry]
    }

    /// Up to five events per calendar over the next 14 days, for checking whether a subscription keeps its identifiers
    /// after a refresh (plan deadline-marking, Task 1). Titles stay out on purpose.
    func eventIdentifierSamples(limit: Int = 5) -> [IdentifierSample] {
        let interval = DateInterval(start: today.startDate(in: calendar),
                                    end: today.adding(days: 14, calendar: calendar).startDate(in: calendar))
        let events = calendarStore.events(in: interval, calendarIDs: nil)
        return calendarStore.eventCalendars().compactMap { info in
            let own = events.filter { $0.calendarID == info.id }.sorted { $0.start < $1.start }.prefix(limit)
            guard !own.isEmpty else { return nil }
            return IdentifierSample(calendarID: info.id, calendarTitle: info.title,
                                    events: own.map { IdentifierSample.Entry(id: $0.id, externalID: $0.externalID, start: $0.start) })
        }
    }
    #endif

    func decideMerge(_ suggestion: MergeSuggestion, merge: Bool, always: Bool) async {
        marks.decide(suggestion, merge: merge, always: always)
        await reload()
    }

    /// Applies Tagwerk's free marks and accepted merges; returns the undecided merge suggestions. Events in
    /// `keeping` (marked as deadlines) never take part in merging, so a deadline is never hidden.
    /// `recordsMerges: false` leaves the memory of the applied merges alone (events that exist in memory only).
    private func markedEvents(_ raw: [CalendarEvent], keeping: Set<String> = [],
                              recordsMerges: Bool = true) -> ([CalendarEvent], [MergeSuggestion]) {
        let freeMarks = marks.allMarks()
        var events = raw.map { event in
            var event = event
            if let free = marks.isFree(event, marks: freeMarks) { event.isBusy = !free }
            return event
        }
        // Switching merging off ("Termine zusammenfassen") shows every event and asks nothing.
        guard settings.mergeDuplicateEvents else {
            if recordsMerges { appliedMerges = [:] }
            return (events, [])
        }
        let decisions = marks.mergeDecisions()
        var hidden = [String: MergeSuggestion]()
        var open: [MergeSuggestion] = []
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        for suggestion in TagwerkCore.mergeSuggestions(events, excluding: deadlineCalendars, excludingEventIDs: keeping) {
            switch marks.decision(for: suggestion, in: decisions) {
            case true?: hidden[suggestion.placeholderID] = suggestion
            case false?: break
            case nil: open.append(suggestion)
            }
        }
        // The kept event names the calendars of its hidden copies ("2 Kalender").
        var merges: [String: [MergeSuggestion]] = [:]
        for suggestion in hidden.values { merges[suggestion.keptID, default: []].append(suggestion) }
        if recordsMerges { appliedMerges.merge(merges) { _, new in new } }
        events = events.filter { hidden[$0.id] == nil }.map { event in
            var event = event
            event.mergedCalendarIDs = (merges[event.id] ?? []).map(\.placeholderCalendarID)
            return event
        }
        return (events, open)
    }

    // MARK: Deadline marks and preparation (plan deadline-marking, DL2 + DV1 + DL3)

    /// From a deadline calendar or marked in Tagwerk.
    func isDeadlineEvent(_ event: CalendarEvent) -> Bool {
        deadlineEventIDs.contains(event.id) || isInDeadlineCalendar(event) || deadlineMarks.isMarked(event)
    }

    /// The deadline events (deadline calendars and marked) among `events`.
    func deadlineEventIDs(among events: [CalendarEvent]) -> Set<String> {
        deadlineIDs(in: events, marked: deadlineMarks.markedIDs(in: events))
    }

    func isInDeadlineCalendar(_ event: CalendarEvent) -> Bool {
        (settings.deadlineCalendarIDs ?? []).contains(event.calendarID)
    }

    func isMarkedDeadline(_ event: CalendarEvent) -> Bool { deadlineMarks.isMarked(event) }

    /// Marks an event as a deadline in Tagwerk only; `series` marks every occurrence of a recurring event.
    func markDeadline(_ event: CalendarEvent, series: Bool) async {
        deadlineMarks.mark(event, series: series && event.isRecurring)
        await deadlinesChanged()
    }

    /// Removes the mark of the event (or its series) and dissolves the preparation links to it.
    func unmarkDeadline(_ event: CalendarEvent, undo: UndoCenter? = nil,
                        onRestore: @escaping @MainActor () async -> Void = {}) async {
        let removed = deadlineMarks.unmark(event)
        offerMarkUndo(removed, undo: undo, onRestore: onRestore)
        await deadlinesChanged()
    }

    /// "Entfernen" on a mark whose event is gone.
    func removeOrphanedMark(_ orphan: OrphanedMark, undo: UndoCenter? = nil) async {
        let removed = deadlineMarks.unmark(key: orphan.eventKey)
        offerMarkUndo(removed, undo: undo)
        await deadlinesChanged()
    }

    private func offerMarkUndo(_ removed: DeadlineMarkStore.RemovedMark?, undo: UndoCenter?,
                               onRestore: @escaping @MainActor () async -> Void = {}) {
        guard let removed, let undo else { return }
        var notice = UndoCenter.Notice(title: removed.mark.title) { [self] in
            deadlineMarks.restore(removed)
            Task {
                await self.deadlinesChanged()
                await onRestore()
            }
        }
        notice.caption = "Deadline-Markierung entfernt"
        notice.actionHint = "Markierung und Zuordnungen wiederherstellen"
        notice.symbol = "flag.slash"
        undo.show(notice)
    }

    /// "übernehmen": the mark moves to the suggested event.
    func adoptCandidate(_ orphan: OrphanedMark) async {
        guard let candidate = orphan.candidate else { return }
        deadlineMarks.adopt(orphan, candidate: candidate)
        await deadlinesChanged()
    }

    /// Events within 14 days around a vanished mark's date, to carry the mark from now on ("Termin zuordnen …").
    func reassignCandidates(for orphan: OrphanedMark) -> [CalendarEvent] {
        let margin = TimeInterval(eventReferenceTitleWindowDays * 86_400)
        let interval = DateInterval(start: max(now(), orphan.start.addingTimeInterval(-margin)),
                                    end: max(now(), orphan.start.addingTimeInterval(margin)))
        let calendars = readableCalendarIDs().map { $0.union([orphan.calendarID]) }
        return calendarStore.events(in: interval, calendarIDs: calendars).sorted { $0.start < $1.start }
    }

    /// Moves a vanished mark to an event the user picked.
    func reassignMark(_ orphan: OrphanedMark, to event: CalendarEvent) async {
        deadlineMarks.adopt(orphan, candidate: event)
        await deadlinesChanged()
    }

    /// Shows the day of `event` in "Tag" (a tap on a preparation row).
    func showDay(of event: CalendarEvent) {
        scope = .day
        jump(to: PlanDay(date: event.start, calendar: calendar))
    }

    /// The event is a deadline through a mark on its whole series.
    func isSeriesMark(_ event: CalendarEvent) -> Bool {
        deadlineMarks.mark(for: event)?.isSeries ?? false
    }

    /// Removing the mark asks first when it dissolves preparation links or covers a whole series (never silently).
    func needsUnmarkConfirmation(_ event: CalendarEvent) -> Bool {
        isSeriesMark(event) || preparationLinkCount(forDeadlineEvent: event) > 0
    }

    /// Preparation links that removing the mark of `event` would dissolve (asked before removing).
    func preparationLinkCount(forDeadlineEvent event: CalendarEvent) -> Int {
        deadlineMarks.linkCount(forMarkOf: event)
    }

    private func deadlinesChanged() async {
        await reload()
        onDeadlinesChanged?()
    }

    /// The deadline an event is, for the event sheet ("⚑ Klausur Statistik · in 9 Tagen"); `nil` for other events.
    func importantDeadline(for event: CalendarEvent) -> ImportantDeadline? {
        let day = PlanDay(date: event.start, calendar: calendar)
        return importantDeadlines(tasks: [], events: [event], deadlineCalendarIDs: Set(settings.deadlineCalendarIDs ?? []),
                                  markedEventIDs: deadlineMarks.markedIDs(in: [event]), in: day...day, calendar: calendar).first
    }

    /// Events between now and the deadline that can be linked as preparation (the deadline event itself excluded).
    func preparationCandidates(for deadline: ImportantDeadline) -> [CalendarEvent] {
        let current = now(), end = deadlineMoment(deadline)
        guard end > current else { return [] }
        // Read-only (called from view bodies): no merge pass, which would write `appliedMerges`.
        let events = calendarStore.events(in: DateInterval(start: current, end: end), calendarIDs: readableCalendarIDs())
        var seen = Set<String>()
        return events.filter { $0.id != deadline.eventID && $0.end > current && $0.start < end && seen.insert($0.id).inserted }
            .sorted { $0.start < $1.start }
    }

    /// Linked preparation events of a deadline, earlier ones included, ordered by start.
    func preparationEvents(for deadline: ImportantDeadline) -> [CalendarEvent] {
        let links = deadlineMarks.links(forDeadline: deadline.preparationKey)
        guard let first = links.map(\.start).min() else { return [] }
        let start = min(first, now()), end = deadlineMoment(deadline)
        guard end > start else { return [] }
        let events = calendarStore.events(in: DateInterval(start: start, end: end), calendarIDs: preparationCalendarIDs())
        return deadlineMarks.linkedEvents(forDeadline: deadline.preparationKey, among: events)
    }

    /// Links `event` (or, with `series`, its occurrences until the deadline) as preparation; Tagwerk only.
    func linkPreparation(_ event: CalendarEvent, to deadline: ImportantDeadline, series: Bool) async {
        deadlineMarks.link(event, toDeadline: deadline.preparationKey, title: deadline.title, until: deadlineMoment(deadline),
                           series: series && event.isRecurring)
        await reload()
    }

    /// Dissolves the link that makes `event` part of the preparation for `deadline`.
    func unlinkPreparation(_ event: CalendarEvent, from deadline: ImportantDeadline, undo: UndoCenter? = nil,
                           onRestore: @escaping @MainActor () -> Void = {}) async {
        guard let link = deadlineMarks.link(for: event, deadlineKey: deadline.preparationKey) else { return }
        let copy = DeadlineEventLink(deadlineKey: link.deadlineKey, eventKey: link.eventKey, isSeries: link.isSeries,
                                     externalID: link.externalID, calendarID: link.calendarID, title: link.title, start: link.start,
                                     deadlineTitle: link.deadlineTitle, until: link.until, createdAt: link.createdAt)
        deadlineMarks.unlink(key: link.key)
        guard let undo else { await reload(); return }
        var notice = UndoCenter.Notice(title: event.title) { [self] in
            deadlineMarks.restoreLink(copy)
            Task {
                await self.reload()
                onRestore()
            }
        }
        notice.caption = "Zuordnung gelöst"
        notice.actionHint = "Zuordnung wiederherstellen"
        notice.symbol = "link.badge.minus"
        undo.show(notice)
        await reload()
    }

    /// Whether a series link (not only this occurrence) makes `event` preparation for `deadline`.
    func isSeriesPreparation(_ event: CalendarEvent, for deadline: ImportantDeadline) -> Bool {
        deadlineMarks.link(for: event, deadlineKey: deadline.preparationKey)?.isSeries ?? false
    }

    /// The deadline a shown event prepares for (the mark "→ Klausur Statistik · in 8 Tagen").
    func preparationTarget(forEventID id: String) -> PreparationTarget? { preparationTargets[id] }

    /// The deadline behind a preparation target, if it still lies within the next 120 days.
    func deadline(for target: PreparationTarget) -> ImportantDeadline? {
        let from = PlanDay(date: min(now(), target.until), calendar: calendar)
        return deadlines(in: from...from.adding(days: 120, calendar: calendar)).first { $0.preparationKey == target.deadlineKey }
    }

    /// Deadlines after `event` (within 120 days) it can be linked to as preparation ("Zu Deadline zuordnen …").
    func linkableDeadlines(for event: CalendarEvent) -> [ImportantDeadline] {
        let from = PlanDay(date: max(event.start, now()), calendar: calendar)
        return deadlines(in: from...from.adding(days: 120, calendar: calendar))
            .filter { $0.eventID != event.id && deadlineMoment($0) > event.start }
    }

    /// All important deadlines in `range`, including events from deadline calendars and marked events.
    private func deadlines(in range: ClosedRange<PlanDay>) -> [ImportantDeadline] {
        let interval = DateInterval(start: range.lowerBound.startDate(in: calendar),
                                    end: range.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        let calendars = deadlineCalendars.union(deadlineMarks.marks().map(\.calendarID))
        let events = calendars.isEmpty ? [] : calendarStore.events(in: interval, calendarIDs: calendars)
        return importantDeadlines(tasks: taskList.items.filter { !$0.isCompleted }, events: events,
                                  deadlineCalendarIDs: deadlineCalendars, markedEventIDs: deadlineMarks.markedIDs(in: events),
                                  in: range, calendar: calendar)
    }

    /// "Nein" on the keyword card: this event is not suggested again.
    func dismissDeadlineSuggestion(_ event: CalendarEvent) async {
        deadlineMarks.dismissSuggestion(event)
        await reload()
    }

    // MARK: Time blocks (design §13.4)

    /// The day timeline as an hour grid instead of rows (switch in the day view, stored in the settings).
    var showsHourGrid: Bool {
        get { !settings.prefersTimelineList }
        set { settings.prefersTimelineList = !newValue }
    }

    /// Shared by the preview and the write so snapping and day boundaries agree.
    func movedBlockInterval(_ block: CalendarEvent, toStartMinutes: Int, on day: PlanDay) -> DateInterval {
        let dayStart = day.startDate(in: calendar)
        let length = Int(block.end.timeIntervalSince(block.start) / 60)
        let range = clampedBlock(startMinutes: snapped(minutes: toStartMinutes), duration: length, dayLength: dayLength(day))
        let start = dayStart.addingTimeInterval(TimeInterval(range.lowerBound * 60))
        return DateInterval(start: start, duration: TimeInterval(range.count * 60))
    }

    func moveBlock(_ block: CalendarEvent, toStartMinutes: Int, on day: PlanDay) async {
        let target = movedBlockInterval(block, toStartMinutes: toStartMinutes, on: day)
        do {
            _ = try calendarStore.moveBlock(id: block.id, to: target.start, end: target.end,
                                            expectedVersion: block.version)
            if PlanDay(date: block.start, calendar: calendar) != day, let taskID = resolvedLinks[block.id]?.taskID
                ?? block.url.flatMap(TaskLinkURL.parse) {
                planStore.assign(taskID, to: day)
            }
        } catch {
            lastError = TaskListModel.message(for: error)
            pendingClearToken &+= 1
        }
        await reload()
    }

    /// Changes the length of a block (snapped to 15 min, at least 15 min), keeping its start.
    func resizeBlock(_ block: CalendarEvent, minutes: Int) async {
        let day = PlanDay(date: block.start, calendar: calendar)
        let startMinutes = Int(block.start.timeIntervalSince(day.startDate(in: calendar)) / 60)
        let range = clampedBlock(startMinutes: startMinutes, duration: snapped(minutes: minutes), dayLength: dayLength(day))
        do {
            _ = try calendarStore.moveBlock(id: block.id, to: block.start,
                                            end: block.start.addingTimeInterval(TimeInterval(range.count * 60)),
                                            expectedVersion: block.version)
        } catch {
            lastError = TaskListModel.message(for: error)
            pendingClearToken &+= 1
        }
        await reload()
    }

    /// Moves the start of a block (snapped to 15 min) and keeps its end; at least 15 minutes remain.
    func resizeBlockStart(_ block: CalendarEvent, toStartMinutes: Int) async {
        let day = PlanDay(date: block.start, calendar: calendar)
        let dayStart = day.startDate(in: calendar)
        let endMinutes = Int(block.end.timeIntervalSince(dayStart) / 60)
        let startMinutes = min(max(0, snapped(minutes: toStartMinutes)), endMinutes - 15)
        do {
            _ = try calendarStore.moveBlock(id: block.id, to: dayStart.addingTimeInterval(TimeInterval(startMinutes * 60)),
                                            end: block.end, expectedVersion: block.version)
        } catch {
            lastError = TaskListModel.message(for: error)
            pendingClearToken &+= 1
        }
        await reload()
    }

    /// Views use the last reload. Actions also see writes made since that reload.
    enum BlockSource { case loaded, current }

    /// Duration of a new block for `task` on `day` (default: the shown day), see `blockMinutes`: remaining
    /// effort (the day's recurring effort for recurring reminders, else the estimate), capped by six hours and
    /// the day's largest free slot; default duration without effort.
    func suggestedBlockMinutes(for task: TaskItem, on day: PlanDay? = nil, using source: BlockSource = .current) -> Int {
        let target = day ?? anchor
        let estimate = source == .loaded ? loadedEffort(of: task, on: target) : effortMinutes(of: task, on: target)
        guard let estimate else { return settings.defaultTaskMinutes }
        let slot = days.first { $0.day == target }?.planInput.map { input in
            largestFreeSlot(input, fromMinutes: target == today ? minutes(now(), from: target.startDate(in: calendar)) : nil)
        } ?? 6 * 60
        let blocked: Int
        switch source {
        case .current:
            blocked = blockedMinutes(of: task.id, on: target)
        case .loaded:
            if recurrenceRules[task.id] != nil {
                let window = blockLookupWindow(of: task.id, on: target)
                blocked = (recurringBlocks[task.id] ?? []).reduce(0) { total, block in
                    window.contains(block.start) ? total + Int(block.duration / 60) : total
                }
            } else {
                blocked = blockedMinutesByTask[task.id] ?? 0
            }
        }
        return blockMinutes(estimate: estimate, alreadyBlocked: blocked,
                            defaultMinutes: settings.defaultTaskMinutes, largestFreeSlot: slot)
    }

    private func loadedEffort(of task: TaskItem, on day: PlanDay) -> Int? {
        guard task.recurrence != nil || recurringTaskIDs.contains(task.id) else { return task.estimateMinutes }
        guard let minutes = loadedEfforts?.minutes(for: task.id, on: day), minutes > 0 else { return nil }
        return minutes
    }

    /// Match the horizon of a live futureBlocks lookup, including long recurrence intervals.
    private func blockLookupWindow(of id: TaskID, on day: PlanDay) -> Range<Date> {
        let window = sessionWindow(of: id, on: day)
        return window.lowerBound..<min(window.upperBound, window.lowerBound.addingTimeInterval(BlockPlanner.lookahead))
    }

    /// Most pages fit in the shared session read. For distant pages, fetch only uncovered
    /// windows at reload time, sharing each read across all series on the page.
    private func recurringSessionBlocks(from all: [TaskID: [CalendarEvent]], start: Date) -> [TaskID: [DateInterval]] {
        guard !recurrenceRules.isEmpty else { return [:] }
        let covered = start..<start.addingTimeInterval(BlockPlanner.lookahead)
        let page = range
        var result = all.filter { recurrenceRules[$0.key] != nil }
            .mapValues { $0.filter { covered.contains($0.start) } }
        var missing: [Range<Date>] = []
        for id in recurrenceRules.keys {
            let first = blockLookupWindow(of: id, on: page.lowerBound).lowerBound
            let end = blockLookupWindow(of: id, on: page.upperBound).upperBound
            if first < covered.lowerBound { missing.append(first..<min(covered.lowerBound, end)) }
            if end > covered.upperBound { missing.append(max(covered.upperBound, first)..<end) }
        }
        var fetchedUntil = Date.distantPast
        for window in missing.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            var cursor = max(window.lowerBound, fetchedUntil)
            while cursor < window.upperBound {
                let extra = blocks.blocksByTask(after: cursor)
                for (id, events) in extra where recurrenceRules[id] != nil {
                    result[id, default: []] += events.filter { $0.start >= cursor && !covered.contains($0.start) }
                }
                cursor = cursor.addingTimeInterval(BlockPlanner.lookahead)
            }
            fetchedUntil = cursor
        }
        return result.mapValues { events in
            events.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
        }
    }

    /// Minutes of the task's blocks that count as work on it for `day` (default: today): for recurring
    /// reminders only the blocks of that day's occurrence (daily: that day, weekly: the six days before and
    /// that day …), otherwise the last 60 days and the future.
    func blockedMinutes(of id: TaskID, on day: PlanDay? = nil) -> Int {
        let window = sessionWindow(of: id, on: day ?? today)
        return blockedMinutes(in: blocks.futureBlocks(for: id, after: window.lowerBound), window: window)
    }

    private func blockedMinutes(in events: [CalendarEvent], window: Range<Date>) -> Int {
        events.filter { window.contains($0.start) }.reduce(0) { $0 + Int($1.end.timeIntervalSince($1.start) / 60) }
    }

    /// The period whose blocks count for `day`: the occurrence of a recurring reminder (ending with `day`),
    /// else from 60 days before today on without end.
    private func sessionWindow(of id: TaskID, on day: PlanDay) -> Range<Date> {
        if let rule = recurrenceRules[id],
           let start = TagwerkCore.sessionWindowStart(for: rule, today: day, calendar: calendar) {
            return start.startDate(in: calendar)..<day.adding(days: 1, calendar: calendar).startDate(in: calendar)
        }
        return today.adding(days: -60, calendar: calendar).startDate(in: calendar)..<Date.distantFuture
    }

    /// The effort of a task on `day` (default: today): the day's recurring effort for recurring reminders
    /// (`nil` when none is set), else the estimate.
    func effortMinutes(of task: TaskItem, on day: PlanDay? = nil) -> Int? {
        if let recurring = recurringItem(for: task, on: day ?? today) { return recurring.minutes > 0 ? recurring.minutes : nil }
        return task.estimateMinutes
    }

    private func updateSessions(open: [TaskItem], all: [TaskID: [CalendarEvent]], start: Date) {
        recurringBlocks = recurringSessionBlocks(from: all, start: start)
        var progress: [TaskID: SessionProgress] = [:]
        var blocked: [TaskID: Int] = [:]
        for task in open {
            guard let events = all[task.id] else { continue }
            let minutes = blockedMinutes(in: events, window: sessionWindow(of: task.id, on: today))
            guard minutes > 0 else { continue }
            blocked[task.id] = minutes
            if let effort = loadedEffort(of: task, on: today), effort > 0 {
                progress[task.id] = SessionProgress(blocked: minutes, estimate: effort)
            }
        }
        sessionProgress = progress
        blockedMinutesByTask = blocked
        toSchedule = sortedTasks(open.filter { progress[$0.id].map { $0.remaining >= 15 } ?? false }, calendar: calendar)
    }

    // MARK: Moving tasks between days (mockup WT1)

    /// The last move between days, for "Widerrufen".
    struct DayMove: Equatable {
        let taskID: TaskID
        let previousDay: PlanDay?
        /// Moved blocks with their former start.
        let blocks: [(id: String, start: Date)]
        /// Blocks this move created ("In den nächsten freien Block"); taking the move back deletes them.
        var createdBlockIDs: [String] = []
        var movedBlocks: Int { blocks.count }

        static func == (lhs: DayMove, rhs: DayMove) -> Bool {
            lhs.taskID == rhs.taskID && lhs.previousDay == rhs.previousDay && lhs.blocks.map(\.id) == rhs.blocks.map(\.id)
                && lhs.createdBlockIDs == rhs.createdBlockIDs
        }
    }

    private(set) var lastMove: DayMove?

    /// Sets the work day by dragging (user rule 2026-11-18): only the blocks on the former day that still lie
    /// ahead move along, at the same time, or into the next free stretch of the new day if that time is taken.
    func moveTask(_ id: TaskID, to day: PlanDay) async {
        var taken: [Range<Int>] = []
        var inputs: [PlanDay: PlanInputDay?] = [:]
        await moveTaskWithoutReload(id, to: day, taken: &taken, inputs: &inputs)
        await reload()
    }

    /// The plan of the target day for the collision check. The shown range may not contain it (the day view holds only its
    /// anchor, and a move goes to another day), so it is read like `reload()` would; the batch reads each day once.
    private func targetInput(on day: PlanDay, cache: inout [PlanDay: PlanInputDay?]) async -> PlanInputDay? {
        if let cached = cache[day] { return cached }
        let input: PlanInputDay?
        if let shown = days.first(where: { $0.day == day }) {
            input = shown.planInput
        } else {
            input = await planInputs(in: day...day).first
        }
        cache[day] = .some(input)
        return input
    }

    /// `taken` holds the stretches of the target day that blocks moved before this one already occupy; a batch passes the same
    /// array to every call, because the plan of the target day is only read again after the last move.
    private func moveTaskWithoutReload(_ id: TaskID, to day: PlanDay, taken: inout [Range<Int>],
                                       inputs: inout [PlanDay: PlanInputDay?]) async {
        guard canAssign(id, to: day) else { return }
        let previous = planStore.assignment(for: id)
        var moved: [(id: String, start: Date)] = []
        if let previous, previous != day {
            let current = now()
            let origin = previous.startDate(in: calendar)
            let originEnd = previous.adding(days: 1, calendar: calendar).startDate(in: calendar)
            for block in blocks.futureBlocks(for: id, after: max(current, origin)) where block.start < originEnd {
                let length = Int(block.end.timeIntervalSince(block.start) / 60)
                let startParts = calendar.dateComponents([.hour, .minute], from: block.start)
                let sourceWallMinutes = (startParts.hour ?? 0) * 60 + (startParts.minute ?? 0)
                var targetStart = day.date(wallMinutes: sourceWallMinutes, calendar: calendar)
                var reservedSlot: Range<Int>?
                if var input = await targetInput(on: day, cache: &inputs) {
                    // The plan input converts its wall-clock hours and lunch itself; slots count elapsed minutes.
                    let targetElapsedStart = day.elapsedMinutes(forWallMinutes: sourceWallMinutes, calendar: calendar)
                    var slot = targetElapsedStart..<(targetElapsedStart + length)
                    input.blocks += taken
                    // On today nothing may land before now, neither the kept time nor the next free stretch.
                    let fromMinutes = day == today ? minutes(current, from: day.startDate(in: calendar)) : nil
                    let free = freeGaps(input, fromMinutes: fromMinutes)
                    if !free.contains(where: { $0.contains(slot.lowerBound) && $0.upperBound >= slot.upperBound }),
                       let next = nextFreeSlot(input, after: input.elapsedHours?.startMinutes ?? 0, minutes: length,
                                               fromMinutes: fromMinutes),
                       next.count >= length {
                        slot = next
                        targetStart = day.startDate(in: calendar).addingTimeInterval(TimeInterval(slot.lowerBound * 60))
                    }
                    reservedSlot = slot
                }
                do {
                    try blocks.moveBlock(block, to: targetStart)
                    moved.append((block.id, block.start))
                    // Only a block that was written holds its stretch for the next ones.
                    if let reservedSlot { taken.append(reservedSlot) }
                } catch {
                    lastError = TaskListModel.message(for: error)
                }
            }
        }
        planStore.assign(id, to: day)
        lastMove = DayMove(taskID: id, previousDay: previous, blocks: moved)
    }

    // MARK: Planning tomorrow (plan-tomorrow, MP2)

    /// The evening entry "☾ Morgen planen" on today's capacity card.
    struct EveningEntry: Equatable {
        let day: PlanDay
        let freeMinutes: Int
        let leftCount: Int
    }

    /// Today has no working time left: a day off, or the clock has reached the end of today's work.
    private(set) var isTodayOver = false
    /// Once today is over: open tasks planned for today or due today (without a later day) and without a
    /// future time block ("Von heute übrig"). Recurring reminders are left out; their next occurrence follows.
    private(set) var leftFromToday: [TaskItem] = []
    /// The same selection before today is over: what the sheet "Unerledigtes verschieben" works on, when the capacity card
    /// offers it in the late afternoon or on an overbooked day (RO10a). Equal to `leftFromToday` once today is over.
    private(set) var openFromToday: [TaskItem] = []
    /// The next working day within five days after today (decision 5).
    private(set) var nextPlanDay: PlanDay?
    /// Today's evening line, only while today is shown and over and a working day follows.
    private(set) var eveningEntry: EveningEntry?
    /// The last "Alle auf morgen", for one "Widerrufen".
    private(set) var lastMoveGroup: [DayMove]?

    /// "Überfällig" appears today and tomorrow, not on later days (decision 3).
    func showsOverdue(on day: PlanDay) -> Bool {
        day >= today && day <= today.adding(days: 1, calendar: calendar)
    }

    /// "Von heute übrig" belongs to the next planning day only (decisions 2 and 5): tomorrow, or the next working
    /// day when tomorrow is off.
    func leftovers(on day: PlanDay) -> [TaskItem] {
        isTodayOver && day == nextPlanDay ? leftFromToday : []
    }

    /// The row button of the panel ("Heute", "Morgen", "Einplanen"): commits the task to the shown day.
    func commitToShownDay(_ id: TaskID) async {
        await assign(id, to: anchor)
    }

    /// Whether the capacity card of today offers "Unerledigtes verschieben": open tasks of today and an overbooked day or the late
    /// afternoon (`LeftoverPreview.showsLeftoverLine`). The overbooking is the one of the card (`capacity(_:)`).
    func showsLeftoverLine(overbooked: Bool) -> Bool {
        let today = self.today
        let elapsedEnd = workHours(on: today).map { today.elapsedMinutes(forWallMinutes: $0.endMinutes, calendar: calendar) } ?? 0
        return LeftoverPreview.showsLeftoverLine(leftoverCount: openFromToday.count, isOverCapacity: overbooked,
                                                 minutesOfDay: minutes(now(), from: today.startDate(in: calendar)),
                                                 workdayEndMinutes: elapsedEnd)
    }

    /// "Alle auf morgen": moves every task like `moveTask` (blocks go along) with one undo for all.
    func moveTasks(_ ids: [TaskID], to day: PlanDay) async {
        var moves: [DayMove] = []
        var taken: [Range<Int>] = []
        var inputs: [PlanDay: PlanInputDay?] = [:]
        for id in ids {
            await moveTaskWithoutReload(id, to: day, taken: &taken, inputs: &inputs)
            if let move = lastMove { moves.append(move) }
        }
        lastMove = nil
        lastMoveGroup = moves.isEmpty ? nil : moves
        await reload()
    }

    /// What "In den nächsten freien Block" did.
    struct LeftoverOutcome: Equatable {
        var placed: Int
        /// Part of `placed`: the block lies after the due day.
        var late: Int
        var unplaced: Int
        /// The tasks counted in `unplaced`, so the result can name them (RO11b).
        var unplacedTaskIDs: [TaskID] = []
    }

    /// What the target day of "Alles auf morgen" has free, for the preview of the sheet (RO9c): the same numbers as the capacity
    /// card (`planInputs`), `nil` while there are none. A day without working time is a day off.
    func leftoverTargetCapacity(on day: PlanDay) async -> (freeMinutes: Int?, isDayOff: Bool) {
        let isDayOff = (workHours(on: day)?.minutes ?? 0) == 0
        guard !isDayOff, let input = await planInputs(in: day...day).first else { return (nil, isDayOff) }
        return (input.freeMinutes, false)
    }

    /// "In den nächsten freien Block" (#163): every task gets a time block in the first free stretch from the next working
    /// day on (today only from now), up to its due day while there is room, never overlapping. One undo for all.
    func placeInFreeBlocks(_ ids: [TaskID]) async -> LeftoverOutcome {
        let tasks = ids.compactMap { id in taskList.items.first { $0.id == id && !$0.isCompleted } }
        guard !tasks.isEmpty else { return LeftoverOutcome(placed: 0, late: 0, unplaced: 0) }
        let today = self.today
        // Today plus the next five working days, looked for within the next two weeks.
        var lastDay = today
        var workingDays = 0
        for offset in 1...14 {
            let day = today.adding(days: offset, calendar: calendar)
            lastDay = day
            if (workHours(on: day)?.minutes ?? 0) > 0 { workingDays += 1 }
            if workingDays == 5 { break }
        }
        let inputs = await planInputs(in: today...lastDay)
        let firstDay = inputs.first { $0.day > today && ($0.hours?.minutes ?? 0) > 0 }?.day ?? today
        let items = tasks.map { task in
            LeftoverPlacement.Item(taskKey: task.id.key, minutes: suggestedBlockMinutes(for: task, on: firstDay),
                                   due: task.due.map { PlanDay($0) }, priority: task.priority,
                                   earliestStartDay: task.earliestStartDay)
        }
        let nowMinutes = minutes(now(), from: today.startDate(in: calendar))
        let result = LeftoverPlacement.place(tasks: items, days: inputs, nowMinutes: nowMinutes, today: today)
        var moves: [DayMove] = []
        var late = 0
        var failed = 0
        var failedIDs: [TaskID] = []
        for placed in result.placed {
            guard let task = tasks.first(where: { $0.id.key == placed.taskKey }) else { continue }
            let previous = planStore.assignment(for: task.id)
            let start = placed.day.startDate(in: calendar).addingTimeInterval(TimeInterval(placed.range.lowerBound * 60))
            do {
                let block = try blocks.createBlock(for: task, start: start, minutes: placed.range.count)
                moves.append(DayMove(taskID: task.id, previousDay: previous, blocks: [], createdBlockIDs: [block.id]))
                if placed.lateForDue { late += 1 }
            } catch {
                lastError = TaskListModel.message(for: error)
                failed += 1
                failedIDs.append(task.id)
            }
        }
        lastMove = nil
        lastMoveGroup = moves.isEmpty ? nil : moves
        await reload()
        let unplacedIDs = tasks.filter { result.unplaced.contains($0.id.key) }.map(\.id) + failedIDs
        return LeftoverOutcome(placed: moves.count, late: late, unplaced: result.unplaced.count + failed, unplacedTaskIDs: unplacedIDs)
    }

    func undoMoveGroup() async {
        guard let moves = lastMoveGroup else { return }
        lastMoveGroup = nil
        for move in moves.reversed() { await undoWithoutReload(move) }
        await reload()
    }

    /// Free time after accepting the day's block suggestions (mockup V1): every block takes its minutes. The tasks of the
    /// day without a time block take no free time, so a block that replaces one of them has nothing to give back.
    static func freeAfterAccepting(free: Int, suggestions: [PlanSuggestion]) -> Int {
        let added = suggestions.filter { $0.kind == .block }.reduce(0) { $0 + ($1.minutes ?? 0) }
        return max(0, free - added)
    }

    func clearMoveGroupUndo() {
        lastMoveGroup = nil
    }

    /// Recomputes the evening state from the real today; independent of the shown range.
    private func updateEvening(open: [TaskItem], allAssignments: [TaskID: PlanDay], recurringIDs: Set<TaskID>,
                               series: [RecurringSeries], window: CalendarEventWindow, current: Date,
                               futureBlocks: [TaskID: [CalendarEvent]]) async {
        let currentRange = range
        let today = self.today
        let nowMinutes = minutes(current, from: today.startDate(in: calendar))
        if let hours = workHours(on: today), hours.minutes > 0 {
            let elapsedEnd = today.elapsedMinutes(forWallMinutes: hours.endMinutes, calendar: calendar)
            isTodayOver = nowMinutes >= elapsedEnd
        } else {
            isTodayOver = true
        }
        nextPlanDay = (1...5).lazy.map { today.adding(days: $0, calendar: self.calendar) }
            .first { (self.workHours(on: $0)?.minutes ?? 0) > 0 }
        openFromToday = sortedTasks(open.filter { task in
            if recurringIDs.contains(task.id) { return false }
            let planned = allAssignments[task.id]
            let dueToday = task.due.map { PlanDay($0) == today } ?? false
            guard planned == today || (dueToday && (planned.map { $0 <= today } ?? true)) else { return false }
            return (futureBlocks[task.id] ?? []).isEmpty
        }, calendar: calendar)
        leftFromToday = isTodayOver ? openFromToday : []
        if scope == .day, anchor == today, isTodayOver, let next = nextPlanDay,
           let input = await planInputs(in: next...next, preloadedSeries: series, preloadedAssignments: allAssignments,
                                        window: window).first {
            guard scope == .day, anchor == today, self.range == currentRange else { return }
            eveningEntry = EveningEntry(day: next, freeMinutes: max(0, input.freeMinutes),
                                        leftCount: leftFromToday.count)
        } else {
            eveningEntry = nil
        }
    }

    func undoMove() async {
        guard let move = lastMove else { return }
        lastMove = nil
        await undo(move)
    }

    /// Takes a move back: created blocks are deleted, moved blocks go to their former start, the task to its former day.
    func undo(_ move: DayMove) async {
        await undoWithoutReload(move)
        await reload()
    }

    private func undoWithoutReload(_ move: DayMove) async {
        for id in move.createdBlockIDs {
            guard let block = calendarStore.event(id: id) else { continue }
            try? calendarStore.deleteBlock(id: block.id, expectedVersion: block.version)
        }
        for (id, start) in move.blocks {
            guard let block = calendarStore.event(id: id) else { continue }
            try? blocks.moveBlock(block, to: start)
        }
        if let previous = move.previousDay { planStore.restore(move.taskID, to: previous) } else { planStore.unassign(move.taskID) }
    }

    func clearMoveUndo() {
        lastMove = nil
    }

    // MARK: Duplicating blocks (mockup DU1)

    /// Where "Duplizieren" puts a copy (minutes of the block's day): the next free stretch after the
    /// original (with the buffer); the duration is the time still open, or the default duration when the
    /// estimate is already planned (user rule 2026-11-18).
    func duplicateTarget(for block: CalendarEvent) -> Range<Int>? {
        guard let task = linkedTask(eventID: block.id) else { return nil }
        let day = PlanDay(date: block.start, calendar: calendar)
        guard let input = days.first(where: { $0.day == day })?.planInput else { return nil }
        let dayStart = day.startDate(in: calendar)
        let remaining = effortMinutes(of: task, on: day).map { $0 - blockedMinutes(of: task.id, on: day) } ?? 0
        let length = remaining >= 15 ? suggestedBlockMinutes(for: task, on: day) : settings.defaultTaskMinutes
        return nextFreeSlot(input, after: minutes(block.end, from: dayStart), minutes: length,
                            fromMinutes: day == today ? minutes(now(), from: dayStart) : nil)
    }

    func duplicateBlock(_ block: CalendarEvent) async {
        guard let task = linkedTask(eventID: block.id), let target = duplicateTarget(for: block) else { return }
        let dayStart = PlanDay(date: block.start, calendar: calendar).startDate(in: calendar)
        // The copy inherits the alarms of the original, also an empty list (a block without an alarm stays without one, whatever
        // the default for time blocks says). Fixed moments are left out: on a copy at another time they make no sense.
        let inheritedAlarms = calendarStore.alarms(ofEvent: block.id).filter { offset in
            if case .absolute = offset { return false }
            return true
        }
        do {
            lastDuplicate = try blocks.createBlock(for: task, start: dayStart.addingTimeInterval(TimeInterval(target.lowerBound * 60)),
                                                   minutes: target.count, alarms: inheritedAlarms)
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
    }

    func undoDuplicate() async {
        guard let copy = lastDuplicate else { return }
        lastDuplicate = nil
        await deleteBlock(copy)
    }

    func clearDuplicateUndo() {
        lastDuplicate = nil
    }

    /// Deletes a block; the task keeps its planned day.
    @discardableResult
    func deleteBlock(_ block: CalendarEvent) async -> Bool {
        let deleted: Bool
        do {
            try calendarStore.deleteBlock(id: block.id, expectedVersion: block.version)
            deleted = true
        } catch {
            lastError = TaskListModel.message(for: error)
            deleted = false
        }
        await reload()
        return deleted
    }

    /// Free stretches of the day for dropping tasks (today from now on), around events, blocks, lunch and buffer.
    func gaps(for plan: DayPlan) -> [Range<Int>] {
        guard let wallHours = workHours(on: plan.day) else { return [] }
        let hours = elapsedWorkHours(wallHours, on: plan.day)
        let busy = busyIntervals(events: plan.events + plan.blocks, on: plan.day, calendar: calendar, excluding: [])
            + plan.travel.map(\.range)
        let lunch = lunch(on: plan.day).flatMap { elapsedRange($0, on: plan.day) }
        let from = plan.day == today ? minutes(now(), from: plan.day.startDate(in: calendar)) : nil
        return freeGaps(hours: hours, busy: busy, lunch: lunch, buffer: settings.bufferMinutes, from: from)
    }

    private func elapsedWorkHours(_ hours: WorkHours, on day: PlanDay) -> WorkHours {
        WorkHours(
            startMinutes: day.elapsedMinutes(forWallMinutes: hours.startMinutes, calendar: calendar),
            endMinutes: day.elapsedMinutes(forWallMinutes: hours.endMinutes, calendar: calendar)
        )
    }

    private func elapsedRange(_ range: Range<Int>, on day: PlanDay) -> Range<Int>? {
        let start = day.elapsedMinutes(forWallMinutes: range.lowerBound, calendar: calendar)
        let end = day.elapsedMinutes(forWallMinutes: range.upperBound, calendar: calendar)
        return start < end ? start..<end : nil
    }

    private func dayLength(_ day: PlanDay) -> Int {
        Int(day.adding(days: 1, calendar: calendar).startDate(in: calendar).timeIntervalSince(day.startDate(in: calendar)) / 60)
    }

    // MARK: Events in all calendars (design §13.10)

    var writableCalendars: [ListInfo] { calendarStore.writableCalendars() }

    func calendarTitle(_ id: String) -> String? {
        calendarStore.eventCalendars().first { $0.id == id }?.title
    }

    enum Overlap: Equatable {
        case none
        case one(String)
        case several(Int)

        var fitText: String {
            switch self {
            case .none: String(localized: "passt in die freie Zeit")
            case .one(let title): String(localized: "überschneidet „\(title)“")
            case .several(let count): String(localized: "überschneidet \(count) Termine")
            }
        }
    }

    /// Timed events that overlap the given time, for "passt in die freie Zeit" or "überschneidet …".
    func overlap(start: Date, end: Date, excluding eventID: String?) -> Overlap {
        let interval = DateInterval(start: start, end: max(start, end))
        let overlapping = calendarStore.events(in: interval, calendarIDs: nil)
            .filter { !$0.isAllDay && $0.id != eventID && $0.start < end && $0.end > start }
        switch overlapping.count {
        case 0: return .none
        case 1: return .one(overlapping[0].title)
        default: return .several(overlapping.count)
        }
    }

    /// The alarms of an event (one occurrence for a series), shown in the event editor.
    func alarms(ofEvent id: String) -> [ReminderOffset] { calendarStore.alarms(ofEvent: id) }

    /// The reminders a new event starts with in the editor ("Termine" in the default reminders).
    func defaultEventReminders(isAllDay: Bool) -> [ReminderOffset] {
        settings.reminderDefaults.offsets(for: .event, isAllDay: isAllDay)
    }

    /// New events go to the plan calendar unless the user picks another one.
    var defaultEventCalendarID: String? { calendarStore.planCalendar(id: settings.planCalendarID)?.id }

    @discardableResult
    func containsCopy(_ draft: EventDraft) -> Bool {
        let interval = DateInterval(start: draft.start, duration: 60)
        return calendarStore.events(in: interval, calendarIDs: [draft.calendarID]).contains {
            $0.start == draft.start && $0.end == draft.end && $0.title == draft.title && !$0.isCancelled
        }
    }

    func createEvent(_ draft: EventDraft) async -> CalendarEvent? {
        var created: CalendarEvent?
        do {
            created = try calendarStore.createEvent(draft)
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
        return created
    }

    func updateEvent(_ event: CalendarEvent, with draft: EventDraft, span: EventSpan) async {
        do {
            _ = try calendarStore.updateEvent(id: event.id, with: draft, span: span, expectedVersion: event.version)
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
    }

    func deleteEvent(_ event: CalendarEvent, span: EventSpan) async {
        do {
            try calendarStore.deleteEvent(id: event.id, span: span, expectedVersion: event.version)
        } catch {
            lastError = TaskListModel.message(for: error)
        }
        await reload()
    }

    // MARK: Events for the assistant (issue #118): errors go back to the model instead of `lastError`.

    var eventCalendars: [ListInfo] { calendarStore.eventCalendars() }

    func event(id: String) -> CalendarEvent? { calendarStore.event(id: id) }

    func createEventReportingErrors(_ draft: EventDraft) async throws -> CalendarEvent {
        let created = try calendarStore.createEvent(draft)
        await reload()
        return created
    }

    func updateEventReportingErrors(_ event: CalendarEvent, with draft: EventDraft, span: EventSpan) async throws -> CalendarEvent {
        let updated = try calendarStore.updateEvent(id: event.id, with: draft, span: span, expectedVersion: event.version)
        await reload()
        return updated
    }

    func deleteEventReportingErrors(_ event: CalendarEvent, span: EventSpan) async throws {
        try calendarStore.deleteEvent(id: event.id, span: span, expectedVersion: event.version)
        await reload()
    }

    /// "Getrennt anzeigen": undoes the merges into this event, so its copies appear again.
    func showSeparately(_ event: CalendarEvent) async {
        for suggestion in appliedMerges[event.id] ?? [] {
            marks.decide(suggestion, merge: false, always: false)
        }
        await reload()
    }

    func cancelBlockDecision() {
        pendingBlockDecision = nil
    }

    func unassign(_ id: TaskID) async {
        planStore.unassign(id)
        await reload()
    }

    func setDayOverride(_ value: DayOverride?, on day: PlanDay) {
        planStore.setOverride(value, on: day)
    }

    /// The day an "Einplanen" option stands for, using the same rules as rescheduling.
    func planDay(for option: RescheduleOption) -> PlanDay {
        PlanDay(rescheduled(nil, option: option, now: now(), calendar: calendar))
    }

    func workHours(on day: PlanDay) -> WorkHours? {
        TagwerkCore.workHours(on: day, schedule: settings.weekSchedule, overrides: planStore.overrides(in: day...day),
                              calendar: calendar)
    }

    func clearError() {
        lastError = nil
    }

    // MARK: Private

    /// Repeating tasks whose effort is reserved: reminders with a rule (read from Reminders, all lists) and open
    /// tasks of other sources with a repetition (local tasks). A reminder counts once even when the task list
    /// carries its rule too.
    private func recurringSeries(open: [TaskItem]) async -> [RecurringSeries] {
        recurringSeries(open: open, reminders: await planningReminders())
    }

    private func recurringSeries(open: [TaskItem], reminders: [ReminderRecord]) -> [RecurringSeries] {
        let fromReminders = reminders.compactMap { record in
            record.recurrence.map { RecurringSeries(id: TaskID(source: .reminders, rawValue: record.id), title: record.title, recurrence: $0) }
        }
        let others = open.compactMap { task in
            task.id.source == .reminders ? nil : task.recurrence.map { RecurringSeries(id: task.id, title: task.title, recurrence: $0) }
        }
        var seen: Set<TaskID> = []
        return (fromReminders + others).filter { seen.insert($0.id).inserted }
    }

    private func dayPlan(_ day: PlanDay, events: [CalendarEvent], links taskLinks: [String: TaskID], deadlines: [ImportantDeadline],
                         assignments: [TaskID: PlanDay], overrides: [PlanDay: DayOverride],
                         lunches: [PlanDay: (startMinutes: Int, minutes: Int)], tasksByID: [TaskID: TaskItem],
                         series: [RecurringSeries], recurringIDs: Set<TaskID>, open: [TaskItem],
                         allAssignments: [TaskID: PlanDay], deadlineIDs: Set<String>,
                         effortSnapshot: RecurringEffortStore.Snapshot, occurrencesByTask: [TaskID: Set<PlanDay>],
                         travelOverrides: [TravelOverride], includeTravel: Bool) -> DayPlan {
        // A deadline event linked to a task is the task's anchor (AI, event sheet), not work on it: it stays an event,
        // counts as busy and is no time block (decision 5, plan deadline-marking Task 10).
        let links = taskLinks.filter { !deadlineIDs.contains($0.key) }
        let start = day.startDate(in: calendar)
        let end = day.adding(days: 1, calendar: calendar).startDate(in: calendar)
        let dayEvents = events.filter { $0.end > start && $0.start < end }.sorted { $0.start < $1.start }
        let linkedEvents = dayEvents.filter { links[$0.id] != nil && !$0.isAllDay }
        let tasksWithBlocks = Set(linkedEvents.compactMap { links[$0.id] })
        // Tasks with a time block on this day appear in the timeline only, not as "planned without time".
        let assigned = assignments.filter { $0.value == day && !tasksWithBlocks.contains($0.key) }
            .compactMap { tasksByID[$0.key] }
        let assignedSorted = sortedTasks(assigned, calendar: calendar)

        // Due on this day (today or later) and not committed to a day from today on; an assignment before
        // today is stale and does not count (plan-tomorrow, F1, decision 11).
        let openToday = day >= today
            ? sortedTasks(open.filter { task in
                allAssignments[task.id] != day && !tasksWithBlocks.contains(task.id)
                    && task.due.map { PlanDay($0) == day } == true
                    && (allAssignments[task.id].map { $0 < today } ?? true)
            }, calendar: calendar)
            : []

        // Time blocks go to the capacity as intervals: overlapping blocks count once and blocks outside the working
        // hours use no free time. Tasks without a block use no free time either; the capacity only reports their effort.
        let blockIntervals = linkedEvents.compactMap { event -> Range<Int>? in
            let from = max(0, minutes(event.start, from: start)), to = min(minutes(end, from: start), minutes(event.end, from: start))
            return from < to ? from..<to : nil
        }
        var untimedPlanned = 0
        var untimedCount = 0
        var estimated = 0
        var counted: [String: Int] = [:]
        for task in assignedSorted + openToday where !tasksWithBlocks.contains(task.id) {
            // Repeating tasks count only through their time blocks; the effort they reserve takes no time (decision KA3).
            if recurringIDs.contains(task.id) { continue }
            let minutes = task.estimateMinutes ?? settings.defaultTaskMinutes
            if task.estimateMinutes == nil { estimated += 1 }
            untimedPlanned += minutes
            untimedCount += 1
            counted[task.id.key, default: 0] += minutes
        }
        let wallHours = TagwerkCore.workHours(on: day, schedule: settings.weekSchedule, overrides: overrides, calendar: calendar)
        let elapsedHours = wallHours.map { elapsedWorkHours($0, on: day) }
        let lunchValue = lunches[day] ?? (settings.lunchStartMinutes, settings.lunchDurationMinutes)
        let wallLunch = lunchValue.minutes > 0 ? lunchValue.startMinutes..<(lunchValue.startMinutes + lunchValue.minutes) : nil
        let elapsedLunch = wallLunch.flatMap { elapsedRange($0, on: day) }
        let linkedIDs = Set(links.keys).union(copiesOfLinked(dayEvents, links: links))
        let travel = travelSegments(for: day, events: dayEvents, overrides: travelOverrides, includeTravel: includeTravel)
        var input = CapacityInput(
            hours: elapsedHours,
            lunchStartMinutes: elapsedLunch?.lowerBound ?? 0, lunchMinutes: elapsedLunch?.count ?? 0,
            bufferMinutes: settings.bufferMinutes,
            busyIntervals: busyIntervals(events: dayEvents, on: day, calendar: calendar, excluding: linkedIDs),
            untimedPlannedMinutes: untimedPlanned, estimatedCount: estimated, travelIntervals: travel.map(\.range),
            blockIntervals: blockIntervals, untimedCount: untimedCount
        )
        let planInput = PlanInputDay(
            day: day, hours: wallHours, lunch: wallLunch, events: dayEvents, linkedEventIDs: linkedIDs,
            deadlineCalendarIDs: Set(settings.deadlineCalendarIDs ?? []),
            blocks: blockIntervals, untimedPlannedMinutes: untimedPlanned,
            bufferMinutes: settings.bufferMinutes, calendar: calendar, countedTaskMinutes: counted,
            deadlineEventIDs: deadlineIDs, travel: travel.map(\.range)
        )
        if day == today { input.nowMinutes = minutes(now(), from: start) }
        let pastDue = Set(assigned.filter { task in task.due.map { PlanDay($0) < day } ?? false }.map(\.id))
        let recurring = series.compactMap { item -> RecurringItem? in
            guard occurrencesByTask[item.id]?.contains(day) == true,
                  let minutes = effortSnapshot.minutes(for: item.id, on: day), minutes > 0 else { return nil }
            return RecurringItem(taskID: item.id, title: item.title, minutes: minutes, isDone: effortSnapshot.isDone(task: item.id, day: day))
        }
        // Merging only affects the display; capacity above used every event (overlaps are unified).
        // Merged copies were removed in `markedEvents` (only after the user's answer, design §13.15 M1).
        let shown = dayEvents
        let copies = calendarCopyIDs(in: shown)
        var sources: [String: String] = [:]
        if !copies.isEmpty {
            let names = Dictionary(calendarStore.eventCalendars().map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
            for event in shown where copies.contains(event.id) { sources[event.id] = names[event.calendarID] }
        }
        return DayPlan(day: day, capacity: capacity(input), capacityInput: input, deadlines: deadlines.filter { $0.day == day },
                       events: shown.filter { links[$0.id] == nil }, blocks: shown.filter { links[$0.id] != nil && !$0.isAllDay },
                       assigned: assignedSorted, openToday: openToday, links: links.filter { id, _ in linkedEvents.contains { $0.id == id } },
                       isPastDue: pastDue, recurring: recurring, planInput: planInput, isPast: day < today, travel: travel,
                       copySources: sources)
    }

    /// Unlinked copies (same title and time in another calendar) of linked events: their time is already
    /// counted as the task's planned load (design §13.11).
    func copiesOfLinked(_ events: [CalendarEvent], links: [String: TaskID]) -> Set<String> {
        let linked = events.filter { links[$0.id] != nil }
        return Set(events.filter { event in
            links[event.id] == nil && linked.contains {
                $0.calendarID != event.calendarID && $0.start == event.start && $0.end == event.end
                    && $0.isAllDay == event.isAllDay
                    && $0.title.lowercased().split(whereSeparator: \.isWhitespace) == event.title.lowercased().split(whereSeparator: \.isWhitespace)
            }
        }.map(\.id))
    }

    func minutes(_ date: Date, from dayStart: Date) -> Int {
        Int(date.timeIntervalSince(dayStart) / 60)
    }

    /// Deadlines from the shown day over the next 14 days: deadline calendars, marked events (also from calendars that
    /// are not shown) and tasks. Also updates the preparation sums and the keyword suggestions (DL3) of that window.
    private func loadUpcomingDeadlines(open: [TaskItem], window: CalendarEventWindow) -> [ImportantDeadline] {
        let state = upcomingState(from: anchor, open: open, refreshesLinks: true, window: window)
        deadlineSuggestions = state.suggestions
        preparation = state.preparation
        return state.deadlines
    }

    /// The deadline card state of the page of `day`: deadlines over the next 14 days, keyword suggestions and
    /// preparation sums. Changes nothing in the model; `refreshesLinks` also keeps the titles and moments on the
    /// preparation links current (the shown page only).
    private func upcomingState(from day: PlanDay, open: [TaskItem], refreshesLinks: Bool, window: CalendarEventWindow?)
        -> (deadlines: [ImportantDeadline], suggestions: [CalendarEvent], preparation: [String: PreparationSummary]) {
        let range = day...day.adding(days: 13, calendar: calendar)
        let interval = DateInterval(start: range.lowerBound.startDate(in: calendar),
                                    end: range.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        let readable = readableCalendarIDs()
        let markCalendars = Set(deadlineMarks.marks().map(\.calendarID))
        let ids = readable.map { $0.union(deadlineCalendars).union(markCalendars) }
        let events = self.events(in: interval, calendarIDs: ids, window: window)
        let marked = deadlineMarks.markedIDs(in: events)
        let deadlines = importantDeadlines(tasks: open, events: events, deadlineCalendarIDs: deadlineCalendars,
                                           markedEventIDs: marked, in: range, calendar: calendar)
        let current = now()
        // Time blocks and events linked to a task carry task titles ("Abgabe …"); they are work, not deadlines.
        let linked = Set(resolveLinks(events: events, tasks: open, manual: blocks.links.manualLinks()).map(\.eventID))
        let suggestionCandidates = events.filter { event in
            event.end > current && (readable?.contains(event.calendarID) ?? true)
                && event.url.flatMap(TaskLinkURL.parse) == nil && !linked.contains(event.id)
        }
        let suggestions = TagwerkCore.deadlineSuggestions(
            events: suggestionCandidates, excludingEventIDs: marked.union(deadlineMarks.dismissedSuggestionIDs()),
            excludingCalendarIDs: deadlineCalendars.union(settings.planCalendarID.map { [$0] } ?? []))
        return (deadlines, suggestions, preparationSummaries(for: deadlines, refreshesLinks: refreshesLinks, window: window))
    }

    /// Preparation sums of the deadlines that have linked events; keeps title and moment on their links current.
    private func preparationSummaries(for deadlines: [ImportantDeadline], refreshesLinks: Bool = true,
                                      window: CalendarEventWindow? = nil) -> [String: PreparationSummary] {
        let links = deadlineMarks.allLinks()
        let keys = Set(links.map(\.deadlineKey))
        let linked = deadlines.filter { keys.contains($0.preparationKey) }
        guard !linked.isEmpty else { return [:] }
        if refreshesLinks {
            for deadline in linked {
                deadlineMarks.refreshDeadline(key: deadline.preparationKey, title: deadline.title, until: deadlineMoment(deadline))
            }
        }
        let current = now()
        let end = linked.map(deadlineMoment).max() ?? current
        guard end > current else { return [:] }
        let events = self.events(in: DateInterval(start: current, end: end), calendarIDs: preparationCalendarIDs(), window: window)
        var result: [String: PreparationSummary] = [:]
        for deadline in linked {
            let prepared = deadlineMarks.linkedEvents(forDeadline: deadline.preparationKey, among: events)
            result[deadline.preparationKey] = preparationSummary(prepared, now: current, deadline: deadlineMoment(deadline))
        }
        return result
    }

    /// Calendars preparation events come from: the read calendars plus those of existing links; `nil` for all.
    private func preparationCalendarIDs() -> Set<String>? {
        readableCalendarIDs().map { $0.union(deadlineMarks.allLinks().map(\.calendarID)) }
    }

    /// Deadline calendar events and marked events among `events`.
    private func deadlineIDs(in events: [CalendarEvent], marked: Set<String>) -> Set<String> {
        let deadlineCalendars = Set(settings.deadlineCalendarIDs ?? [])
        return marked.union(events.filter { deadlineCalendars.contains($0.calendarID) }.map(\.id))
    }

    /// Finds the marks of today and later again (±14 days around each), follows moved events and returns the marks that
    /// are gone. Only calendars EventKit lists take part: without calendar access every mark stays as it is.
    private func resolveDeadlineMarks() -> [OrphanedMark] {
        guard calendarStore.calendarAccessState == .fullAccess else { return [] }
        let marks = deadlineMarks.marks()
        guard !marks.isEmpty else { return [] }
        let listed = Set(calendarStore.eventCalendars().map(\.id))
        let calendars = Set(marks.map(\.calendarID)).intersection(listed)
        guard !calendars.isEmpty else { return [] }
        let todayStart = today.startDate(in: calendar)
        let margin = TimeInterval(eventReferenceTitleWindowDays * 86_400)
        let upcoming = marks.filter { !$0.isSeries && $0.start >= todayStart }
        var lower = todayStart.addingTimeInterval(-margin)
        var upper = todayStart.addingTimeInterval(60 * 86_400)
        if let last = upcoming.map(\.start).max() { upper = max(upper, last.addingTimeInterval(margin)) }
        if let first = upcoming.map(\.start).min() { lower = max(lower, min(todayStart, first.addingTimeInterval(-margin))) }
        let window = DateInterval(start: lower, end: max(upper, lower))
        let events = calendarStore.events(in: window, calendarIDs: calendars)
        let resolution = deadlineMarks.resolve(events: events, readCalendarIDs: calendars, window: window, now: now())
        return resolution.orphans.filter { $0.start >= todayStart }
    }

    /// The moment a deadline falls due: its time, else the end of its day.
    func deadlineMoment(_ deadline: ImportantDeadline) -> Date {
        deadline.time ?? deadline.day.adding(days: 1, calendar: calendar).startDate(in: calendar)
    }

    /// The event a search hit stands for, read the way "Planen" reads its days: the day of the hit in the readable
    /// calendars, so the opened event carries the ID that links and deadline marks expect. `nil` when it changed.
    func resolveEvent(matching hit: CalendarEvent) -> CalendarEvent? {
        let day = PlanDay(date: hit.start, calendar: calendar)
        let interval = DateInterval(start: day.startDate(in: calendar),
                                    end: day.adding(days: 1, calendar: calendar).startDate(in: calendar))
        return SearchEventResolver.resolve(hit, among: calendarStore.events(in: interval, calendarIDs: readableCalendarIDs()))
    }

    /// Selected calendars plus plan and deadline calendars; `nil` (all) when nothing is selected.
    func readableCalendarIDs() -> Set<String>? {
        guard let selected = settings.selectedCalendarIDs else { return nil }
        var ids = Set(selected)
        if let plan = settings.planCalendarID { ids.insert(plan) }
        ids.formUnion(settings.deadlineCalendarIDs ?? [])
        return ids
    }

    /// Drops assignments of tasks that are gone, but only for sources that loaded completely:
    /// an offline or failing source must not lose its plan (design §11.8, Review Focus 4).
    private func pruneAssignments(open: [TaskItem]) {
        let loaded = Set(taskList.sourceStates.filter { $0.value == .loaded }.map(\.key))
        let everything = PlanDay(year: 1, month: 1, day: 1)...PlanDay(year: 9999, month: 12, day: 31)
        let keep = Set(open.map(\.id)).union(planStore.assignments(in: everything).keys.filter { !loaded.contains($0.source) })
        // Whatever the reload drops with a completed task must come back with "Rückgängig". The reload can run at any moment (the plan
        // view reloads when the list changes, EventKit reports changes), also before the completion has reported itself, so the
        // snapshot is taken here, where the day is deleted, and not when the completion is reported.
        let removed = planStore.prune(keeping: keep)
        pruneLoads(open: open, loadedSources: loaded)
        guard !removed.isEmpty else { return }
        let at = now()
        droppedAssignments.removeAll { dropped in removed[dropped.id] != nil || at.timeIntervalSince(dropped.at) > Self.droppedAssignmentLifetime }
        droppedAssignments += removed.map { (id: $0.key, day: $0.value, at: at) }
        if droppedAssignments.count > Self.droppedAssignmentLimit {
            droppedAssignments.removeFirst(droppedAssignments.count - Self.droppedAssignmentLimit)
        }
    }

    /// Drops the ratings of tasks that are gone, with the same guard as the planned days: a source that did not load completely keeps
    /// its ratings. What goes is kept for a short while, so "Rückgängig" after a completion brings the rating back with the task.
    private func pruneLoads(open: [TaskItem], loadedSources: Set<TaskSource>) {
        let keep = Set(open.map(\.id)).union(taskLoads.all().keys.filter { !loadedSources.contains($0.source) })
        let removed = taskLoads.prune(keeping: keep)
        let at = now()
        droppedLoads = droppedLoads.filter { id, dropped in removed[id] == nil && at.timeIntervalSince(dropped.at) <= Self.droppedAssignmentLifetime }
        for (id, value) in removed { droppedLoads[id] = (value, at) }
        if droppedLoads.count > Self.droppedAssignmentLimit {
            let oldest = droppedLoads.sorted { $0.value.at < $1.value.at }.prefix(droppedLoads.count - Self.droppedAssignmentLimit)
            for (id, _) in oldest { droppedLoads[id] = nil }
        }
    }

    private func weekStart(of day: PlanDay) -> PlanDay { Self.weekStart(of: day, calendar: calendar) }

    private static func weekStart(of day: PlanDay, calendar: Calendar) -> PlanDay {
        let start = calendar.dateInterval(of: .weekOfYear, for: day.startDate(in: calendar))?.start ?? day.startDate(in: calendar)
        return PlanDay(date: start, calendar: calendar)
    }
}
