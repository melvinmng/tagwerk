import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct WeekCapacityOverviewTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func day(_ number: Int) -> PlanDay { PlanDay(year: 2026, month: 11, day: number) }

    private func task(_ key: String, source: TaskSource = .local, due: Int? = nil, estimate: Int? = nil) -> TaskItem {
        let date = due.map { DueDate(year: 2026, month: 11, day: $0) }
        return TaskItem(id: TaskID(source: source, rawValue: key), title: key, notes: nil, due: date, priority: nil,
                        estimateMinutes: estimate, isCompleted: false, container: TaskContainer(id: "test", name: "Test", colorHex: nil),
                        url: nil, version: "1", editableFields: [])
    }

    private func overview(_ tasks: [TaskItem], assignments: [TaskID: PlanDay] = [:], blocked: TaskID? = nil,
                          active: Set<TaskID>? = nil, rules: [TaskID: RecurrenceRule] = [:],
                          occurrences: [PlanDay: [RecurringItem]] = [:],
                          worked: [TaskID: Int] = [:], expected: [String: Int] = [:],
                          events: [ImportantDeadline] = [], eventLinks: [String: TaskID] = [:],
                          outside: [TaskID: Set<PlanDay>] = [:]) -> WeekCapacityOverview {
        let now = day(18).date(wallMinutes: 600, calendar: calendar)
        let days = (16...22).map { number -> DeadlineCapacitySnapshot.Day in
            let date = day(number)
            let links: [String: TaskID] = number == 19 ? blocked.map { ["block": $0] } ?? [:] : [:]
            let block = CalendarEvent(id: "block", externalID: nil, calendarID: "test", title: "Work",
                                      start: date.date(wallMinutes: 540, calendar: calendar),
                                      end: date.date(wallMinutes: 600, calendar: calendar), isAllDay: false,
                                      url: nil, isBusy: true, version: "1")
            let input = DeadlineDayInput(day: date, calendar: calendar, schedule: .standard,
                                         events: links.isEmpty ? [] : [block], links: links)
            return .init(input: input, capacity: input.netCapacity(asOf: now, calendar: calendar), isDayOff: number >= 21,
                         blockTaskIDs: Set(links.values), pendingBlockTaskIDs: Set(links.values), occurrences: occurrences[date] ?? [])
        }
        let snapshot = DeadlineCapacitySnapshot(calendar: calendar, asOf: now, hasCalendarAccess: true, days: days,
                                                tasks: tasks, assignments: assignments, recurrenceRules: rules, events: events,
                                                anchors: [:], eventLinks: eventLinks, workedMinutes: worked, expectedMinutes: expected)
        return WeekCapacityOverview(snapshot: snapshot, week: day(16), activeIDs: active ?? Set(tasks.map(\.id)), otherBlockDays: outside)
    }

    @Test func overdueSeriesKeepsOneDeadlineAlongsideItsFirstRemainingOccurrence() throws {
        var repeatTask = task("Review", due: 15, estimate: 120)
        repeatTask.due = DueDate(year: 2026, month: 11, day: 15, hour: 16, minute: 45)
        let hidden = TaskID(source: .reminders, rawValue: repeatTask.id.rawValue)
        let first = RecurringItem(taskID: repeatTask.id, title: repeatTask.title, minutes: 0)
        let second = RecurringItem(taskID: repeatTask.id, title: repeatTask.title, minutes: 45)
        let other = RecurringItem(taskID: hidden, title: repeatTask.title, minutes: 15)
        let result = overview([repeatTask], assignments: [repeatTask.id: day(20)], blocked: repeatTask.id,
                              rules: [repeatTask.id: .daily(interval: 1), hidden: .daily(interval: 1)],
                              occurrences: [day(18): [first, other], day(19): [second]], outside: [repeatTask.id: [day(23)]])
        let row = try #require(result.days[2].rows.first)
        #expect(row.task.due == repeatTask.due && row.occurrenceMinutes == 0)
        #expect(row.assigned == day(20) && row.blocks == [day(19), day(23)])
        #expect(row.choices.isEmpty && row.effort == nil)
        #expect(result.earlier.isEmpty && result.days.flatMap(\.rows).count == 1)
        #expect(result.days.flatMap(\.additionalOccurrences) == [other, second])
    }

    @Test func oneRowPerIdentityKeepsBothDatesAndOnlyUncoveredCorrectedEffort() throws {
        let assigned = task("Report", due: 20, estimate: 120)
        let otherSource = task("Report", source: .reminders, due: 20)
        let undated = task("Undated", estimate: 30)
        let result = overview([assigned, otherSource, undated], assignments: [assigned.id: day(19), undated.id: day(19)],
                              blocked: assigned.id, worked: [assigned.id: 20], expected: [assigned.id.key: 150])
        #expect(result.days.map(\.id) == (16...22).map(day))
        #expect(result.deadlines.count == 2)
        #expect(result.days.flatMap(\.rows).count == 3)
        let thursday = result.days[3]
        #expect(thursday.rows.map(\.id) == [assigned.id, undated.id])
        #expect(thursday.assignedMinutes == 100)
        #expect(thursday.source.capacity.freeMinutes == 480)
        let row = try #require(result.row(for: assigned.id))
        #expect(row.assigned == day(19) && row.task.due == assigned.due)
        #expect(row.blocks == [day(19)] && row.choices.isEmpty)
        #expect(row.effort?.remainingMinutes == 70)
        let unassigned = try #require(result.row(for: otherSource.id))
        #expect(unassigned.choices == (18...22).map(day))
        #expect(unassigned.effort?.remainingMinutes == nil)
    }

    @Test func choicesRespectStartDayExistingPlansWaitingAndRecurrence() {
        var github = task("Issue", source: .github, due: 12)
        github.earliestStartDay = day(20)
        let later = task("Later", due: 22)
        let waiting = task("Waiting", due: 19)
        let repeatTask = task("Repeat", due: 19)
        let stale = task("Stale", due: 15)
        let tasks = [github, later, waiting, repeatTask, stale]
        let active = Set(tasks.map(\.id)).subtracting([waiting.id])
        let result = overview(tasks, assignments: [later.id: day(24), stale.id: day(16)], active: active,
                              rules: [repeatTask.id: .daily(interval: 1)])
        #expect(result.earlier.map(\.id) == [github.id])
        #expect(result.row(for: github.id)?.choices == (20...22).map(day))
        #expect(result.row(for: stale.id)?.choices == (18...22).map(day))
        #expect(result.row(for: later.id)?.assigned == day(24))
        for item in [later, waiting, repeatTask] {
            #expect(result.row(for: item.id)?.choices.isEmpty == true)
        }
    }

    @Test func anotherCalendarTimeStaysVisibleAndAnOutsideBlockPreventsQuickAssignment() throws {
        var report = task("Report", due: 19)
        report.due = DueDate(year: 2026, month: 11, day: 19, hour: 11)
        let events = [11, 14].map { hour in
            ImportantDeadline(id: "event-\(hour)", title: report.title, day: day(19),
                              time: day(19).date(wallMinutes: hour * 60, calendar: calendar),
                              kind: .markedEvent, taskID: nil, eventID: "\(hour)")
        }
        let result = overview([report], events: events, eventLinks: ["11": report.id, "14": report.id],
                              outside: [report.id: [day(25)]])
        let row = try #require(result.row(for: report.id))
        #expect(row.choices.isEmpty && row.blocks == [day(25)])
        #expect(result.days.flatMap(\.events) == [events[1]])
    }

    @Test func blockWithoutAssignmentPreventsASecondPlanAndEpicSuppliesAnEarlierDeadline() {
        var task = task("Child", due: 25, estimate: 100)
        task.epic = EpicInfo(id: "parent", number: 1, title: "Parent",
                             due: DueDate(year: 2026, month: 11, day: 20), isEpic: true)
        let result = overview([task], blocked: task.id)
        #expect(result.deadlines.first?.due?.day == 20)
        #expect(result.days[3].rows.map(\.id) == [task.id])
        #expect(result.days[3].assignedMinutes == 0)
        #expect(result.row(for: task.id)?.choices.isEmpty == true)
        #expect(result.row(for: task.id)?.effort?.remainingMinutes == 40)
    }
}
