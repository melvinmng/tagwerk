import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// What the app environment brings in line after a restore replaced routine, focus and reminder data behind the stores.
@MainActor
struct ReloadAfterRestoreTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "reload-restore-\(UUID().uuidString)")
    // A pinned clock at noon, so "today" and the reminder times below do not depend on the real time.
    let now = Calendar.tagwerk.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!

    private func makeEnvironment(center: FakeNotificationCenter = FakeNotificationCenter(), sleepDefaults: UserDefaults? = nil)
        throws -> (AppEnvironment, ModelContext) {
        let container = try ModelContainerFactory.make(inMemory: true)
        let environment = try AppEnvironment(modelContainer: container, sleepDefaults: sleepDefaults,
                                             notificationCenter: center, health: FakeHealthStore(),
                                             snapshotWriter: WidgetSnapshotWriter(directory: directory, reload: {}),
                                             routineClock: { [now] in now })
        return (environment, container.mainContext)
    }

    @Test func launchMigratesBeforeTheSleepViewOpensAndReloadKeepsTheRunningTimer() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let start = Date(timeIntervalSinceReferenceDate: 100)
        let old = Night(start: start, end: start.addingTimeInterval(60), snores: 4)
        defaults.set(try JSONEncoder().encode([old]), forKey: "wake.nights")
        defaults.set(old.end, forKey: "wake.sleepStart")
        let (environment, context) = try makeEnvironment(sleepDefaults: defaults)
        #expect(defaults.object(forKey: "wake.nights") == nil)
        #expect(environment.sleepSession.nights == [old])
        #expect(environment.modules.hasData(for: .alarm))
        let replacement = Night(start: old.start, end: old.end, snores: nil)
        try SleepNightBackup.replace([SleepNightBackup(SleepNightRecord(replacement))], in: context)
        try context.save()
        await environment.reloadAfterRestore()
        #expect(environment.sleepSession.nights == [replacement])
        #expect(environment.sleepSession.start == old.end)
        #expect(!environment.sleepSession.recording && !environment.sleepSession.sound)
    }

    @Test func reloadAfterRestore_showsRestoredFocusMarksInThePlan() async throws {
        let (environment, context) = try makeEnvironment()
        // The routines follow the app clock (`UITestMode.now()`), not the pinned one of the notification routines.
        let today = environment.routines.today
        #expect(environment.planning.focusTaskIDs.isEmpty)
        // The restore writes the records straight into the context, behind the stores. A GitHub task keeps its mark here: that
        // source never answered in this test, so the focus update cannot tell the task has left the list.
        context.insert(FocusMarkRecord(taskKey: "github:owner/repo#1", title: "Zurückgeholt", day: today, order: 0, createdAt: now))
        try context.save()

        await environment.reloadAfterRestore()

        #expect(environment.planning.focusTaskIDs == [TaskID(key: "github:owner/repo#1")!])
    }

    @Test func restoreReloadsExperimentsAndClearsDeletedPlans() async throws {
        let (environment, context) = try makeEnvironment()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = environment.planning.experiments
        #expect(store.experiments.isEmpty)
        let ids = try ExperimentSamples.insert(in: context.container)
        await environment.reloadAfterRestore()
        #expect(store.experiment(ids.full)?.details.conclusion == .tryA)
        #expect(store.experiment(ids.sparse)?.days.count == 4)
        try ExperimentBackup.replace([], in: context)
        try context.save()
        await environment.reloadAfterRestore()
        #expect(store.experiments.isEmpty && !store.loadFailed)
    }

    @Test func restore_reloadsReadingPlans() async throws {
        let (environment, context) = try makeEnvironment()
        #expect(environment.notes.activeReadingPlan == nil)
        // The restore inserts the plan of the file straight into the context, behind the store.
        let plan = BibleReadingPlanRecord(book: "45", unit: .chapters, amount: 1, startDayKey: "2026-11-20", createdAt: now)
        plan.apply(BibleReadingPlan(
            book: 45, sections: BibleReadingPlanBuilder.sections(book: 45, from: BibleReference(chapter: 1, verse: 1), toChapter: 16,
                                                                 unit: .chapters, amount: 1),
            anchorDay: PlanDay(year: 2026, month: 11, day: 20)))
        context.insert(plan)
        try context.save()

        await environment.reloadAfterRestore()

        #expect(environment.notes.activeReadingPlan?.id == plan.id)
    }

    @Test func restore_reloadsFriends() async throws {
        let (environment, context) = try makeEnvironment()
        let revision = environment.friendsStore.revision
        #expect(environment.friendsStore.friends().isEmpty)
        // The restore inserts the friends of the file straight into the context, behind the store.
        let friend = FriendRecord(givenName: "Jonas", familyName: "Weber", circle: .close, createdAt: now)
        context.insert(friend)
        context.insert(FriendContactRecord(friendID: friend.id, dayKey: "2026-11-10", kind: .met, note: "", source: .manual, eventKey: nil,
                                           createdAt: now))
        try context.save()

        await environment.reloadAfterRestore()

        #expect(environment.friendsStore.revision > revision)
        #expect(environment.friendsStore.friends().map(\.id) == [friend.id])
        #expect(environment.friendsStore.contacts(of: friend.id).count == 1)
    }

    @Test func restore_reloadsWaitingMarks() async throws {
        let (environment, context) = try makeEnvironment()
        let revision = environment.waitingStore.revision
        #expect(environment.waitingStore.marks().isEmpty && environment.taskList.waitingMarks.isEmpty)
        // The restore inserts the marks of the file straight into the context, behind the store. The task is listed, so the task
        // list shows the mark of the restored file.
        let task = LocalTask(title: "Angebot prüfen", createdAt: now)
        context.insert(task)
        let mark = WaitingMark(taskKey: TaskID(source: .local, rawValue: task.id.uuidString).key, createdAt: now)
        mark.personName = "Anna Weber"
        mark.followUp = PlanDay(year: 2026, month: 12, day: 30)
        context.insert(mark)
        try context.save()

        await environment.reloadAfterRestore()

        #expect(environment.waitingStore.revision > revision)
        #expect(environment.waitingStore.marks().map(\.personName) == ["Anna Weber"])
        #expect(environment.taskList.waitingMarks[mark.taskKey]?.personName == "Anna Weber")
    }

    @Test func restore_reloadsFinance() async throws {
        let (environment, context) = try makeEnvironment()
        let revision = environment.financeStore.revision
        #expect(environment.financeStore.accounts().isEmpty)
        // The restore inserts the finance records of the file straight into the context, behind the store.
        let account = FinanceAccountRecord(name: "Girokonto", kind: .checking, createdAt: now)
        context.insert(account)
        context.insert(FinanceBalanceRecord(accountID: account.id, dayKey: "2026-11-19", amountCents: 123_456, createdAt: now))
        try context.save()

        await environment.reloadAfterRestore()

        #expect(environment.financeStore.revision > revision)
        #expect(environment.financeStore.accounts().map(\.id) == [account.id])
        #expect(environment.financeStore.latestBalance(of: account.id)?.amountCents == 123_456)
    }

    @Test func reloadAfterRestore_tellsRoutineAndReminderObserversToReadAgain() async throws {
        let (environment, _) = try makeEnvironment()
        let routineRevision = environment.routineStore.revision
        let overrideRevision = environment.reminderOverrides.revision

        await environment.reloadAfterRestore()

        #expect(environment.routineStore.revision > routineRevision)
        #expect(environment.reminderOverrides.revision > overrideRevision)
    }

    @Test func reloadAfterRestore_plansTheRoutineNotificationsOfTheRestoredSettings() async throws {
        let center = FakeNotificationCenter()
        let (environment, _) = try makeEnvironment(center: center)
        let calendar = environment.planning.calendar
        let tomorrow = PlanDay(date: now, calendar: calendar).adding(days: 1, calendar: calendar)
        // The restored settings switch a reminder on; nothing planned it yet.
        environment.settings.bibleStudyReminderEnabled = true
        environment.settings.bibleStudyReminderTimes = [BibleStudyReminderTime(minutes: 23 * 60 + 59, weekdays: Set(1...7))]
        #expect(!center.pendingIDs.contains(BibleStudyReminders.identifier(day: tomorrow)))

        await environment.reloadAfterRestore()

        #expect(center.pendingIDs.contains(BibleStudyReminders.identifier(day: tomorrow)))
    }
}
