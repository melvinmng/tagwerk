import Foundation
import Observation
import TagwerkCore

/// The count of one remote source stays independent of the other service's connection and errors.
enum RemoteClosed: Equatable {
    case notConnected, loading
    /// The number of issues that were added.
    case counted(Int)
    case unavailable

    var jiraSummary: String {
        switch self {
        case .notConnected: ""
        case .loading: String(localized: "Jira wird geladen …")
        case .counted(let count): String(localized: "In Jira gelöst: \(count)")
        case .unavailable: String(localized: "Jira ist gerade nicht erreichbar.")
        }
    }

    func addingJira(to text: String) -> String {
        self == .notConnected ? text : text + "\n" + jiraSummary
    }
}

/// The daily routines of "Planen" and "Erfassen" (phase 7): which sheet is open, the evening line, the evening wrap-up.
/// Everything is calculated from the stores; nothing here reaches the network.
@MainActor
@Observable
final class RoutinesModel {
    /// The sheet a card, a row, a notification or a link opened; held by `RootView`, so all of them open the same one.
    enum Sheet: Identifiable, Equatable {
        case start(PlanDay)
        case evening(PlanDay)
        /// "Unerledigtes verschieben" from the capacity card of today.
        case leftover
        /// The guided weekly planning (#164).
        case week
        case resumeWeek(PlanDay)
        /// The card of the daily advice (#364).
        case advice
        case recallStudy
        case plannedCards([UUID], minutes: Int)

        var id: String {
            switch self {
            case .start(let day): "start-\(day.dayKey)"
            case .evening(let day): "evening-\(day.dayKey)"
            case .leftover: "leftover"
            case .week: "week"
            case .resumeWeek(let day): "week-\(day.dayKey)"
            case .advice: "advice"
            case .recallStudy: "recallStudy"
            case .plannedCards: "plannedCards"
            }
        }
    }

    /// "Heute" of the evening sheet.
    struct DayReview: Equatable {
        var tasksDone: Int
        var tasksTotal: Int
        var habits: HabitCounter?
        var focus: HabitCounter?
        /// Whether the GitHub issues closed that day are part of `tasksDone` and `tasksTotal`.
        var gitHub: RemoteClosed = .notConnected
        var jira: RemoteClosed = .notConnected
    }

    /// The line in the capacity card of "Planen".
    struct EveningLine: Equatable {
        var bedtimeMinutes: Int
        var checked: Int
        var total: Int
        var isDone: Bool
    }

    var sheet: Sheet?
    /// Bumped by every change of the stores this model shows, so views follow.
    private(set) var revision = 0

    let store: RoutineStore
    let planning: PlanningModel
    let taskList: TaskListModel
    let habits: HabitsModel
    let settings: AppSettings
    let calendar: Calendar
    @ObservationIgnored private let completedCount: (DateInterval) async -> Int
    /// The counter of the GitHub issues closed within an interval, or `nil` while GitHub is not connected. Asked at every
    /// use, because GitHub can be connected (or signed out) while the app runs.
    @ObservationIgnored private let jiraClosedCount: @MainActor () -> (@MainActor (DateInterval) async throws -> Int)?
    @ObservationIgnored private let closedIssueCount: @MainActor () -> (@MainActor (DateInterval) async throws -> Int)?
    @ObservationIgnored private let now: () -> Date
    /// Whether a task is an occurrence of a recurring reminder (not selectable as focus); defaults to the plan's list.
    @ObservationIgnored private let isRecurringOverride: ((TaskItem) -> Bool)?
    /// Called after a point of the evening checklist was checked or unchecked on a routine day; the app keeps the evening
    /// reminders in line with it.
    @ObservationIgnored var onChecklistToggled: ((_ id: UUID, _ day: PlanDay, _ isChecked: Bool) async -> Void)?
    /// The overview shown in the morning card; refreshed by the card.
    private(set) var cardOverview: Overview?

    init(store: RoutineStore, planning: PlanningModel, taskList: TaskListModel, habits: HabitsModel, settings: AppSettings,
         completedCount: @escaping (DateInterval) async -> Int, calendar: Calendar = .tagwerk, now: @escaping () -> Date = Date.init,
         isRecurring: ((TaskItem) -> Bool)? = nil,
         closedIssueCount: @escaping @MainActor () -> (@MainActor (DateInterval) async throws -> Int)? = { nil },
         jiraClosedCount: @escaping @MainActor () -> (@MainActor (DateInterval) async throws -> Int)? = { nil }) {
        self.jiraClosedCount = jiraClosedCount
        self.closedIssueCount = closedIssueCount
        self.isRecurringOverride = isRecurring
        self.store = store
        self.planning = planning
        self.taskList = taskList
        self.habits = habits
        self.settings = settings
        self.completedCount = completedCount
        self.calendar = calendar
        self.now = now
        syncFocusToPlan()
    }

