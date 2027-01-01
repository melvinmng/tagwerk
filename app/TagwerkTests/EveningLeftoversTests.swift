import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct EveningLeftoversTests {
    private let container: ModelContainer
    private let planning: PlanningModel
    private let leftovers = EveningLeftovers()
    private let local = FakeTaskProvider(source: .local, tasks: [makeTask("Call", source: .local)])
    private let github = FakeTaskProvider(source: .github, tasks: [makeTask("Issue", source: .github)])
    private let firstAllowed = PlanDay(year: 2026, month: 11, day: 23)

    init() async throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let calendar = testCalendar()
        let settings = try AppSettings.current(in: context)
        let store = FakeCalendarStore()
        let plans = PlanStore(context: context)
        let blocks = BlockPlanner(store: store, planStore: plans, links: EventLinkStore(context: context),
                                  settings: settings, calendar: calendar)
        github.tasks[0].earliestStartDay = firstAllowed
        let list = TaskListModel(providers: [local, github], now: testNow, calendar: calendar)
        planning = PlanningModel(taskList: list, calendarStore: store, reminderStore: FakeAccessStore(),
                                 planStore: plans, efforts: RecurringEffortStore(context: context),
                                 blocks: blocks, settings: settings, marks: EventMarkStore(context: context),
                                 now: testNow, calendar: calendar)
        await list.reload()
        await planning.reload()
        let rows = [local.tasks[0], github.tasks[0]].map {
            LeftoverSheet.Report.Unplaced(id: $0.id, title: $0.title, due: nil)
        }
        leftovers.show(.init(moved: 0, late: 0, unplaced: rows.count, moves: [], unplacedTasks: rows))
    }

    @Test func rejectedMovesKeepRowUntilAllowedDate() async throws {
        let id = github.tasks[0].id
        let original = leftovers.report
        let next = try #require(planning.nextPlanDay)
        for day in [next, firstAllowed.adding(days: -1, calendar: planning.calendar)] {
            let attempt = try #require(leftovers.resolve(id, action: .move(day), planning: planning))
            await attempt.value
            #expect(leftovers.report == original)
            #expect(leftovers.failures[id] != nil)
            #expect(leftovers.pending.isEmpty)
            #expect(planning.planStore.assignment(for: id) == nil)
        }
        let retry = try #require(leftovers.resolve(id, action: .move(firstAllowed), planning: planning))
        await retry.value
        #expect(planning.planStore.assignment(for: id) == firstAllowed)
        #expect(leftovers.failures.isEmpty)
        #expect(leftovers.report?.unplacedTasks.map(\.id) == [local.tasks[0].id])
        #expect(leftovers.report?.unplaced == 1)
    }

    @Test func uncommittedDayDoesNotReportSuccessOrPreventRetry() async throws {
        let id = local.tasks[0].id
        let context = container.mainContext
        context.autosaveEnabled = false
        context.insert(DayAssignment(taskKey: id.key, day: firstAllowed))
        #expect(planning.plannedDay(of: id) == firstAllowed)
        #expect(!planning.planStore.confirmsAssignment(id, to: firstAllowed))

        let retry = try #require(leftovers.resolve(id, action: .move(firstAllowed), planning: planning))
        await retry.value
        #expect(planning.planStore.confirmsAssignment(id, to: firstAllowed))
        #expect(leftovers.failures[id] == nil)
        #expect(leftovers.report?.unplacedTasks.contains { $0.id == id } == false)
    }

    @Test func unchangedDayAndPrunedAssignmentKeepRow() async throws {
        let id = local.tasks[0].id
        let original = leftovers.report
        planning.planStore.assign(id, to: planning.today)
        let unchanged = try #require(leftovers.resolve(id, action: .move(planning.today), planning: planning))
        await unchanged.value
        #expect(leftovers.report == original)
        #expect(leftovers.failures[id] != nil)
        #expect(planning.lastMove == nil)

        local.tasks = []
        await planning.taskList.reload()
        let pruned = try #require(leftovers.resolve(id, action: .move(firstAllowed), planning: planning))
        await pruned.value
        #expect(planning.plannedDay(of: id) == nil)
        #expect(leftovers.report == original)
        #expect(leftovers.failures[id] != nil)
    }

    @Test func failedCompletionCanBeRetriedAndLastRowClearsCount() async throws {
        let id = local.tasks[0].id
        let original = leftovers.report
        local.applyError = .accessDenied
        let attempt = try #require(leftovers.resolve(id, action: .complete, planning: planning))
        await attempt.value
        #expect(leftovers.report == original)
        #expect(leftovers.failures[id] != nil)
        #expect(leftovers.pending.isEmpty)

        local.applyError = nil
        let retry = try #require(leftovers.resolve(id, action: .complete, planning: planning))
        await retry.value
        #expect(leftovers.failures.isEmpty)
        #expect(leftovers.report?.unplacedTasks.map(\.id) == [github.tasks[0].id])
        let move = try #require(leftovers.resolve(github.tasks[0].id, action: .move(firstAllowed), planning: planning))
        await move.value
        #expect(leftovers.report?.unplacedTasks.isEmpty == true)
        #expect(leftovers.report?.unplaced == 0)
    }

    @Test(arguments: [true, false])
    func duplicateTapsAndLateResultsCannotChangeReplacementReport(fails: Bool) async throws {
        let id = local.tasks[0].id
        let original = try #require(leftovers.report)
        let gate = Gate()
        local.applyGate = gate
        if fails { local.applyError = .accessDenied }
        let write = try #require(leftovers.resolve(id, action: .complete, planning: planning))
        #expect(leftovers.resolve(id, action: .complete, planning: planning) == nil)
        await gate.waitUntilEntered()
        #expect(leftovers.report == original)
        #expect(leftovers.pending == [id])
        leftovers.show(original)
        #expect(leftovers.resolve(id, action: .move(firstAllowed), planning: planning) == nil)
        gate.open()
        await write.value
        #expect(local.appliedEdits.count == 1)
        #expect(leftovers.report == original)
        #expect(leftovers.failures.isEmpty)
        #expect(leftovers.pending.isEmpty)
    }
}
