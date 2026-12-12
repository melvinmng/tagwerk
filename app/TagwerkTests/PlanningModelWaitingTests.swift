import Foundation
import RemindersKit
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// Where resting waiting tasks are left out of the plan, and what the day page shows for due follow-ups. All names are invented.
@MainActor
struct PlanningModelWaitingTests {
    let container: ModelContainer
    let settings: AppSettings
    let calendarStore = FakeCalendarStore()
    let accessStore = FakeAccessStore()
    let planStore: PlanStore
    let blocks: BlockPlanner
    let store: WaitingStore
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        settings.planCalendarID = "plan"
        settings.bufferMinutes = 0
        planStore = PlanStore(context: container.mainContext)
        blocks = BlockPlanner(store: calendarStore, planStore: planStore, links: EventLinkStore(context: container.mainContext),
                              settings: settings, calendar: calendar)
        store = WaitingStore(context: container.mainContext, now: testNow, calendar: calendar)
    }

    private func later(_ days: Int) -> PlanDay { today.adding(days: days, calendar: calendar) }

    private func due(_ days: Int) -> DueDate {
        let day = later(days)
        return DueDate(year: day.year, month: day.month, day: day.day)
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    /// A plan over local tasks, wired to the waiting store the way the app does it.
    private func makePlan(_ tasks: [TaskItem]) async -> (model: PlanningModel, taskList: TaskListModel) {
        let local = FakeTaskProvider(source: .local, tasks: tasks)
        let taskList = TaskListModel(providers: [local], now: testNow, calendar: calendar)
        WaitingWiring.connect(store: store, taskList: taskList)
        await taskList.reload()
        let model = PlanningModel(taskList: taskList, calendarStore: calendarStore, reminderStore: accessStore,
                                  planStore: planStore, efforts: RecurringEffortStore(context: container.mainContext),
                                  blocks: blocks, settings: settings, marks: EventMarkStore(context: container.mainContext),
                                  now: testNow, calendar: calendar)
        await model.reload()
        return (model, taskList)
    }

    private func wait(_ task: TaskItem, followUp: PlanDay?, person: String = "Anna Weber") {
        store.set(WaitingDraft(personName: person, note: "Geheime Notiz", followUp: followUp), for: task)
    }

    private func id(_ title: String) -> TaskID { TaskID(source: .local, rawValue: title) }

    // MARK: Dormant tasks are left out (criterion 16)

    @Test func dormant_withStalePlannedDay_notInOverdue_notInLeftovers() async {
        let task = makeTask("Rückruf", source: .local)
        planStore.assign(task.id, to: later(-1))
        let (model, taskList) = await makePlan([task])
        // Without a mark the task stays where it was left.
        #expect(model.overdue.map(\.title) == ["Rückruf"])
        #expect(model.openFromToday.isEmpty)

        wait(task, followUp: later(1))
        #expect(taskList.waitingState(of: task) == .dormant)
        await model.reload()
        #expect(model.overdue.isEmpty)
        #expect(model.openFromToday.isEmpty && model.leftFromToday.isEmpty)
    }

    @Test func dormant_dueOnALaterDay_notInOpenOfThatDay() async throws {
        let task = makeTask("Abgabe", source: .local, due: due(1))
        let (model, _) = await makePlan([task])
        model.scope = .week
        await model.reload()
        let tomorrow = try #require(model.days.first { $0.day == later(1) })
        #expect(tomorrow.openToday.map(\.title) == ["Abgabe"])

        // The rule always reads today (A1): a task resting until after its due day is missing on that day's page.
        wait(task, followUp: later(5))
        await model.reload()
        let after = try #require(model.days.first { $0.day == later(1) })
        // Its own due day is still ahead of today, so it rests; the due day only brings it back when it is reached.
        #expect(after.openToday.isEmpty)
    }

    @Test func dormant_notInUnplanned_notInWidgetCount() async {
        let resting = makeTask("Logo-Varianten", source: .local)
        let plain = makeTask("Einkaufen", source: .local)
        let (model, _) = await makePlan([resting, plain])
        #expect(Set(model.unplanned.map(\.title)) == ["Logo-Varianten", "Einkaufen"])

        wait(resting, followUp: later(3))
        await model.reload()
        #expect(model.unplanned.map(\.title) == ["Einkaufen"])
        let snapshot = model.snapshotUnplanned(today: today)
        #expect(snapshot.count == 1 && snapshot.titles == ["Einkaufen"])
    }

    @Test func followUpDue_isUnplannedAgain() async {
        let task = makeTask("Logo-Varianten", source: .local)
        let (model, _) = await makePlan([task])
        wait(task, followUp: later(1))
        await model.reload()
        #expect(model.unplanned.isEmpty)
        // The follow-up day comes: no reload of the list, the clock decides.
        wait(task, followUp: today)
        await model.reload()
        #expect(model.unplanned.map(\.title) == ["Logo-Varianten"])
    }

    // MARK: Follow-ups on today's page (criterion 18)

    @Test func followUps_holdDueFollowUpsWithoutDueDate() async {
        let none = makeTask("Rückruf Steuerberater", source: .local)
        let laterDue = makeTask("Angebot prüfen", source: .local, due: due(4))
        let resting = makeTask("Logo-Varianten", source: .local)
        let (model, _) = await makePlan([none, laterDue, resting])
        wait(none, followUp: later(-3))
        wait(laterDue, followUp: today)
        wait(resting, followUp: later(3))
        await model.reload()
        // Longest overdue first.
        #expect(model.followUps.map(\.title) == ["Rückruf Steuerberater", "Angebot prüfen"])
    }

    @Test func followUps_skipPlannedFromTodayAndBlockedToday() async throws {
        let planned = makeTask("Geplant", source: .local)
        let blocked = makeTask("Mit Block", source: .local)
        let open = makeTask("Offen", source: .local)
        let (model, _) = await makePlan([planned, blocked, open])
        planStore.assign(planned.id, to: today)
        _ = try blocks.createBlock(for: blocked, start: at(18, 14), minutes: 60)
        for task in [planned, blocked, open] { wait(task, followUp: today) }
        await model.reload()
        #expect(model.followUps.map(\.title) == ["Offen"])
    }

    @Test func followUps_skipTasksDueTodayOrOverdue_theyStayInTheirSection() async {
        let dueToday = makeTask("Vertrag zurückschicken", source: .local, due: due(0))
        let overdue = makeTask("Frist verpasst", source: .local, due: due(-2))
        let staleDay = makeTask("Liegen geblieben", source: .local)
        let (model, _) = await makePlan([dueToday, overdue, staleDay])
        planStore.assign(staleDay.id, to: later(-2))
        for task in [dueToday, overdue, staleDay] { wait(task, followUp: today) }
        await model.reload()
        #expect(model.followUps.isEmpty)
        let page = model.days.first { $0.day == today }
        #expect(page?.openToday.map(\.title) == ["Vertrag zurückschicken"])
        // Due before today, or planned for an earlier day: "Überfällig", each task once.
        #expect(Set(model.overdue.map(\.title)) == ["Frist verpasst", "Liegen geblieben"])
    }

    @Test func capacity_unchangedByFollowUps_untilCommitted() async throws {
        let task = makeTask("Rückruf Steuerberater", source: .local)
        let (model, _) = await makePlan([task])
        let before = try #require(model.days.first { $0.day == today }).capacity
        wait(task, followUp: today)
        await model.reload()
        #expect(model.followUps.map(\.title) == ["Rückruf Steuerberater"])
        let during = try #require(model.days.first { $0.day == today }).capacity
        #expect(during == before)
        #expect(during.untimedCount == 0)

        // Committed to the day, the task counts like any planned task (WA13a).
        await model.commitToShownDay(task.id)
        let after = try #require(model.days.first { $0.day == today }).capacity
        #expect(after.untimedCount == 1 && after.untimedMinutes == 30)
        #expect(model.followUps.isEmpty)
    }

    // MARK: The hint "n wartende Aufgaben ruhen" (criterion 17)

    @Test func dormantCount_andNextFollowUpDay() async {
        let a = makeTask("Logo-Varianten", source: .local)
        let b = makeTask("Kaution zurück?", source: .local)
        let c = makeTask("Folien einsammeln", source: .local, due: due(4))
        let d = makeTask("Nachfassen fällig", source: .local)
        let (model, _) = await makePlan([a, b, c, d])
        #expect(model.dormantCount == 0 && model.nextFollowUpDay == nil)
        wait(a, followUp: later(3))
        wait(b, followUp: later(7))
        wait(c, followUp: nil)
        wait(d, followUp: today)
        await model.reload()
        #expect(model.dormantCount == 3)
        #expect(model.nextFollowUpDay == later(3))
    }

    @Test func dormantCount_withoutAnyFollowUpDay_hasNoNextDay() async {
        let task = makeTask("Folien einsammeln", source: .local, due: due(4))
        let (model, _) = await makePlan([task])
        wait(task, followUp: nil)
        await model.reload()
        #expect(model.dormantCount == 1 && model.nextFollowUpDay == nil)
    }

    // MARK: What a resting task keeps (review focus 1)

    @Test func dormant_keepsItsTimeBlockAsABlock() async throws {
        let task = makeTask("Logo-Varianten", source: .local)
        let (model, _) = await makePlan([task])
        let block = try blocks.createBlock(for: task, start: at(18, 14), minutes: 60)
        wait(task, followUp: later(3))
        await model.reload()
        let plan = try #require(model.days.first { $0.day == today })
        #expect(plan.blocks.map(\.id) == [block.id])
        #expect(plan.events.isEmpty)
    }

    @Test func dormant_keepsDeadlineCard() async {
        var task = makeTask("Angebot prüfen", source: .local, due: due(5))
        task.priority = .p1
        let (model, _) = await makePlan([task])
        wait(task, followUp: later(3))
        await model.reload()
        #expect(model.upcomingDeadlines.map(\.title) == ["Angebot prüfen"])
    }

    @Test func dormant_keepsAssignmentThroughPrune() async {
        let task = makeTask("Logo-Varianten", source: .local)
        let (model, _) = await makePlan([task])
        planStore.assign(task.id, to: later(2))
        wait(task, followUp: later(3))
        await model.reload()
        #expect(planStore.assignment(for: task.id) == later(2))
    }

    @Test func futureDayPage_usesTodaysState() async throws {
        let task = makeTask("Folien einsammeln", source: .local, due: due(2))
        let (model, _) = await makePlan([task])
        let plain = try #require(await model.dayPage(later(2))).plan
        #expect(plain.openToday.map(\.title) == ["Folien einsammeln"])
        wait(task, followUp: later(6))
        // Resting today, so missing on the page of its due day as well (A1); the deadline card keeps it elsewhere.
        let resting = try #require(await model.dayPage(later(2))).plan
        #expect(resting.openToday.isEmpty)
    }

    @Test func markChange_reloadsThePlan() async {
        let task = makeTask("Rückruf", source: .local)
        let (model, taskList) = await makePlan([task])
        #expect(model.unplanned.map(\.title) == ["Rückruf"])
        // The store change refreshes the task list's marks; the plan view reloads on that (`PlanView.onChange`).
        wait(task, followUp: later(2))
        #expect(taskList.waitingMarks[task.id.key] != nil)
        await model.reload()
        #expect(model.unplanned.isEmpty && model.dormantCount == 1)
        _ = store.remove(task.id)
        #expect(taskList.waitingMarks.isEmpty)
        await model.reload()
        #expect(model.unplanned.map(\.title) == ["Rückruf"] && model.dormantCount == 0)
    }
}
