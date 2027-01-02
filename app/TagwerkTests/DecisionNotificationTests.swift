import Foundation
import SwiftData
import TagwerkCore
import Testing
import UserNotifications
@testable import Tagwerk

@MainActor
struct DecisionNotificationTests {
    let container: ModelContainer
    let settings: AppSettings
    let center = FakeNotificationCenter()
    let calendar = testCalendar()
    let list = TaskListModel(providers: [])
    let day = PlanDay(year: 2026, month: 11, day: 19)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
    }

    private func scheduler(days: @escaping @MainActor () throws -> [PlanDay]) -> NotificationScheduler {
        NotificationScheduler(center: center, taskList: list, deadlineEvents: { _, _ in [] }, settings: settings,
                              now: testNow, calendar: calendar, decisionReviewDays: days)
    }

    @Test func reviewTriggerTravelsButTimedTaskKeepsItsInstant() throws {
        let task = makeTask("Example", source: .local, due: DueDate(year: 2026, month: 11, day: 19, hour: 14))
        let rules = NotificationRules(leadTimeMinutes: 30, includesDeadlineCalendars: false)
        let plan = notificationPlan(tasks: [task], deadlineEvents: [], decisionReviewDays: [day],
                                    rules: rules, now: testNow(), calendar: calendar)
        let review = try #require(plan.first { $0.target == .decisionReviews })
        let deadline = try #require(plan.first { $0.target == .task(task.id) })
        let trigger = SystemNotificationCenter.trigger(for: review)
        let fixed = SystemNotificationCenter.trigger(for: deadline)
        var newYork = calendar
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        #expect(!trigger.repeats)
        #expect(trigger.dateComponents.timeZone == nil)
        #expect(trigger.dateComponents.calendar == nil)
        #expect(calendar.date(from: trigger.dateComponents) == review.fireDate)
        #expect(newYork.date(from: trigger.dateComponents) == day.date(wallMinutes: 540, calendar: newYork))
        #expect(!fixed.repeats)
        #expect(fixed.dateComponents.timeZone != nil)
        #expect(newYork.date(from: fixed.dateComponents) == deadline.fireDate)
    }

    @Test func onlyExplicitOptInSchedulesAndDisablingResetsIt() async {
        let modules = ModuleController(settings: settings, context: container.mainContext)
        let scheduler = scheduler { [day] in [day, day] }
        let routine = PlannedNotification.routineIdentifierPrefix + "morning"
        center.seed(routine, fireDate: nil)
        modules.setEnabled(true, for: .decisions)
        #expect(!settings.decisionReviewNotifications)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [routine])
        settings.decisionReviewNotifications = true
        await scheduler.reschedule()
        #expect(center.pendingIDs == [routine, "tagwerk.review.2026-11-19"])
        modules.setEnabled(false, for: .decisions)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [routine])
        modules.setEnabled(true, for: .decisions)
        await scheduler.reschedule()
        #expect(center.pendingIDs == [routine])
        #expect(!settings.decisionReviewNotifications)
        #expect(center.authorizationRequests == 0)
    }

    @Test func changesReconcileLockedMetadataWithoutReadingTextOrLeakingIDs() async throws {
        settings.decisionsModuleEnabled = true
        settings.decisionReviewNotifications = true
        let lock = DecisionLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let store = DecisionStore(container: container, lock: lock)
        let scheduler = scheduler { try store.pendingReviews().map(\.day) }
        let draft = DecisionDraft(question: "Private", options: ["Alpha", "Beta"], choice: 1,
                                  assumptions: "Dry", prediction: "Back by noon", reviewDay: day)
        let first = try #require(draft.card(at: testNow()))
        let second = try #require(draft.card(at: testNow()))
        try store.create(first)
        try store.create(second)
        settings.decisionLockEnabled = true
        #expect(throws: DecisionStoreError.unavailable) { try store.cards() }
        await scheduler.reschedule()
        let note = try #require(center.added.first)
        #expect(center.pendingIDs == ["tagwerk.review.2026-11-19"])
        #expect(note.title == "Tagwerk")
        #expect(!note.body.contains(first.question))
        let payload = NotificationPayload.userInfo(for: note.target)
        #expect(payload == ["review": "1"])
        let navigator = NotificationNavigator()
        NotificationDelegate(navigator: navigator, router: AppRouter()).handle(payload)
        #expect(navigator.takeRoute(taskList: list) == .decisionReviews)
        #expect(!navigator.hasPendingTarget)
        settings.decisionLockEnabled = false
        try store.complete(first, with: DecisionReview(completedAt: testNow(), occurred: true, result: "OK", lessons: "Repeat"))
        await scheduler.reschedule()
        #expect(center.pendingIDs.count == 1)
        try store.delete(second)
        await scheduler.reschedule()
        #expect(center.pendingIDs.isEmpty)
        #expect(store.revision == 4)
    }

    @Test func readFailureRetainsSlotsButPermissionLossAndOptOutClearThem() async {
        settings.decisionsModuleEnabled = true
        settings.decisionReviewNotifications = true
        let many = (0...NotificationScheduler.limit).map { day.adding(days: $0, calendar: calendar) }
        let scheduler = scheduler { many }
        await scheduler.reschedule()
        let ids = center.pendingIDs
        #expect(ids.count == NotificationScheduler.limit)
        #expect(scheduler.nextRefill != nil)
        let failed = self.scheduler { throw DecisionStoreError.invalid }
        await failed.reschedule()
        #expect(center.pendingIDs == ids)
        settings.decisionReviewNotifications = false
        await failed.reschedule()
        #expect(center.pendingIDs.isEmpty)
        settings.decisionReviewNotifications = true
        await scheduler.reschedule()
        center.status = .denied
        await scheduler.reschedule()
        #expect(center.pendingIDs.isEmpty)
        #expect(center.authorizationRequests == 0)
    }
}