    var today: PlanDay { PlanDay(date: now(), calendar: calendar) }

    /// The day the evening wrap-up belongs to right now (rule 10).
    var eveningDay: PlanDay { RoutineSchedule.routineDay(at: now(), calendar: calendar) }

    // MARK: Opening

    /// `nil`: today.
    func openStart(_ day: PlanDay? = nil) { sheet = .start(day ?? today) }

    /// `nil`: the evening day (before 04:00 that is yesterday).
    func openEvening(_ day: PlanDay? = nil) { sheet = .evening(day ?? eveningDay) }

    func openLeftover() { sheet = .leftover }

    /// Only a successful handoff from the wizard sets this. The saved reflection is read again on return.
    private(set) var weekToResume: PlanDay?

    func pauseWeek(_ week: PlanDay) { weekToResume = week }

    func resumeWeek() {
        guard let weekToResume else { return }
        sheet = .resumeWeek(weekToResume)
        self.weekToResume = nil
    }

    func openWeek() {
        weekToResume = nil
        sheet = .week
    }

    /// "Unerledigtes verschieben" is offered in the wrap-up of the real today only (#163). After midnight the wrap-up still
    /// belongs to yesterday; the leftovers the planning knows then are those of the new day, so nothing is offered.
    func offersLeftover(for day: PlanDay) -> Bool {
        day == today && !planning.leftFromToday.isEmpty
    }

    func closeSheet() { sheet = nil }

    // MARK: Day values

    func value(_ day: PlanDay) -> RoutineDayValue { store.day(day) }

    /// The days with gratitude and their entries (the folder "Tagesstart" lists the days that have no note).
    func gratitudeDays() -> [PlanDay: [String]] { store.gratitudeDays() }

    func checklist() -> [ChecklistItem] { store.checklist() }

    func toggleItem(_ id: UUID, on day: PlanDay) {
        var isChecked = false
        store.update(day) { value in
            if value.checkedItemIDs.contains(id) {
                value.checkedItemIDs.remove(id)
            } else {
                value.checkedItemIDs.insert(id)
                isChecked = true
            }
        }
        revision += 1
        // The evening reminders follow the check: a checked point must not remind on that evening any more.
        if let hook = onChecklistToggled { Task { await hook(id, day, isChecked) } }
    }

    /// Writes the day the sheet was opened for, not the day the clock shows now (rule 10, review focus 1).
    func finishEvening(_ day: PlanDay) {
        store.update(day) { $0.closeCompletedAt = now() }
        revision += 1
        sheet = nil
    }

    // MARK: Tasks of a day

    /// Open tasks of a day for the review (rule 12).
    func tasks(of day: PlanDay) -> [TaskItem] {
        let planned = Set(planning.planStore.assignments(in: day...day).filter { $0.value == day }.keys)
        let recurring = Set(taskList.items.filter(isRecurring).map(\.id))
        // Resting waiting tasks are no focus candidates and no part of the overview or the review.
        return FocusRules.candidates(taskList.activeItems, plannedToday: planned, blockedToday: planning.taskIDsWithBlocks(on: day),
                                     recurring: recurring, today: day, calendar: calendar)
    }

    // MARK: Evening

    /// "Aufgaben erledigt e von n": completions of the day from reminders and local tasks plus the open tasks of the day.
    /// The GitHub issues closed that day come afterwards from `addingClosedIssues(to:day:)`, so the sheet shows these
    /// numbers at once; the review says with `gitHub` whether that step follows.
    func dayReview(_ day: PlanDay) async -> DayReview {
        let done = await completedCount(interval(of: day))
        let marks = store.focusMarks(on: day)
        let focus = marks.isEmpty ? nil : HabitCounter(done: marks.filter { $0.doneAt != nil }.count, total: marks.count)
        return DayReview(tasksDone: done, tasksTotal: done + tasks(of: day).count, habits: habits.counter(on: day), focus: focus,
                         gitHub: closedIssueCount() == nil ? .notConnected : .loading,
                         jira: jiraClosedCount() == nil ? .notConnected : .loading)
    }

