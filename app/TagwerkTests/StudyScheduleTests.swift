import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct StudyScheduleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func day(_ number: Int) -> PlanDay { PlanDay(year: 2026, month: 11, day: number) }

    private func snapshot(access: Bool = true, events: [CalendarEvent] = [], tasks: [TaskItem] = [],
                          assignments: [TaskID: PlanDay] = [:], anchors: [TaskID: DueDate] = [:],
                          worked: [TaskID: Int] = [:], expected: [String: Int] = [:],
                          linked: TaskID? = nil, recurring: TaskID? = nil, appointments: [CalendarEvent] = [],
                          asOf: Int = 540, workEnd: Int = 660) -> DeadlineCapacitySnapshot {
        let now = day(18).date(wallMinutes: asOf, calendar: calendar)
        let days = (18...20).map { number -> DeadlineCapacitySnapshot.Day in
            let date = day(number)
            let links: [String: TaskID] = number == 18 ? linked.map { ["block": $0] } ?? [:] : [:]
            let block = CalendarEvent(id: "block", externalID: nil, calendarID: "test", title: "Work", start: now,
                                      end: now.addingTimeInterval(30 * 60), isAllDay: false, url: nil, isBusy: true, version: "1")
            let hours = WorkHours(startMinutes: 540, endMinutes: workEnd)
            let week = WeekSchedule(hoursByWeekday: [date.weekday(in: calendar): hours])
            let input = DeadlineDayInput(day: date, calendar: calendar, schedule: week,
                                         events: appointments + (links.isEmpty ? [] : [block]), links: links,
                                         recurringMinutes: recurring.map { [$0: 10] } ?? [:])
            return .init(input: input, capacity: input.netCapacity(asOf: now, calendar: calendar), isDayOff: false,
                         blockTaskIDs: Set(links.values), pendingBlockTaskIDs: Set(links.values), occurrences: [])
        }
        let rules: [TaskID: RecurrenceRule] = recurring.map { [$0: .daily(interval: 1)] } ?? [:]
        return DeadlineCapacitySnapshot(calendar: calendar, asOf: now, hasCalendarAccess: access, days: days,
                                        tasks: tasks, assignments: assignments, recurrenceRules: rules, events: [],
                                        anchors: anchors, eventLinks: [:], workedMinutes: worked, expectedMinutes: expected,
                                        deadlineOccurrences: events, studyBlocks: appointments.filter { StudyBlock.key(of: $0) != nil })
    }

    @Test func estimateHistoryBlocksAndAssignmentsAreCountedOnceForAllGoals() throws {
        func task(_ key: String, _ minutes: Int?) -> TaskItem {
            TaskItem(id: TaskID(source: .local, rawValue: key), title: key, notes: nil, due: nil, priority: nil,
                     estimateMinutes: minutes, isCompleted: false, container: .init(id: "local", name: "Test", colorHex: nil),
                     url: nil, version: "1", editableFields: [])
        }
        let work = task("report", 40), unknown = task("unknown", nil), series = task("daily", 30)
        let anchor = DueDate(year: 2026, month: 11, day: 18, hour: 9, minute: 15)
        let read = snapshot(tasks: [work, unknown, series, task("unrelated", nil)],
                            assignments: [work.id: day(18), unknown.id: day(18), series.id: day(18)],
                            anchors: [work.id: anchor], worked: [work.id: 5], expected: [work.id.key: 60],
                            linked: work.id, recurring: series.id)
        let archives = try ["First", "Second"].map { title in
            try StudyGoalArchive(goal: StudyGoal(title: title, exam: .manual(day(20)), bufferDays: 1,
                                                 units: [.init(title: "Unit", initialMinutes: 30, reviewMinutes: 5)]))
        }
        let schedule = try StudySchedule(archives: archives, snapshot: read)
        // 120 less a block (30), the daily occurrence (10), and the report (60 - 5 worked - 15 before the deadline - 15 after).
        #expect(schedule.plan.days.map(\.capacityMinutes) == [55])
        #expect(schedule.tasks.missingEstimateCount == 1)
        #expect(schedule.plan.shortfallMinutes == 5)
        #expect(schedule.plan.weeks.first?.plannedMinutes == 55)
        #expect(schedule.sessions.count == 2)
        #expect(Set(schedule.sessions.map(\.id)).count == 2)
    }

    @Test func onlyUncontestedMinutesOfTheStudyReservationCountTowardTomorrow() throws {
        let unit = StudyUnit(title: "Unit", initialMinutes: 30, reviewMinutes: 5)
        let goal = StudyGoal(title: "Exam", exam: .manual(day(19)), units: [unit])
        let archive = try StudyGoalArchive(goal: goal)
        let key = StudyBlock.key(day: day(18), goalID: goal.id, unitID: unit.id)
        func event(_ id: String, _ interval: Range<Int>) -> CalendarEvent {
            CalendarEvent(id: id, externalID: nil, calendarID: "test", title: "Private appointment",
                          start: day(18).date(wallMinutes: interval.lowerBound, calendar: calendar),
                          end: day(18).date(wallMinutes: interval.upperBound, calendar: calendar),
                          isAllDay: false, url: nil, isBusy: true, version: "1")
        }
        var study = event("study", 540..<570)
        study.url = URL(string: key)
        func check(_ others: [CalendarEvent], expected: Int, asOf: Int = 510) throws {
            let read = snapshot(appointments: [study] + others, asOf: asOf, workEnd: 570)
            let schedule = try StudySchedule(archives: [archive], snapshot: read)
            #expect(read.days.first?.capacity.freeMinutes == 0)
            #expect(schedule.plan.days.first?.capacityMinutes == expected)
            #expect(schedule.plan.days.first?.plannedMinutes == expected)
            #expect(schedule.plan.shortfallMinutes == 30 - expected)
        }
        try check([], expected: 30)
        let meeting = event("meeting", 540..<570)
        try check([meeting], expected: 0)
        var free = meeting
        free.isBusy = false
        try check([free], expected: 30)
        var cancelled = meeting
        cancelled.isCancelled = true
        try check([cancelled], expected: 30)
        try check([event("first", 540..<555), event("second", 550..<560)], expected: 10)
        try check([event("past", 540..<550)], expected: 20, asOf: 550)
        try check([event("adjacent", 570..<600)], expected: 30)
    }

    @Test func focusResolvesOnlyTheUniquePendingBlockAndKeepsItsOriginalActivity() throws {
        let unit = StudyUnit(title: "Unit", initialMinutes: 30, reviewMinutes: 5)
        let goal = StudyGoal(title: "Exam", exam: .manual(day(19)), units: [unit])
        let archive = try StudyGoalArchive(goal: goal)
        let now = day(18).date(wallMinutes: 540, calendar: calendar)
        let key = StudyBlock.key(day: day(18), goalID: goal.id, unitID: unit.id)
        func block(_ id: String) -> CalendarEvent {
            CalendarEvent(id: id, externalID: nil, calendarID: "test", title: "Study",
                          start: now.addingTimeInterval(-60), end: now.addingTimeInterval(29 * 60),
                          isAllDay: false, url: URL(string: key), isBusy: true, version: "1")
        }
        let event = block("original")
        let copy = block("copy")
        var read = snapshot(appointments: [event])
        let current = try StudySchedule(archives: [archive], snapshot: read)
        #expect(current.plan.days.first?.plannedMinutes == 29)
        #expect(current.session(for: event)?.allocation.activity == .firstRecall)
        #expect(current.session(for: event)?.allocation.minutes == 30)
        #expect(current.session(for: copy) == nil)
        read.studyBlocks.append(copy)
        let ambiguous = try StudySchedule(archives: [archive], snapshot: read)
        #expect(ambiguous.session(for: event) == nil)
    }

    @Test func distantDeadlineDoesNotBlockNearerGoalsOrExpandTheCalendarRead() throws {
        func archive(exam: PlanDay) throws -> StudyGoalArchive {
            let unit = StudyUnit(title: "Unit", initialMinutes: 30, reviewMinutes: 5)
            return try StudyGoalArchive(goal: StudyGoal(title: "Exam", exam: .manual(exam), units: [unit]))
        }
        let near = try archive(exam: day(19))
        let far = try archive(exam: PlanDay(year: 9999, month: 12, day: 31))
        let values = [far, near]
        let window = StudyReadWindow(archives: values, today: day(18), calendar: calendar)
        #expect(window.range == day(18)...day(19))
        #expect(window.excluded == [far.id])
        let schedule = try StudySchedule(archives: values, snapshot: snapshot(), excluded: window.excluded)
        #expect(schedule.excludedGoalIDs == [far.id])
        #expect(schedule.sessions.map { $0.allocation.goalID } == [near.id])
        #expect(schedule.plan.shortfallMinutes == 0)
    }

    @Test func movedOccurrenceUsesCurrentDateAndUnreadableOrCancelledExamsRemainOpen() throws {
        let reference = EventReference(eventKey: "old", externalID: "server", calendarID: "exam", title: "",
                                       start: day(19).startDate(in: calendar))
        let goal = StudyGoal(title: "Exam", exam: .event(reference), units: [.init(title: "Unit", initialMinutes: 30, reviewMinutes: 5)])
        let archive = try StudyGoalArchive(goal: goal)
        var event = CalendarEvent(id: "new", externalID: "server", calendarID: "exam", title: "Private",
                                  start: day(20).startDate(in: calendar), end: day(21).startDate(in: calendar),
                                  isAllDay: true, url: nil, isBusy: true, version: "1")
        let current = try StudySchedule(archives: [archive], snapshot: snapshot(events: [event]))
        #expect(current.plan.goals.first?.examDay == day(20))
        #expect(current.plan.days.map(\.plannedMinutes) == [30, 5])
        let denied = try StudySchedule(archives: [archive], snapshot: snapshot(access: false, events: [event]))
        #expect(denied.sessions.isEmpty && denied.plan.unresolvedGoalIDs == [goal.id])
        event.isCancelled = true
        let cancelled = try StudySchedule(archives: [archive], snapshot: snapshot(events: [event]))
        #expect(cancelled.plan.unresolvedGoalIDs == [goal.id])
    }
}
