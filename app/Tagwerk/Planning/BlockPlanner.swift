import Foundation
import RemindersKit
import TagwerkCore

/// Writes time blocks for tasks into the plan calendar and keeps day assignments in step.
@MainActor
final class BlockPlanner {
    /// How far ahead "future blocks" of a task are searched.
    static let lookahead: TimeInterval = 120 * 86_400

    private let store: CalendarStore
    private let planStore: PlanStore
    let links: EventLinkStore
    private let settings: AppSettings
    private let calendar: Calendar

    init(store: CalendarStore, planStore: PlanStore, links: EventLinkStore, settings: AppSettings, calendar: Calendar) {
        self.store = store
        self.planStore = planStore
        self.links = links
        self.settings = settings
        self.calendar = calendar
    }

    var canWriteBlocks: Bool { store.planCalendar(id: settings.planCalendarID) != nil }

    /// Block title: GitHub issues as "#<number> <title>".
    static func blockTitle(for task: TaskItem) -> String {
        if let key = task.jiraKey { return "\(key) \(task.title)" }
        if task.id.source == .github, let number = task.url?.lastPathComponent, Int(number) != nil {
            return "#\(number) \(task.title)"
        }
        return task.title
    }

    /// Creates a block and sets the task's planned day to the block's day (design §11.3). Without `alarms` (nil) the block gets
    /// the default for time blocks from the settings; a list, also an empty one, is written as given. Every way of planning a block
    /// runs through here, so this is the one place that applies the default.
    @discardableResult
    func createBlock(for task: TaskItem, start: Date, minutes: Int, alarms: [ReminderOffset]? = nil) throws -> CalendarEvent {
        guard let calendarID = store.planCalendar(id: settings.planCalendarID)?.id else {
            throw TaskWriteError.failed(String(localized: "Kein Plan-Kalender"))
        }
        let end = start.addingTimeInterval(TimeInterval(minutes * 60))
        let blockAlarms = alarms ?? settings.reminderDefaults.offsets(for: .timeBlock, isAllDay: false)
        let block = try store.createBlock(BlockDraft(title: Self.blockTitle(for: task), start: start, end: end, taskID: task.id,
                                                     alarms: blockAlarms),
                                          in: calendarID)
        planStore.assign(task.id, to: PlanDay(date: start, calendar: calendar))
        return block
    }

    func createStudyBlock(key: String, start: Date, minutes: Int) throws -> CalendarEvent {
        guard let calendarID = store.planCalendar(id: settings.planCalendarID)?.id else {
            throw TaskWriteError.failed(String(localized: "Kein Plan-Kalender"))
        }
        let draft = EventDraft(title: StudyBlock.title, start: start,
                               end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: false,
                               calendarID: calendarID, notes: nil, location: nil, url: URL(string: key))
        return try store.createEvent(draft)
    }

    func createMovement(on day: PlanDay, start: Date, minutes: Int) throws -> CalendarEvent {
        guard let calendarID = store.planCalendar(id: settings.planCalendarID)?.id else {
            throw TaskWriteError.failed(String(localized: "Kein Plan-Kalender"))
        }
        let draft = EventDraft(title: DayPlanText.movement, start: start,
                               end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: false,
                               calendarID: calendarID, notes: nil, location: nil, url: URL(string: MovementRule.key(for: day)))
        return try store.createEvent(draft)
    }

    /// Blocks of `taskID` in the plan calendar that start at or after `date`.
    func futureBlocks(for taskID: TaskID, after date: Date) -> [CalendarEvent] {
        guard let calendarID = settings.planCalendarID, store.calendarAccessState == .fullAccess else { return [] }
        return store.events(in: DateInterval(start: date, duration: Self.lookahead), calendarIDs: [calendarID])
            .filter { !$0.isCancelled && $0.start >= date && $0.url.flatMap(TaskLinkURL.parse) == taskID }
            .sorted { $0.start < $1.start }
    }

