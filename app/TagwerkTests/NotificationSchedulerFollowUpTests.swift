import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The follow-up notifications of waiting marks: one request per mark with a follow-up day, ruled by its own switch.
@MainActor
struct NotificationSchedulerFollowUpTests {
    let container: ModelContainer
    let settings: AppSettings
    let store: WaitingStore
    let center = FakeNotificationCenter()
    let github = FakeTaskProvider(source: .github)
    let local = FakeTaskProvider(source: .local)
    let calendar = testCalendar()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        store = WaitingStore(context: container.mainContext, now: testNow, calendar: testCalendar())
    }

    private func day(_ dayOfMonth: Int) -> PlanDay { PlanDay(year: 2026, month: 11, day: dayOfMonth) }

    private func due(_ dayOfMonth: Int) -> DueDate { DueDate(year: 2026, month: 11, day: dayOfMonth) }

    private func fire(_ dayOfMonth: Int, _ hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: dayOfMonth, hour: hour))!
    }

    private func waitID(_ title: String, source: TaskSource = .local) -> String {
        PlannedNotification.identifier(forFollowUpOf: TaskID(source: source, rawValue: title))
    }

    private func dueID(_ title: String, source: TaskSource = .local) -> String {
        PlannedNotification.identifier(for: TaskID(source: source, rawValue: title))
    }

    private func loadedList(_ providers: [FakeTaskProvider]? = nil) async -> TaskListModel {
        let list = TaskListModel(providers: providers ?? [github, local], now: testNow, calendar: calendar)
        WaitingWiring.connect(store: store, taskList: list)
        await list.reload()
        return list
    }

    private func makeScheduler(_ list: TaskListModel, now: @escaping () -> Date = testNow) -> NotificationScheduler {
        NotificationScheduler(center: center, taskList: list, deadlineEvents: { _, _ in [] }, settings: settings,
                              now: now, calendar: calendar, locale: { Locale(identifier: "de_DE") },
                              followUps: { list.followUpReminders })
    }

    private func mark(_ task: TaskItem, followUp: PlanDay?, person: String = "Anna Weber") {
        store.set(WaitingDraft(personName: person, followUp: followUp), for: task)
    }

    @Test func mark_withFutureFollowUp_addsOneRequest() async {
        let task = makeTask("Angebot", source: .local)
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [waitID("Angebot")])
        let added = center.added.first
        #expect(added?.fireDate == fire(20))
        #expect(added?.title == "Nachfassen: Angebot")
        // The text describes the waiting time on the delivery day, two days after the mark was set.
        #expect(added?.body == "Wartet seit 2 Tagen auf Anna Weber.")
        #expect(added?.target == .task(task.id))
    }

    @Test func overdueLeadDoesNotCreateACatchUpAlarmOrSuppressTheDeadline() async {
        let task = makeTask("Review", source: .local, due: due(20))
        local.tasks = [task]
        let list = await loadedList()
        // Today's 09:00 slot is still available, so a clamp to today would create an unwanted alert.
        let morning = fire(18, 8)
        let scheduler = makeScheduler(list, now: { morning })
        store.set(WaitingDraft(followUp: day(19), leadDays: 1), for: task)
        await scheduler.reschedule()
        #expect(center.pending[waitID(task.title)]?.fireDate == fire(19))
        store.setFollowUp(day(17), for: task.id, leadDays: 3)
        await list.reload()
        #expect(list.followUpReminders.map(\.day) == [day(17)])
        await scheduler.reschedule()
        #expect(center.pending[waitID(task.title)] == nil)
        #expect(center.pending[dueID(task.title)] != nil)
        #expect(center.added.allSatisfy { $0.fireDate > morning })
    }

    @Test func markWithoutFollowUp_plansNothing() async {
        let task = makeTask("Angebot", source: .local)
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: nil)
        await makeScheduler(list).reschedule()
        #expect(center.pending.isEmpty)
    }

    @Test func endingTheMark_removesTheRequest() async {
        let task = makeTask("Angebot", source: .local)
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        _ = store.remove(task.id)
        await scheduler.reschedule()
        #expect(center.pending.isEmpty)
    }

    @Test func movingTheFollowUp_replacesTheRequestOnTheNewDay() async {
        let task = makeTask("Angebot", source: .local)
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        store.setFollowUp(day(23), for: task.id)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [waitID("Angebot")])
        #expect(center.pending[waitID("Angebot")]?.fireDate == fire(23))
    }

    @Test func completingTheTask_removesTheRequest() async {
        let task = makeTask("Angebot", source: .local)
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        await list.complete(task.id)
        await scheduler.reschedule()
        #expect(center.pending.isEmpty)
    }

    @Test func switchOff_removesAllFollowUpRequests() async {
        let task = makeTask("Angebot", source: .local)
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [waitID("Angebot")])
        settings.waitingFollowUpNotifications = false
        await scheduler.reschedule()
        #expect(center.pending.isEmpty)
        settings.waitingFollowUpNotifications = true
        await scheduler.reschedule()
        #expect(center.pendingIDs == [waitID("Angebot")])
    }

    @Test func switchOff_leavesDueRequestsAlone() async {
        let task = makeTask("Angebot", source: .local, due: due(24))
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [dueID("Angebot"), waitID("Angebot")])
        settings.waitingFollowUpNotifications = false
        await scheduler.reschedule()
        #expect(center.pendingIDs == [dueID("Angebot")])
    }

    @Test func switchOff_alsoRemovesRequestsOfASourceThatIsNotLoaded() async {
        let task = makeTask("Issue", source: .github)
        github.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        github.readError = .failed("kaputt")
        await list.reload()
        settings.waitingFollowUpNotifications = false
        await scheduler.reschedule()
        #expect(center.pending.isEmpty)
    }

    @Test func sourceSwitchOff_keepsFollowUps() async {
        let task = makeTask("Angebot", source: .local, due: due(24))
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        settings.localTaskNotifications = false
        await makeScheduler(list).reschedule()
        #expect(center.pendingIDs == [waitID("Angebot")])
    }

    @Test func sourceNotLoaded_keepsPendingFollowUps() async {
        let task = makeTask("Issue", source: .github)
        github.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [waitID("Issue", source: .github)])
        github.readError = .failed("kaputt")
        await list.reload()
        await scheduler.reschedule()
        #expect(center.pendingIDs == [waitID("Issue", source: .github)])
    }

    @Test func sourceSwitchOffWhileSourceNotLoaded_removesOnlyTheDueRequest() async {
        let task = makeTask("Issue", source: .github, due: due(24))
        github.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        let followUp = waitID("Issue", source: .github)
        #expect(center.pendingIDs == [dueID("Issue", source: .github), followUp])

        github.readError = .failed("kaputt")
        await list.reload()
        settings.githubTaskNotifications = false
        await scheduler.reschedule()

        #expect(center.pendingIDs == [followUp])
    }

    @Test func signedOutSource_plansNoFollowUps() async {
        let task = makeTask("Issue", source: .github)
        github.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        github.readError = .signedOut
        await list.reload()
        await scheduler.reschedule()
        #expect(center.pending.isEmpty)
    }

    @Test func detachedMark_stillReminds() async {
        let task = makeTask("Angebot", source: .local)
        local.tasks = [task]
        let list = await loadedList()
        mark(task, followUp: day(20))
        // The task leaves the list; the mark keeps its snapshot and stays on screen as a detached line.
        local.tasks = []
        await list.reload()
        #expect(list.detachedWaitingMarks.count == 1)
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [waitID("Angebot")])
        #expect(center.added.first?.title == "Nachfassen: Angebot")
    }

    @Test func total_neverExceedsTheBudget() async {
        let dueTasks = (0..<60).map { makeTask("Fällig \($0)", source: .local, due: due(19 + $0 % 10)) }
        let waiting = (0..<30).map { makeTask("Wartet \($0)", source: .local) }
        local.tasks = dueTasks + waiting
        let list = await loadedList()
        for (index, task) in waiting.enumerated() { mark(task, followUp: day(19 + index % 10)) }
        let scheduler = makeScheduler(list)
        await scheduler.reschedule()
        #expect(center.pending.count == NotificationBudget.tasksAndDeadlines)
        #expect(scheduler.nextRefill != nil)
        // A second run changes nothing: the same identifiers are never planned twice.
        let before = center.pendingIDs
        await scheduler.reschedule()
        #expect(center.pendingIDs == before)
    }
}
