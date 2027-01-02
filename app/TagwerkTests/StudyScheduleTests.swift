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
                          linked: TaskID? = nil, recurring: TaskID? = nil, through end: PlanDay? = nil,
                          appointments: [CalendarEvent] = [], asOf: Int = 540, workEnd: Int = 660) -> DeadlineCapacitySnapshot {
        let now = day(18).date(wallMinutes: asOf, calendar: calendar)
        let count = day(18).days(to: end ?? day(20), calendar: calendar)
        let days = (0...count).map { offset -> DeadlineCapacitySnapshot.Day in
            let date = day(18).adding(days: offset, calendar: calendar)
            let links: [String: TaskID] = offset == 0 ? linked.map { ["block": $0] } ?? [:] : [:]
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

    private func archive(_ exam: StudyExam, buffer: Int = 0) throws -> StudyGoalArchive {
        let unit = StudyUnit(title: "Unit", initialMinutes: 30, reviewMinutes: 5)
        return try StudyGoalArchive(goal: StudyGoal(title: "Exam", exam: exam, bufferDays: buffer, units: [unit]))
    }

    private func linked(_ start: Date) -> StudyExam {
        .event(EventReference(eventKey: "exam", externalID: nil, calendarID: "test", title: "", start: start))
    }

    @Test func longManualAndMovedExamsShareAllDaysAndKeepTheNearerSession() async throws {
        let leap = PlanDay(year: 2032, month: 2, day: 29)
        let remembered = PlanDay(year: 2032, month: 3, day: 20)
        let moved = PlanDay(year: 2032, month: 4, day: 3)
        let near = try archive(.manual(day(19)))
        let manual = try archive(.manual(leap), buffer: 1)
        let event = try archive(linked(remembered.date(wallMinutes: 1430, calendar: calendar)))
        let goals = [event, manual, near]
        let window = try StudyReadWindow(archives: goals, today: day(18), calendar: calendar, availableBytes: 512 << 20)
        #expect(window.range == day(18)...moved)
        #expect(window.excluded.isEmpty)
        let live = CalendarEvent(id: "exam", externalID: nil, calendarID: "test", title: "Exam",
                                 start: moved.startDate(in: calendar), end: moved.date(wallMinutes: 60, calendar: calendar),
                                 isAllDay: false, url: nil, isBusy: true, version: "2")
        let read = snapshot(events: [live], through: window.range.upperBound)
        let result = try await StudySchedule.calculate(archives: goals, snapshot: read, excluded: window.excluded)
        #expect(result.plan.goals.map(\.examDay) == [day(19), leap, moved])
        #expect(result.plan.goals.allSatisfy { $0.missingCapacityDays == 0 })
        let manualLoad = try #require(result.plan.goals.first { $0.goalID == manual.id })
        #expect(manualLoad.lastStudyDay == PlanDay(year: 2032, month: 2, day: 27))
        #expect(result.sessions.contains { $0.original == near })
        #expect(result.plan.days.last?.day == PlanDay(year: 2032, month: 4, day: 2))
        #expect(result.weeklyLoads.flatMap(\.days) == result.plan.days)
        #expect(result.weeklyLoads.allSatisfy { load in
            load.days.reduce(0) { $0 + $1.plannedMinutes } == load.week.plannedMinutes
        })
    }

    @Test func fallBackMarginCountsLocalDaysAcrossAnExtraHour() throws {
        let saved = PlanDay(year: 2031, month: 10, day: 20)
        let exam = try archive(linked(saved.startDate(in: calendar)))
        let window = try StudyReadWindow(archives: [exam], today: day(18), calendar: calendar, availableBytes: 512 << 20)
        #expect(window.range.upperBound == PlanDay(year: 2031, month: 11, day: 3))
    }

    @Test func extremeImportsDoNotExpandTheReadOrSuppressShorterDeadlines() throws {
        let near = try archive(.manual(day(19)))
        let extreme = try archive(.manual(PlanDay(year: 9999, month: 12, day: 31)))
        let invalid = try archive(linked(Date(timeIntervalSinceReferenceDate: .greatestFiniteMagnitude)))
        let past = try archive(linked(Date(timeIntervalSinceReferenceDate: -.greatestFiniteMagnitude)))
        let values = try StudyGoalBackup.validate([extreme, invalid, near, past].map(StudyGoalBackup.init))
        let window = try StudyReadWindow(archives: values, today: day(18), calendar: calendar, availableBytes: 512 << 20)
        #expect(window.range == day(18)...day(19))
        #expect(window.excluded == [extreme.id, invalid.id, past.id])
        let schedule = try StudySchedule(archives: values, snapshot: snapshot(), excluded: window.excluded)
        #expect(schedule.excludedGoalIDs == window.excluded)
        #expect(schedule.sessions.map { $0.allocation.goalID } == [near.id])
        #expect(schedule.plan.shortfallMinutes == 0)
    }

    @Test func availableMemoryChangesWhichWindowsFitWithoutChangingTheGoals() throws {
        let near = try archive(.manual(day(19)))
        let date = PlanDay(year: 2042, month: 1, day: 2)
        let far = try archive(.manual(date))
        let limited = try StudyReadWindow(archives: [far, near], today: day(18), calendar: calendar, availableBytes: 1 << 20)
        let recovered = try StudyReadWindow(archives: [near, far], today: day(18), calendar: calendar, availableBytes: 512 << 20)
        #expect(limited.range == day(18)...day(19))
        #expect(limited.excluded == [far.id])
        #expect(recovered.range == day(18)...date)
        #expect(recovered.excluded.isEmpty)
    }

    @Test func unavailableCalendarDoesNotExtendAManualRead() throws {
        let near = try archive(.manual(day(19)))
        let distant = try archive(linked(PlanDay(year: 2035, month: 6, day: 1).startDate(in: calendar)))
        let goals = [distant, near]
        let window = try StudyReadWindow(archives: goals, today: day(18), calendar: calendar, canReadCalendar: false)
        #expect(window.range == day(18)...day(19))
        #expect(window.excluded.isEmpty)
        let result = try StudySchedule(archives: goals, snapshot: snapshot(access: false), excluded: window.excluded)
        #expect(result.plan.unresolvedGoalIDs == [distant.id])
        #expect(result.sessions.map(\.original) == [near])
    }

    @Test func skippedLocalExamCannotInvalidateTheOtherGoals() throws {
        var local = calendar
        local.timeZone = try #require(TimeZone(identifier: "Pacific/Apia"))
        let start = PlanDay(year: 2011, month: 12, day: 29)
        let skipped = try archive(.manual(PlanDay(year: 2011, month: 12, day: 30)))
        let valid = try archive(.manual(PlanDay(year: 2011, month: 12, day: 31)))
        let window = try StudyReadWindow(archives: [skipped, valid], today: start, calendar: local)
        #expect(window.range == start...PlanDay(year: 2011, month: 12, day: 31))
        #expect(window.excluded == [skipped.id])
    }

    @Test func cancelledCalculationDoesNotPublishASchedule() async throws {
        let goal = try archive(.manual(day(19)))
        let read = snapshot()
        let calculation = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await StudySchedule.calculate(archives: [goal], snapshot: read, excluded: [])
        }
        await #expect(throws: CancellationError.self) { try await calculation.value }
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