    /// The review with the closed issues of the day added to done and total (done and open tasks of the day); `.unavailable`
    /// with the local numbers unchanged when GitHub did not answer. Only a review that is `.loading` changes.
    func addingClosedIssues(to review: DayReview, day: PlanDay, onUpdate: ((DayReview) -> Void)? = nil) async -> DayReview {
        var result = review
        let sources = [(\DayReview.gitHub, closedIssueCount), (\DayReview.jira, jiraClosedCount)]
        for (key, source) in sources where result[keyPath: key] == .loading {
            guard let count = source() else {
                result[keyPath: key] = .notConnected
                continue
            }
            do {
                let closed = try await count(interval(of: day))
                result.tasksDone += closed
                result.tasksTotal += closed
                result[keyPath: key] = .counted(closed)
            } catch {
                result[keyPath: key] = .unavailable
            }
            onUpdate?(result)
        }
        return result
    }

    /// The calendar day of a routine day: from midnight to midnight, also for the wrap-up that runs after midnight.
    private func interval(of day: PlanDay) -> DateInterval {
        DateInterval(start: day.startDate(in: calendar), end: day.adding(days: 1, calendar: calendar).startDate(in: calendar))
    }

    /// The footer under "Aufgaben erledigt"; `isToday` is `false` for a wrap-up after midnight (rule 10).
    static func reviewFooter(_ state: RemoteClosed, isToday: Bool = true) -> String {
        switch state {
        case .notConnected:
            String(localized: "Erledigt: Erinnerungen und lokale Aufgaben.")
        case .loading:
            String(localized: "Erledigt: Erinnerungen und lokale Aufgaben. GitHub wird geladen …")
        case .counted:
            isToday ? String(localized: "Erledigt: Erinnerungen, lokale Aufgaben und heute geschlossene GitHub-Issues.")
                    : String(localized: "Erledigt: Erinnerungen, lokale Aufgaben und an diesem Tag geschlossene GitHub-Issues.")
        case .unavailable:
            String(localized: "Erledigt: Erinnerungen und lokale Aufgaben. GitHub ist gerade nicht erreichbar.")
        }
    }

    /// The evening line in "Planen" (rule 11); `nil` when switched off or not yet due.
    var eveningLine: EveningLine? {
        _ = revision
        guard settings.showsRoutinesInPlan else { return nil }
        let items = store.checklist()
        let offsets = items.compactMap(\.offsetMinutes)
        guard RoutineSchedule.showsEveningLine(minutesOfDay: RoutineSchedule.minutesOfDay(now(), calendar: calendar),
                                               bedtimeMinutes: settings.bedtimeMinutes, offsets: offsets) else { return nil }
        let value = store.day(eveningDay)
        return EveningLine(bedtimeMinutes: settings.bedtimeMinutes, checked: RoutineSchedule.checkedCount(value, items: items),
                           total: items.count, isDone: value.closeCompletedAt != nil)
    }

    /// "Schlafzeit 23:00 · Checkliste 0 von 3" or, when done, "✓ 22:10".
    func captureEveningDetail(_ day: PlanDay) -> String {
        _ = revision
        let value = store.day(day)
        if let done = value.closeCompletedAt { return "✓ \(DateText.time(done, calendar: calendar))" }
        return Self.eveningDetail(bedtimeMinutes: settings.bedtimeMinutes, checked: RoutineSchedule.checkedCount(value, items: store.checklist()),
                                  total: store.checklist().count, calendar: calendar)
    }

    /// "Schlafzeit 23:00 · Checkliste 0 von 3"; without points only the bedtime.
    static func eveningDetail(bedtimeMinutes: Int, checked: Int, total: Int, calendar: Calendar) -> String {
        let bedtime = String(localized: "Schlafzeit \(DateText.time(minutes: bedtimeMinutes, calendar: calendar))")
        guard total > 0 else { return bedtime }
        return bedtime + " · " + String(localized: "Checkliste \(checked) von \(total)")
    }
}

// MARK: Morning start

extension RoutinesModel {
    /// "3 Termine · 5 Aufgaben · 3 h 30 frei" of the sheet.
    struct Overview: Equatable {
        var events: Int
        var tasks: Int
        var freeMinutes: Int
    }

    /// Today only; for other days the sheet shows no overview.
    func overview(for day: PlanDay) async -> Overview? {
        guard day == today else { return nil }
        let input = await planning.planInputs(in: day...day).first
        let free = input.map { max(0, $0.freeMinutes) } ?? 0
        return Overview(events: input?.events.count ?? 0, tasks: tasks(of: day).count, freeMinutes: free)
    }

