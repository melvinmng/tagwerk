import Foundation
@testable import TagwerkCore

/// A task of a planner scenario: key ("local:a"), duration, load and the fields the rank looks at.
struct ScenarioTask {
    var key: String
    var minutes: Int
    var load: CognitiveLoad?
    var priority: Priority?
    var due: DueDate?
    var anchor: DueDate?
    var latestStart: PlanDay?
    var title: String
    var sessionMinutes: Int?

    init(_ key: String, _ minutes: Int, _ load: CognitiveLoad? = nil, priority: Priority? = nil, due: DueDate? = nil,
         anchor: DueDate? = nil, latestStart: PlanDay? = nil, title: String? = nil, sessionMinutes: Int? = nil) {
        self.key = key
        self.minutes = minutes
        self.load = load
        self.priority = priority
        self.due = due
        self.anchor = anchor
        self.latestStart = latestStart
        self.title = title ?? key
        self.sessionMinutes = sessionMinutes
    }
}

/// The inputs of the day planner for tests. Defaults: Wednesday 18 November 2026, now 08:30, working hours 09:00-18:00,
/// lunch 12:00-13:00, buffer 10 minutes, default duration 30 minutes, variety light, focus length 90, recovery off.
/// Times of events are wall-clock minutes since midnight; existing blocks (`fixed`) are elapsed minutes. On a day
/// without a clock change the two are the same.
struct DayScenario {
    static let calendar = makeCalendar()
    static let wednesday = PlanDay(year: 2026, month: 11, day: 18)

    var today = DayScenario.wednesday
    var planningDay = DayScenario.wednesday
    var now = 8 * 60 + 30
    var hours: WorkHours? = WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60)
    var lunch: Range<Int>? = (12 * 60)..<(13 * 60)
    var buffer = 10
    var events: [Range<Int>] = []
    var fixed: [FixedBlock] = []
    var tasks: [ScenarioTask] = []
    var rules = DayPlannerRules()

    func calendarEvents() -> [CalendarEvent] {
        events.enumerated().map { index, range in
            CalendarEvent(id: "event\(index)", externalID: nil, calendarID: "work", title: "Termin \(index)",
                          start: planningDay.date(wallMinutes: range.lowerBound, calendar: DayScenario.calendar),
                          end: planningDay.date(wallMinutes: range.upperBound, calendar: DayScenario.calendar),
                          isAllDay: false, url: nil, isBusy: true, version: "1")
        }
    }

    func inputDay() -> PlanInputDay {
        let counted = Dictionary(uniqueKeysWithValues: tasks.map { ($0.key, $0.minutes) })
        return PlanInputDay(day: planningDay, hours: hours, lunch: lunch, events: calendarEvents(), linkedEventIDs: [],
                            deadlineCalendarIDs: [], blocks: fixed.map(\.range),
                            untimedPlannedMinutes: tasks.reduce(0) { $0 + $1.minutes }, bufferMinutes: buffer,
                            calendar: DayScenario.calendar, countedTaskMinutes: counted)
    }

    func planInput() -> PlanInput {
        let items: [PlanInputTask] = tasks.map { task in
            var item = PlanInputTask(id: task.key, source: .local, title: task.title, due: task.due, priority: task.priority,
                                     minutes: task.minutes, important: false, plannedDay: planningDay, anchor: task.anchor)
            item.remainingMinutes = task.minutes
            item.sessionMinutes = task.sessionMinutes
            item.latestStart = task.latestStart
            return item
        }
        return PlanInput(scope: .day, days: [inputDay()], tasks: items, today: today, nowMinutes: now,
                         timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30)
    }

    func loadContext() -> LoadContext {
        var loads: [String: CognitiveLoad] = [:]
        for task in tasks { if let load = task.load { loads[task.key] = load } }
        return LoadContext(taskLoads: loads, fixedBlocks: fixed)
    }

    func request() -> DayPlanRequest {
        DayPlanRequest(input: planInput(), loads: loadContext(), rules: rules)
    }
}

/// "09:30" for minutes since midnight.
func clock(_ minutes: Int) -> String {
    String(format: "%02d:%02d", minutes / 60, minutes % 60)
}

/// Minutes since midnight for "HH:mm".
func minutesOfDay(_ text: String) -> Int {
    let parts = text.split(separator: ":").compactMap { Int($0) }
    return parts[0] * 60 + parts[1]
}
