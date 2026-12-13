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

/// The inputs of the acceptance tests of the implementation plan (AT-01 to AT-12), shared by the tests of the placements,
/// the reasons and the determinism. All start from `DayScenario`'s defaults unless the plan says otherwise.
enum AcceptanceScenarios {
    static func task(_ name: String, _ minutes: Int, _ load: CognitiveLoad?, _ priority: Priority?,
                     due: DueDate? = nil) -> ScenarioTask {
        ScenarioTask("local:\(name)", minutes, load, priority: priority, due: due)
    }

    static func today(_ hour: Int, _ minute: Int = 0) -> DueDate {
        DueDate(year: 2026, month: 11, day: 18, hour: hour, minute: minute)
    }

    /// AT-01 focus blocks.
    static func at01(variety: Variety = .light) -> DayScenario {
        var scenario = DayScenario(tasks: [
            task("a", 60, .high, .p2), task("b", 60, .high, .p2), task("c", 30, .low, .p3),
            task("d", 90, .high, .p3), task("e", 30, .low, .p4),
        ])
        scenario.rules.variety = variety
        return scenario
    }

    /// AT-02 tight deadline; `eventEnd` 630 is AT-02, 660 is AT-02b.
    static func at02(eventEnd: Int = 630) -> DayScenario {
        DayScenario(now: 10 * 60, events: [600..<eventEnd], tasks: [
            task("a", 60, .high, .p3, due: today(12)), task("b", 60, .high, .p1), task("c", 15, .low, .p2),
        ])
    }

    /// AT-03 locked external events.
    static func at03() -> DayScenario {
        DayScenario(events: [600..<690, 930..<990], tasks: [
            task("a", 60, .medium, .p2), task("b", 90, .high, .p2), task("c", 30, .low, .p3),
        ])
    }

    /// AT-04 overflow.
    static func at04() -> DayScenario {
        DayScenario(now: 15 * 60, events: [960..<1020], tasks: [
            task("a", 45, .high, .p1), task("b", 45, .medium, .p2), task("c", 30, .low, .p3), task("d", 60, .medium, .p3),
        ])
    }

    /// AT-05 unrated load.
    static func at05(variety: Variety = .light) -> DayScenario {
        var scenario = DayScenario(tasks: [task("a", 30, nil, .p2), task("b", 60, nil, .p2), task("c", 30, nil, .p3)])
        scenario.rules.variety = variety
        return scenario
    }

    /// AT-05b unrated load does not relieve.
    static func at05b() -> DayScenario {
        DayScenario(tasks: [
            task("a", 60, .high, .p2), task("b", 30, nil, .p2), task("c", 60, .high, .p2), task("d", 30, .low, .p3),
        ])
    }

    /// AT-06 tie.
    static func at06() -> DayScenario {
        DayScenario(tasks: [task("1", 60, .high, .p2), task("2", 60, .high, .p2), task("3", 30, .low, .p3)])
    }

    /// AT-06b three equal tasks.
    static func at06b() -> DayScenario {
        DayScenario(tasks: [task("1", 30, .low, .p2), task("2", 30, .low, .p2), task("3", 30, .low, .p2)])
    }

    /// AT-07 recovery; `minutes` 60 is AT-07, 45 is AT-07a; `squeezed` is AT-07b.
    static func at07(minutes: Int = 60, squeezed: Bool = false) -> DayScenario {
        var scenario = DayScenario(tasks: [task("a", minutes, .high, .p2), task("b", minutes, .high, .p2)])
        scenario.rules.recoveryMinutes = 15
        if squeezed { scenario.events = [670..<720, 780..<1080] }
        return scenario
    }

    /// AT-08 an existing block stays.
    static func at08() -> DayScenario {
        DayScenario(fixed: [FixedBlock(range: 540..<630, load: .high)],
                    tasks: [task("a", 60, .high, .p2), task("b", 30, .low, .p3)])
    }

    /// AT-09 light against strong.
    static func at09(variety: Variety) -> DayScenario {
        var scenario = DayScenario(tasks: [
            task("a", 60, .high, .p1), task("b", 45, .high, .p1), task("c", 30, nil, .p2), task("d", 30, nil, .p2),
            task("e", 30, .low, .p3),
        ])
        scenario.rules.variety = variety
        return scenario
    }

    /// AT-12 more than seven tasks; ten tasks of 45 minutes, the first five high and the others low.
    static func at12() -> DayScenario {
        DayScenario(tasks: (0..<10).map { task(String(format: "t%02d", $0), 45, $0 < 5 ? .high : .low, .p2) })
    }

    /// AT-12b ten tasks of 30 minutes, alternating high and low.
    static func at12b() -> DayScenario {
        DayScenario(tasks: (0..<10).map { task(String(format: "t%02d", $0), 30, $0 % 2 == 0 ? .high : .low, .p2) })
    }

    /// AT-12c eight tasks of 45 minutes.
    static func at12c() -> DayScenario {
        let loads: [CognitiveLoad?] = [.high, .high, .high, .medium, .low, nil, .high, .low]
        return DayScenario(tasks: loads.enumerated().map { task("t\($0.offset)", 45, $0.element, .p2) })
    }

    /// Every scenario of AT-01 to AT-09 and AT-12, for the determinism tests.
    static func all() -> [(name: String, scenario: DayScenario)] {
        [("AT-01", at01()), ("AT-01b", at01(variety: .off)), ("AT-02", at02()), ("AT-02b", at02(eventEnd: 660)),
         ("AT-03", at03()), ("AT-04", at04()), ("AT-05", at05()), ("AT-05b", at05b()), ("AT-06", at06()),
         ("AT-06b", at06b()), ("AT-07", at07()), ("AT-07a", at07(minutes: 45)), ("AT-07b", at07(squeezed: true)),
         ("AT-08", at08()), ("AT-09 light", at09(variety: .light)), ("AT-09 strong", at09(variety: .strong)),
         ("AT-12", at12()), ("AT-12b", at12b()), ("AT-12c", at12c())]
    }
}

/// "09:00-10:00 local:a" per block, chronological.
func describe(_ proposal: DayPlanProposal) -> [String] {
    proposal.placements.map { "\(clock($0.start))-\(clock($0.end)) \($0.taskKey)" }
}

/// A small linear congruential generator with a fixed seed, so generated scenarios and shuffles are the same on every run.
struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    /// A number in `0..<bound`.
    mutating func next(_ bound: Int) -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int((state >> 33) % UInt64(bound))
    }

    mutating func shuffled<Element>(_ values: [Element]) -> [Element] {
        var result = values
        guard result.count > 1 else { return result }
        for index in stride(from: result.count - 1, to: 0, by: -1) {
            result.swapAt(index, next(index + 1))
        }
        return result
    }
}