    func setGratitude(_ entries: [String], on day: PlanDay) {
        let normalized = RoutineDayValue.normalizedGratitude(entries)
        guard store.day(day).gratitude != normalized else { return }
        store.update(day) { $0.gratitude = normalized }
        revision += 1
    }

    /// Marks the start as completed, also without any input; closes the sheet.
    func finishStart(_ day: PlanDay) {
        store.update(day) { $0.startCompletedAt = self.now() }
        revision += 1
        sheet = nil
    }

    /// "Starten" or "✓ 07:42".
    func captureStartDetail(_ day: PlanDay) -> String {
        _ = revision
        guard let done = store.day(day).startCompletedAt else { return String(localized: "Starten") }
        let time = "✓ \(DateText.time(done, calendar: calendar))"
        guard let first = store.focusMarks(on: day).first else { return time }
        return time + " · " + String(localized: "Fokus: \(first.title)")
    }

    static func overviewText(_ overview: Overview) -> String {
        let events = overview.events == 1 ? String(localized: "1 Termin") : String(localized: "\(overview.events) Termine")
        let tasks = overview.tasks == 1 ? String(localized: "1 Aufgabe") : String(localized: "\(overview.tasks) Aufgaben")
        let free = String(localized: "\(CapacityText.duration(overview.freeMinutes)) frei")
        return [events, tasks, free].joined(separator: " · ")
    }
}

// MARK: Focus and card

extension RoutinesModel {
    /// The one new element above the timeline in "Planen": the morning card or the focus card, never both.
    enum Card: Equatable {
        case morning(overview: String)
        case focus(marks: [FocusMark], done: Int, total: Int)
    }

    /// Rule 11. A chosen focus replaces the morning card; with nothing left open there is no card.
    var card: Card? {
        _ = revision
        guard settings.showsRoutinesInPlan else { return nil }
        let marks = store.focusMarks(on: today)
        if !marks.isEmpty {
            let done = marks.filter { $0.doneAt != nil }.count
            return done < marks.count ? .focus(marks: marks, done: done, total: marks.count) : nil
        }
        let value = store.day(today)
        guard RoutineSchedule.showsMorningCard(minutesOfDay: RoutineSchedule.minutesOfDay(now(), calendar: calendar),
                                               completed: value.startCompletedAt != nil, dismissed: value.startDismissed) else { return nil }
        return .morning(overview: cardOverview.map(Self.shortOverviewText) ?? "")
    }

    /// Changes whenever the inputs of the overview change (tasks loaded, recurring reminders recognized), so the card
    /// recomputes its numbers instead of keeping the ones from its first appearance.
    var cardOverviewInputs: Int {
        var hasher = Hasher()
        for item in taskList.items { hasher.combine(item.id.rawValue) }
        for id in planning.recurringTaskIDs.sorted(by: { $0.rawValue < $1.rawValue }) { hasher.combine(id) }
        return hasher.finalize()
    }

    /// Reads the numbers of the morning card; the card calls it when it appears and when its inputs change.
    func refreshCardOverview() async {
        cardOverview = await overview(for: today)
    }

    /// "3 Termine, 5 Aufgaben" of the morning card.
    static func shortOverviewText(_ overview: Overview) -> String {
        let events = overview.events == 1 ? String(localized: "1 Termin") : String(localized: "\(overview.events) Termine")
        let tasks = overview.tasks == 1 ? String(localized: "1 Aufgabe") : String(localized: "\(overview.tasks) Aufgaben")
        return events + ", " + tasks
    }

    /// The card "Wochenplanung" in "Planen" (RO15b): only on the weekday of the weekly planning reminder (`weekPlanningReminderWeekday`,
    /// also when the reminder itself is off), only for today, until the planning was finished or the card was hidden for today.
    /// The morning card goes first: while it shows, this one waits, so at most one start card is on screen; a focus card does
    /// not hold it back.
    var showsWeekPlanningCard: Bool {
        _ = revision
        guard settings.showsRoutinesInPlan else { return false }
        let today = self.today
        guard today.weekday(in: calendar) == settings.weekPlanningReminderWeekday,
              settings.weekPlanningCardDismissedDayKey != today.dayKey else { return false }
        if case .morning = card { return false }
        return true
    }

    /// "Heute ausblenden" and "Fertig" of the planning: the card stays away for the rest of today.
    func hideWeekPlanningCardToday() {
        settings.weekPlanningCardDismissedDayKey = today.dayKey
        revision += 1
    }

