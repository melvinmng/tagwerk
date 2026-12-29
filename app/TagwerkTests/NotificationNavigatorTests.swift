import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct NotificationNavigatorTests {
    let local = FakeTaskProvider(source: .local)
    let github = FakeTaskProvider(source: .github)

    @Test func payload_roundTrip() {
        let task = PlannedNotification.Target.task(TaskID(source: .github, rawValue: "I_1"))
        let event = PlannedNotification.Target.event(id: "abc", day: PlanDay(year: 2026, month: 11, day: 20))
        #expect(NotificationPayload.target(from: NotificationPayload.userInfo(for: task)) == task)
        #expect(NotificationPayload.target(from: NotificationPayload.userInfo(for: event)) == event)
        #expect(NotificationPayload.target(from: ["foreign": "x"]) == nil)
    }

    @Test func taskTarget_selectsTaskAndKeepsFilter() async {
        local.tasks = [makeTask("A", source: .local, due: nil)]
        let list = TaskListModel(providers: [local])
        await list.reload()
        let navigator = NotificationNavigator()
        navigator.receive(NotificationPayload.userInfo(for: .task(TaskID(source: .local, rawValue: "A"))))
        #expect(navigator.takeRoute(taskList: list) == .task(TaskID(source: .local, rawValue: "A")))
        #expect(navigator.takeRoute(taskList: list) == nil)
    }

    @Test func taskTarget_hiddenByFilter_resetsFilterToAll() async {
        local.tasks = [makeTask("A", source: .local, due: nil)]
        let list = TaskListModel(providers: [local, github])
        await list.reload()
        list.filter = .remote
        let navigator = NotificationNavigator()
        navigator.receive(NotificationPayload.userInfo(for: .task(TaskID(source: .local, rawValue: "A"))))
        _ = navigator.takeRoute(taskList: list)
        #expect(list.filter == .all)
    }

    @Test func taskTarget_gone_showsTasksTabOnly() async {
        let list = TaskListModel(providers: [local])
        await list.reload()
        let navigator = NotificationNavigator()
        navigator.receive(NotificationPayload.userInfo(for: .task(TaskID(source: .local, rawValue: "weg"))))
        #expect(navigator.takeRoute(taskList: list) == .tasksTab)
    }

    @Test func tapOnFollowUpOfAVanishedTask_opensTasksTab() async throws {
        // The follow-up notification carries the same target as a due notification; a task that is gone leads to the tab.
        let list = TaskListModel(providers: [local])
        await list.reload()
        let id = TaskID(source: .local, rawValue: "weg")
        let calendar = testCalendar()
        let now = testNow()
        let today = PlanDay(date: now, calendar: calendar)
        let followUp = FollowUpReminder(taskID: id, title: "Weg", day: today.adding(days: 1, calendar: calendar),
                                        since: today, personName: "")
        let rules = NotificationRules(leadTimeMinutes: 120, includesDeadlineCalendars: false)
        let planned = try #require(notificationPlan(tasks: [], deadlineEvents: [], followUps: [followUp],
                                                    rules: rules, now: now, calendar: calendar).first)
        #expect(planned.id == PlannedNotification.identifier(forFollowUpOf: id))
        let navigator = NotificationNavigator()
        navigator.receive(NotificationPayload.userInfo(for: planned.target))
        #expect(navigator.takeRoute(taskList: list) == .tasksTab)
    }

    @Test func targetBeforeLoad_appliedAfterLoad() async {
        github.tasks = [makeTask("Issue", source: .github, due: nil)]
        let list = TaskListModel(providers: [github])
        let navigator = NotificationNavigator()
        navigator.receive(NotificationPayload.userInfo(for: .task(TaskID(source: .github, rawValue: "Issue"))))
        // GitHub has not loaded yet: wait instead of giving up.
        #expect(navigator.takeRoute(taskList: list) == nil)
        #expect(navigator.hasPendingTarget)
        await list.reload()
        #expect(navigator.takeRoute(taskList: list) == .task(TaskID(source: .github, rawValue: "Issue")))
    }

    @Test func eventTarget_opensDay() async {
        let list = TaskListModel(providers: [])
        let navigator = NotificationNavigator()
        let day = PlanDay(year: 2026, month: 11, day: 20)
        navigator.receive(NotificationPayload.userInfo(for: .event(id: "e", day: day)))
        #expect(navigator.takeRoute(taskList: list) == .day(day))
    }

    @Test func routePayload_goesToTheRouter_notTheNavigator() {
        let navigator = NotificationNavigator()
        let router = AppRouter()
        let delegate = NotificationDelegate(navigator: navigator, router: router)
        delegate.handle(["route": "routine/evening"])
        #expect(router.takeRequest(setupCompleted: true)?.route == .routineEvening)
        #expect(!navigator.hasPendingTarget && navigator.receivedCount == 0)
    }

    @Test func focusPayload_freeAndTaskLinked_goToTheRouter_notTheNavigator() async throws {
        let center = FakeFocusNotificationCenter()
        let scheduler = FocusNotificationScheduler(center: center)
        let future = Date.now.addingTimeInterval(600)

        await scheduler.schedule(FocusPhaseNotice(endingKind: .shortBreak, fireDate: future, taskTitle: nil, taskKey: nil))
        let freePayload = try #require(center.requests[FocusNotificationScheduler.identifier]?.userInfo)
        let freeNavigator = NotificationNavigator()
        let freeRouter = AppRouter()
        NotificationDelegate(navigator: freeNavigator, router: freeRouter).handle(freePayload)
        #expect(freeRouter.takeRequest(setupCompleted: true)?.route == .focus)
        #expect(!freeNavigator.hasPendingTarget && freeNavigator.receivedCount == 0)

        await scheduler.schedule(FocusPhaseNotice(endingKind: .work, fireDate: future, taskTitle: "Bericht", taskKey: "local:Bericht"))
        let taskPayload = try #require(center.requests[FocusNotificationScheduler.identifier]?.userInfo)
        #expect(taskPayload[NotificationPayload.taskKey] == "local:Bericht")
        let taskNavigator = NotificationNavigator()
        let taskRouter = AppRouter()
        NotificationDelegate(navigator: taskNavigator, router: taskRouter).handle(taskPayload)
        #expect(taskRouter.takeRequest(setupCompleted: true)?.route == .focus)
        #expect(!taskNavigator.hasPendingTarget && taskNavigator.receivedCount == 0)
    }

    @Test func taskPayload_stillGoesToTheNavigator() {
        let navigator = NotificationNavigator()
        let router = AppRouter()
        let delegate = NotificationDelegate(navigator: navigator, router: router)
        delegate.handle(NotificationPayload.userInfo(for: .task(TaskID(source: .local, rawValue: "A"))))
        #expect(navigator.hasPendingTarget)
        #expect(router.takeRequest(setupCompleted: true) == nil)
    }

    @Test func unknownRoute_isIgnored() {
        let navigator = NotificationNavigator()
        let router = AppRouter()
        NotificationDelegate(navigator: navigator, router: router).handle(["route": "settings/everything"])
        #expect(router.takeRequest(setupCompleted: true) == nil)
    }

    // MARK: Bible Study reminder (BS7)

    @Test func skipAction_dropsTheDayWithoutOpeningTheApp() async {
        let router = AppRouter()
        var skipped = 0
        let delegate = NotificationDelegate(navigator: NotificationNavigator(), router: router, skipBibleStudy: { skipped += 1 })
        await delegate.handle(["route": "bible/start"], action: BibleStudyReminders.skipAction)
        #expect(skipped == 1)
        #expect(router.takeRequest(setupCompleted: true) == nil, "\"Heute nicht\" does not open the app")
    }

    @Test func startAction_andTap_openTheStartSheet() async {
        for action in [BibleStudyReminders.startAction, "com.apple.UNNotificationDefaultActionIdentifier"] {
            let router = AppRouter()
            var skipped = 0
            let delegate = NotificationDelegate(navigator: NotificationNavigator(), router: router, skipBibleStudy: { skipped += 1 })
            await delegate.handle(["route": "bible/start"], action: action)
            #expect(router.takeRequest(setupCompleted: true)?.route == .bibleStudyStart)
            #expect(skipped == 0)
        }
    }
}
