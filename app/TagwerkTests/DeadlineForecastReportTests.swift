import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct DeadlineForecastReportTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func day(_ number: Int) -> PlanDay { PlanDay(year: 2026, month: 11, day: number) }
    private func due(_ number: Int, _ hour: Int? = nil) -> DueDate {
        DueDate(year: 2026, month: 11, day: number, hour: hour)
    }

    private func task(_ key: String, _ date: DueDate?, _ minutes: Int?, source: TaskSource = .local) -> TaskItem {
        TaskItem(id: TaskID(source: source, rawValue: key), title: key, notes: nil, due: date, priority: nil,
                 estimateMinutes: minutes, isCompleted: false, container: TaskContainer(id: "list", name: "List", colorHex: nil),
                 url: nil, version: "1", editableFields: [])
    }

    private func read(_ tasks: [TaskItem], assignments: [TaskID: PlanDay] = [:], history: [String: Int] = [:],
                      events: [ImportantDeadline] = [], anchors: [TaskID: DueDate] = [:], links: [String: TaskID] = [:],
                      recurring: [TaskID: Int] = [:], simulation: Int? = nil, blocked: Set<TaskID> = [],
                      scope: DeadlineForecastScope? = nil, active: [TaskItem]? = nil) throws -> DeadlineForecastReport {
        let now = day(18).date(wallMinutes: 600, calendar: calendar)
        let days = (18...22).map { number -> DeadlineCapacitySnapshot.Day in
            let input = DeadlineDayInput(day: day(number), calendar: calendar, schedule: .standard, lunch: 720..<780,
                                         recurringMinutes: number == 18 ? recurring : [:])
            return .init(input: input, capacity: input.netCapacity(asOf: now, calendar: calendar), isDayOff: number >= 21,
                         blockTaskIDs: [], pendingBlockTaskIDs: [], occurrences: [])
        }
        let snapshot = DeadlineCapacitySnapshot(calendar: calendar, asOf: now, hasCalendarAccess: true, days: days,
                                                tasks: tasks, assignments: assignments, recurrenceRules: recurring.mapValues { _ in .daily(interval: 1) },
                                                events: events, anchors: anchors, eventLinks: links, workedMinutes: [:], expectedMinutes: history)
        return try DeadlineForecastReport(snapshot: snapshot, scope: scope ?? .calendar(day(16)...day(22)),
                                          active: active ?? tasks, blockIDs: blocked, usesHistory: !history.isEmpty, simulation: simulation)
    }

    @Test func timedLimitCanFailEvenWhenLaterDemandFits() throws {
        var first = task("Report", due(18, 11), 50)
        first.priority = .p1
        let later = task("Review", due(19), 60)
        let report = try read([first, later], history: [first.id.key: 95])
        let limit = try #require(report.peak)
        #expect(limit.id == due(18, 11))
        #expect(limit.tasks.first?.priority == .p1)
        #expect(limit.balance.freeMinutes == 60)
        #expect(limit.balance.nominalOpenMinutes == 50)
        #expect(limit.balance.correctedOpenMinutes == 95)
        #expect(limit.shortage == 35)
        #expect(report.tightDays.map(\.id) == [day(18)])
        #expect(report.limits.last?.shortage == 0)
        #expect(report.limits.last?.balance.correctedOpenMinutes == 155)
        let off = try read([first, later])
        #expect(off.tightDays.isEmpty && off.usesHistory == false)
    }

    @Test func crossedMilestonesNeverCountTheSameIssueTwice() throws {
        var issue = task("Design", due(22), 90, source: .github)
        issue.priority = .p1
        issue.epic = EpicInfo(id: "one", number: 12, title: "Release", due: due(21), isEpic: true)
        issue.statuses = [SubContainerStatus(subContainerID: "board", subContainerName: "Board", current: nil,
                                             options: [], isWritable: false, due: due(20))]
        var second = task("Implement", due(23), 80, source: .github)
        second.epic = issue.epic
        second.statuses = issue.statuses
        let event = ImportantDeadline(id: "event:e", title: "Demo", day: day(19), time: nil,
                                      kind: .deadlineCalendar, taskID: nil, eventID: "e")
        let report = try read([issue, second], events: [event], anchors: [issue.id: due(19)], links: ["e": issue.id])
        #expect(report.limits.map(\.id) == [due(19), due(20), due(21), due(22)])
        #expect(report.limits.map { $0.balance.nominalOpenMinutes } == [90, 170, 170, 170])
        #expect(report.limits.first?.events == [event])
        #expect(report.limits[1].placements.map(\.subContainerID) == ["board"])
        #expect(report.limits[2].epics.map(\.title) == ["Release"])
        #expect(report.limits[3].laterMilestones.map(\.id) == [issue.id])
    }

    @Test func projectUsesItsOwnBoardEstimatesAndIncludesItemsOutsideThePersonalSelection() throws {
        let reference = ProjectProgressReference(kind: .gitHubProject, id: "board", title: "Board")
        let own = task("one", due(18), 360, source: .github)
        let other = task("one", due(18), 240)
        let facts = [
            ProjectItemFact(id: "one", title: "Issue", due: due(20), estimateMinutes: 75),
            ProjectItemFact(id: "two", title: "Other", due: due(21), estimateMinutes: 15),
            ProjectItemFact(id: "two", title: "Copy", due: due(21), estimateMinutes: 15),
            ProjectItemFact(id: "old", title: "Done", state: .completed, due: due(19)),
            ProjectItemFact(id: "hidden", title: "Archived", due: due(18), isArchived: true)
        ]
        let scope = DeadlineForecastScope.project(reference, facts: facts, incomplete: true)
        let selected = scope.tasks(from: [own, other])
        #expect(selected.map(\.id.rawValue) == ["one", "two"])
        #expect(selected.first?.estimateMinutes == 75 && selected.first?.due == due(20))
        let event = ImportantDeadline(id: "e", title: "Private", day: day(18), time: nil,
                                      kind: .markedEvent, taskID: nil, eventID: "e")
        let report = try read(selected, events: [event], links: ["e": other.id], scope: scope, active: [own, other])
        #expect(report.limits.map(\.id) == [due(20), due(21)])
        #expect(report.limits.last?.balance.nominalOpenMinutes == 90)
        #expect(report.candidates.map(\.id) == [own.id])
        #expect(report.scope == scope)
    }

    @Test func projectOnlyEpicBindsItsOwnChildrenWithoutMatchingAnotherRepository() throws {
        let reference = ProjectProgressReference(kind: .gitHubProject, id: "board", title: "Board")
        let parent = ProjectItemFact(id: "epic", title: "Ship", number: 7, due: due(19), estimateMinutes: 10,
                                     repository: "a/b", labels: ["epic"])
        let link = ProjectIssueLink(number: 7, title: "Ship")
        let child = ProjectItemFact(id: "issue", title: "Demo", due: due(21), estimateMinutes: 75, repository: "a/b", parent: link)
        let other = ProjectItemFact(id: "other", title: "Other", due: due(21), estimateMinutes: 30, repository: "c/d", parent: link)
        let scope = DeadlineForecastScope.project(reference, facts: [parent, child, other], incomplete: false)
        let report = try read(scope.tasks(from: []), scope: scope, active: [])
        #expect(report.limits.map(\.id) == [due(19), due(21)])
        #expect(report.limits.map { $0.balance.nominalOpenMinutes } == [85, 115])
        #expect(report.limits.first?.tasks.filter(\.isEpic).count == 1)
        #expect(report.limits.first?.epics.isEmpty == true)
        #expect(report.candidates.isEmpty)
    }

    @Test func recurringPriorityKeepsItsCheckpointWithoutCountingTheOccurrenceTwice() throws {
        var item = task("Standup", due(18, 12), 45)
        item.priority = .p1
        let report = try read([item], recurring: [item.id: 45])
        let limit = try #require(report.limits.first)
        #expect(limit.laterMilestones.map(\.id) == [item.id])
        #expect(limit.occurrences.isEmpty)
        #expect(limit.balance.freeMinutes == 75)
        #expect(limit.balance.nominalOpenMinutes == 0)
        #expect(report.days.first?.capacity.recurringMinutes == 45)
    }

    @Test func timedOccurrenceHasItsOwnLabelAndNoOneOffEstimateOrAdvanceAction() throws {
        let daily = task("Review", due(18, 11), nil)
        let report = try read([daily], recurring: [daily.id: 75], simulation: 30)
        let limit = try #require(report.limits.first)
        #expect(limit.occurrences.map(\.id) == [daily.id])
        #expect(limit.tasks.isEmpty && limit.laterMilestones.isEmpty)
        #expect(limit.shortage == 15)
        #expect(report.missingCount == 0 && report.candidates.isEmpty)
    }

    @Test func standardDurationIsAnExplicitSimulationAndMissingEstimatesStayVisible() throws {
        let a = task("Missing", due(18, 11), nil)
        let b = task("Zero", due(18, 11), 0)
        let c = task("Assigned", nil, nil)
        let assignments = [a.id: day(18), c.id: day(18)]
        let known = try read([a, b, c], assignments: assignments)
        let simulated = try read([a, b, c], assignments: assignments, simulation: 50)
        #expect(known.missingCount == 3 && simulated.missingCount == 3)
        #expect(known.limits[0].balance.nominalOpenMinutes == 0)
        #expect(simulated.limits[0].risk.missingEstimateCount == 2)
        #expect(simulated.limits[0].balance.nominalOpenMinutes == 100)
        #expect(simulated.limits[0].shortage == 40)
        #expect(simulated.days[0].missingCount == 2 && simulated.days[0].assignedMinutes == 100)
        #expect(simulated.days[0].capacity.freeMinutes == known.days[0].capacity.freeMinutes)
        #expect(simulated.limits[0].risk.known == known.limits[0].balance)
    }

    @Test func dailyAndRecurringOverflowAreSeparateFromCumulativeDemand() throws {
        let recurring = task("Daily", due(18), 90)
        let future = task("Later", due(20), 30)
        let result = try read([recurring, future], assignments: [future.id: day(18), recurring.id: day(18)],
                              recurring: [recurring.id: 450])
        #expect(result.tightDays.map(\.id) == [day(18)])
        #expect(result.days[0].capacity.recurringOverflowMinutes == 30)
        #expect(result.days[0].assignedMinutes == 30 && result.days[0].assignedOverflow == 30)
        #expect(result.limits.count == 1 && result.limits[0].balance.nominalOpenMinutes == 30)
        #expect(result.limits[0].shortage == 0)
    }

    @Test func advancementRespectsStartDayCurrentAssignmentAndExistingBlocks() throws {
        var issue = task("Start", due(22), 60, source: .github)
        issue.earliestStartDay = day(19)
        let block = task("Block", due(22), 30)
        let late = task("Late", due(18), 30)
        let waiting = task("Waiting", due(19), 15)
        let report = try read([issue, block, late, waiting], assignments: [issue.id: day(20), late.id: day(21)],
                              blocked: [block.id], active: [issue, block, late])
        let choice = try #require(report.candidates.first { $0.id == issue.id })
        #expect(choice.permits(day(19)))
        #expect(!choice.permits(day(18)) && !choice.permits(day(20)))
        #expect(report.candidates.first { $0.id == block.id }?.permits(day(19)) == false)
        #expect(report.candidates.first { $0.id == late.id }?.permits(day(18)) == true)
        #expect(!report.candidates.contains { $0.id == waiting.id })
    }

    @Test func undatedAssignmentCanBeAdvancedFromAnOverloadedDayWithoutAddingDemandAtADeadline() throws {
        let task = task("Undated", nil, 550)
        let report = try read([task], assignments: [task.id: day(19)])
        #expect(report.limits.isEmpty)
        #expect(report.tightDays.map(\.id) == [day(19)])
        let choice = try #require(report.candidates.first)
        #expect(choice.due == nil && choice.permits(day(18)))
        #expect(!choice.permits(day(19)))
    }

    @Test func monthEndsAtTheLastLocalDateAndProjectHorizonHasNoWeekLimit() {
        let leap = PlanDay(year: 2028, month: 2, day: 14)
        let scope = DeadlineForecastScope.month(containing: leap, calendar: calendar)
        #expect(scope.interval(today: day(18), calendar: calendar, tasks: []) == day(18)...PlanDay(year: 2028, month: 2, day: 29))
        let far = DueDate(year: 2033, month: 3, day: 8)
        let project = DeadlineForecastScope.project(.local(title: "Project"), facts: [], incomplete: false)
        let open = task("Project", far, 40)
        #expect(project.interval(today: day(18), calendar: calendar, tasks: [open]) == day(18)...PlanDay(far))
    }
}