    func dismissMorningCard() {
        store.update(today) { $0.startDismissed = true }
        revision += 1
    }

    func focusMarks(_ day: PlanDay) -> [FocusMark] {
        _ = revision
        return store.focusMarks(on: day)
    }

    /// Today only.
    func isFocus(_ id: TaskID) -> Bool {
        store.focusMarks(on: today).contains { $0.taskKey == id.key }
    }

    func isRecurring(_ task: TaskItem) -> Bool {
        if let isRecurringOverride { return isRecurringOverride(task) }
        return planning.recurringTaskIDs.contains(task.id)
    }

    /// Marks or unmarks a task of today; recurring occurrences and a fourth mark are ignored.
    func toggleFocus(_ task: TaskItem) {
        let day = today
        if isFocus(task.id) {
            store.removeFocus(taskKey: task.id.key, on: day)
        } else if !isRecurring(task) {
            store.addFocus(task, on: day)
        }
        changedFocus()
    }

    /// Completes the task in its own source through the task list; the mark itself never writes to a source.
    func completeFocus(_ mark: FocusMark) async {
        guard let id = mark.taskID else { return }
        await taskList.complete(id)
        guard !taskList.items.contains(where: { $0.id == id }) else { return }
        store.setFocusDone(taskKey: mark.taskKey, on: today, at: now())
        changedFocus()
    }

    /// From `taskList.onCompletionChanged`: a completion or its undo, wherever it happened.
    func focusChanged(_ id: TaskID, isCompleted: Bool) {
        let day = today
        guard store.focusMarks(on: day).contains(where: { $0.taskKey == id.key }) else { return }
        store.setFocusDone(taskKey: id.key, on: day, at: isCompleted ? now() : nil)
        changedFocus()
    }

    /// After the tasks loaded: a mark whose task left the open list counts as done, but only once its source answered
    /// (review focus 3); an open task follows its title and reopens a mark that was set done. Runs for today only.
    func refreshFocus() {
        let day = today
        for mark in store.focusMarks(on: day) {
            guard let id = mark.taskID else { continue }
            if let task = taskList.items.first(where: { $0.id == id }) {
                store.updateFocusTitle(taskKey: mark.taskKey, on: day, title: task.title)
                if mark.doneAt != nil { store.setFocusDone(taskKey: mark.taskKey, on: day, at: nil) }
            } else if mark.doneAt == nil, isSettled(id.source) {
                store.setFocusDone(taskKey: mark.taskKey, on: day, at: now())
            }
        }
        changedFocus()
    }

    private func isSettled(_ source: TaskSource) -> Bool {
        guard !taskList.loadingSources.contains(source) else { return false }
        // Only data (live or cached) proves a task left the list; failed, no-access and signed-out sources cleared their items.
        switch taskList.sourceStates[source] {
        case .loaded?, .offline?: return true
        default: return false
        }
    }

    private func changedFocus() {
        revision += 1
        syncFocusToPlan()
    }

    /// The stars of "Planen" follow the open marks of today.
    func syncFocusToPlan() {
        let open = Set(store.focusMarks(on: today).filter { $0.doneAt == nil }.compactMap(\.taskID))
        if planning.focusTaskIDs != open { planning.focusTaskIDs = open }
    }
}

/// Owns the editable slots for one presentation of the morning sheet.
@MainActor
@Observable
final class MorningGratitudeDraft {
    private(set) var entries = Array(repeating: "", count: RoutineDayValue.maximumGratitude)
    private(set) var isLoaded = false

    private let model: RoutinesModel
    private let day: PlanDay
    private let sleep: (Duration) async -> Void
    @ObservationIgnored private var pendingSave: Task<Void, Never>?

    init(model: RoutinesModel, day: PlanDay,
         sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.model = model
        self.day = day
        self.sleep = sleep
    }

    func load() {
        guard !isLoaded else { return }
        let stored = model.value(day).gratitude.prefix(entries.count)
        entries.replaceSubrange(stored.indices, with: stored)
        isLoaded = true
    }

    func edit(_ text: String, at index: Int) {
        guard isLoaded, entries[index] != text else { return }
        entries[index] = text
        pendingSave?.cancel()
        let sleep = self.sleep
        pendingSave = Task { [weak self] in
            await sleep(.milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    func flush() {
        pendingSave?.cancel()
        persist()
    }

    func waitForSave() async { await pendingSave?.value }

    private func persist() {
        guard pendingSave != nil else { return }
        pendingSave = nil
        model.setGratitude(entries, on: day)
    }
}