    /// Tagwerk's own blocks of `taskID` that overlap `interval`, oldest first (effort measuring, plan P3). The link in the
    /// event's URL marks a block as Tagwerk's, as in `PlanningModel.canEditAsBlock`; it is searched in every calendar, so
    /// a block stays found after the plan calendar setting changed. Events the user only linked to the task (by title or
    /// by hand) have no such URL and are never returned: they are the user's own appointments.
    func blocks(for taskID: TaskID, in interval: DateInterval) -> [CalendarEvent] {
        store.events(in: interval, calendarIDs: nil)
            .filter { $0.url.flatMap(TaskLinkURL.parse) == taskID && $0.isEditable && !$0.isInvitation }
            .sorted { $0.start < $1.start }
    }

    /// Tagwerk's own blocks of any of the tasks (`TaskID.key`) that overlap `interval`, from one read over every calendar. The project
    /// time (#332) asks for all tasks of a project at once; one read per task would query the calendar for every one of them. The
    /// filter is the one of `blocks(for:in:)`: only blocks with the task link in their URL, never the user's own appointments.
    func blocks(forTaskKeys keys: Set<String>, in interval: DateInterval) -> [CalendarEvent] {
        guard !keys.isEmpty else { return [] }
        return store.events(in: interval, calendarIDs: nil).filter { event in
            guard let id = event.url.flatMap(TaskLinkURL.parse), keys.contains(id.key) else { return false }
            return event.isEditable && !event.isInvitation
        }
    }

    /// All blocks in the plan calendar from `date` on, grouped by their task.
    func blocksByTask(after date: Date) -> [TaskID: [CalendarEvent]] {
        guard let calendarID = settings.planCalendarID, store.calendarAccessState == .fullAccess else { return [:] }
        let events = store.events(in: DateInterval(start: date, duration: Self.lookahead), calendarIDs: [calendarID])
        return groupedBlocks(events)
    }

    /// Session history and the evening check have overlapping horizons in the plan calendar only.
    func blocksForReload(since start: Date, now: Date) -> (sessions: [TaskID: [CalendarEvent]], future: [TaskID: [CalendarEvent]]) {
        guard let id = settings.planCalendarID, store.calendarAccessState == .fullAccess else { return ([:], [:]) }
        let history = DateInterval(start: start, duration: Self.lookahead)
        let future = DateInterval(start: now, duration: Self.lookahead)
        let combined = DateInterval(start: min(history.start, future.start), end: max(history.end, future.end))
        let window = store.eventWindow(in: combined, calendarIDs: [id])
        return (groupedBlocks(window.events(in: history, calendarIDs: [id]) ?? []),
                groupedBlocks(window.events(in: future, calendarIDs: [id]) ?? []))
    }

    private func groupedBlocks(_ events: [CalendarEvent]) -> [TaskID: [CalendarEvent]] {
        var result: [TaskID: [CalendarEvent]] = [:]
        for event in events where !event.isCancelled {
            guard let taskID = event.url.flatMap(TaskLinkURL.parse) else { continue }
            result[taskID, default: []].append(event)
        }
        return result
    }

    func moveBlock(_ block: CalendarEvent, to start: Date) throws {
        let duration = block.end.timeIntervalSince(block.start)
        _ = try store.moveBlock(id: block.id, to: start, end: start.addingTimeInterval(duration), expectedVersion: block.version)
    }

    /// Moves every future block of the task to `day`, keeping time of day and duration.
    func moveFutureBlocks(of taskID: TaskID, to day: PlanDay, after date: Date) throws {
        for block in futureBlocks(for: taskID, after: date) {
            // Keep the exact instant if the block already falls in a repeated hour on the target day.
            guard PlanDay(date: block.start, calendar: calendar) != day else { continue }
            let time = calendar.dateComponents([.hour, .minute], from: block.start)
            let wallMinutes = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            let start = day.date(wallMinutes: wallMinutes, calendar: calendar)
            try moveBlock(block, to: start)
        }
    }

    func deleteFutureBlocks(of taskID: TaskID, after date: Date) throws {
        for block in futureBlocks(for: taskID, after: date) {
            try store.deleteBlock(id: block.id, expectedVersion: block.version)
        }
    }
}