extension StudyScheduleTests {
    @Test func scopedCardsShareTheBudgetWithoutSharingAManualBookingIdentity() async throws {
        let scope = StudyGoalScope.deck(UUID())
        let id = UUID()
        let unit = StudyUnit(id: id, title: "Unit", initialMinutes: 1, reviewMinutes: 1)
        let goal = StudyGoal(id: id, title: "Exam", exam: .manual(day(19)), units: [unit], scopes: [scope])
        let archive = try StudyGoalArchive(goal: goal)
        let card = StudyPlan.Card(id: UUID())
        let schedule = try await StudySchedule.calculate(archives: [archive], snapshot: snapshot(), excluded: [],
                                                         visibleCards: [scope: [card, card]])
        #expect(schedule.sessions.count == 2)
        #expect(Set(schedule.sessions.map(\.id)).count == 2)
        let session = try #require(schedule.sessions.first { $0.allocation.activity == .cards })
        #expect(session.input.title == StudyBlock.title)
        #expect(!session.id.contains(id.uuidString))
        #expect(!session.id.contains(card.id.uuidString))
        #expect(schedule.plan.days.first?.plannedMinutes == 2)
        let start = day(18).date(wallMinutes: 540, calendar: calendar)
        let event = CalendarEvent(id: "study", externalID: nil, calendarID: "test", title: StudyBlock.title,
                                  start: start, end: start.addingTimeInterval(60), isAllDay: false,
                                  url: URL(string: session.id), isBusy: true, version: "1")
        let busy = snapshot(appointments: [event], workEnd: 542)
        let booked = try StudySchedule(archives: [archive], snapshot: busy, visibleCards: [scope: [card]])
        #expect(booked.plan.days.first?.capacityMinutes == 2)
        #expect(booked.plan.shortfallMinutes == 0)
        #expect(booked.session(for: event) == session)
        var conflict = event
        conflict.id = "overlap"
        conflict.url = nil
        let overlapping = snapshot(appointments: [event, conflict])
        let unavailable = try StudySchedule(archives: [archive], snapshot: overlapping, visibleCards: [scope: [card]])
        #expect(unavailable.session(for: event) == nil)
        #expect(unavailable.plan.goals.first?.cards?.shortfallSeconds == 45)
        let locked = try StudySchedule(archives: [archive], snapshot: busy)
        #expect(locked.session(for: event) == nil)
        #expect(locked.sessions.map(\.allocation.unitID) == [unit.id])
        #expect(locked.plan.goals.first?.cards == nil)
    }
}
