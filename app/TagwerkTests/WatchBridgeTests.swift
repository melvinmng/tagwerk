import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
private final class FakeWatchSession: WatchSessioning {
    var isSupported = true
    var canSendContext = true
    var onAction: (@MainActor (Data) async -> WatchReply)?
    var onReady: (@MainActor () -> Void)?
    private(set) var activations = 0
    private(set) var contexts: [Data] = []

    func activate() { activations += 1 }

    func sendContext(_ snapshot: Data) throws { contexts.append(snapshot) }
}

@MainActor
private final class CountingExecutor: WatchActionPerforming {
    private(set) var performed: [UUID] = []
    var result = WatchActionResult.done
    /// Time the action takes, so concurrent repeats overlap it.
    var delay = Duration.zero

    func perform(_ action: WatchAction) async -> WatchActionResult {
        try? await Task.sleep(for: delay)
        performed.append(action.id)
        return result
    }
}

@MainActor
struct WatchBridgeTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "watch-bridge-\(UUID().uuidString)")

    private func snapshot(applied: [UUID] = []) -> WatchSnapshot {
        let calendar = Calendar.tagwerk(locale: .current)
        return WatchSnapshot(createdAt: .now, day: PlanDay(date: .now, calendar: calendar), entries: [], tasks: [], habits: [],
                             habitCounter: nil, water: nil, appliedActionIDs: applied)
    }

    private func makeBridge(session: FakeWatchSession, executor: any WatchActionPerforming) -> WatchBridge {
        WatchBridge(session: session, executor: executor, snapshotProvider: { [self] applied in snapshot(applied: applied) },
                    directory: directory, debounce: .milliseconds(30))
    }

    private func data(_ kind: WatchAction.Kind, id: UUID = UUID()) throws -> (UUID, Data) {
        let action = WatchAction(id: id, createdAt: .now, kind: kind)
        return (action.id, try action.encoded())
    }

    /// Waits until `condition` holds (the debounce runs in the background).
    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
    }

    // MARK: Real models

    private func makeEnvironment(health: FakeHealthStore = FakeHealthStore()) throws -> (AppEnvironment, IntentServices) {
        let container = try ModelContainerFactory.make(inMemory: true)
        let environment = try AppEnvironment(modelContainer: container, notificationCenter: FakeNotificationCenter(),
                                             health: health, focusNotificationCenter: FakeFocusNotificationCenter())
        environment.settings.setupCompleted = true
        return (environment, IntentServices(environment: environment))
    }

    private func today(_ environment: AppEnvironment) -> DueDate {
        DueDate(date: .now, includeTime: false, calendar: environment.planning.calendar)
    }

    // MARK: Tests

    @Test func duplicateActionID_isAppliedOnce() async throws {
        let executor = CountingExecutor()
        executor.delay = .milliseconds(40)
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let (id, payload) = try data(.completeTask(key: "local:x", version: "1"))
        // Three deliveries of the same action, two of them while the first is still running.
        async let first = bridge.handle(payload)
        async let second = bridge.handle(payload)
        async let third = bridge.handle(payload)
        _ = await (first, second, third)
        _ = await bridge.handle(payload)
        #expect(executor.performed == [id])
    }

    @Test func actionsAreAppliedInArrivalOrder() async throws {
        let executor = CountingExecutor()
        executor.delay = .milliseconds(10)
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let ids = try (0..<4).map { index -> (UUID, Data) in try data(.completeTask(key: "local:\(index)", version: "1")) }
        // Tasks created in a row on the main actor start in that order.
        let replies = ids.map { entry in Task { @MainActor in await bridge.handle(entry.1) } }
        for reply in replies { _ = await reply.value }
        #expect(executor.performed == ids.map(\.0))
    }

    @Test func laterResult_isNotRemembered_andRetried() async throws {
        let executor = CountingExecutor()
        executor.result = .later
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let (id, payload) = try data(.completeTask(key: "local:x", version: "1"))
        #expect(await bridge.handle(payload) == .later)
        executor.result = .done
        #expect(await bridge.handle(payload) == .done)
        #expect(executor.performed == [id, id])
    }

    @Test func appliedIDs_surviveARestart() async throws {
        let executor = CountingExecutor()
        let first = makeBridge(session: FakeWatchSession(), executor: executor)
        let (_, payload) = try data(.completeTask(key: "local:x", version: "1"))
        _ = await first.handle(payload)
        let second = makeBridge(session: FakeWatchSession(), executor: executor)
        _ = await second.handle(payload)
        #expect(executor.performed.count == 1)
    }

    @Test func undoThatOvertakesItsAction_skipsTheAction() async throws {
        let executor = CountingExecutor()
        let session = FakeWatchSession()
        let bridge = makeBridge(session: session, executor: executor)
        let (originalID, original) = try data(.logWater(milliliters: 250, entryID: UUID()))
        let (undoID, undo) = try data(.undo(of: originalID))
        _ = await bridge.handle(undo)
        #expect(session.contexts.last.flatMap(WatchSnapshot.decode)?.appliedActionIDs == [undoID])
        _ = await bridge.handle(original)
        #expect(session.contexts.last.flatMap(WatchSnapshot.decode)?.appliedActionIDs == [undoID, originalID])
        #expect(executor.performed.isEmpty)
    }

    /// Generous on purpose: the in-memory load finishes at once, but a loaded CI host can delay the main actor
    /// for longer than a short window, which turned the result into `.later`. No test here relies on the expiry.
    private static let loadTimeout: Duration = .seconds(30)

    @Test func completeMissingTask_isIgnoredAndSnapshotIsResent() async throws {
        let (environment, services) = try makeEnvironment()
        let session = FakeWatchSession()
        let executor = WatchActionExecutor(environment: environment, services: services, loadTimeout: Self.loadTimeout)
        let bridge = makeBridge(session: session, executor: executor)
        // The task was completed or deleted on the phone; the watch still shows it.
        let created = try #require(await environment.taskList.create(TaskDraft(title: "Done on the phone", due: today(environment)), in: .local))
        let completed = try #require(await environment.taskList.complete(created.id))
        #expect(completed.id == created.id && completed.isCompleted)
        let phoneOffer = environment.taskList.undoToken
        let (id, payload) = try data(.completeTask(key: created.id.key, version: created.version))
        #expect(await bridge.handle(payload) == .done)
        // The notice may have timed out during the background reload. The watch must not create another one.
        #expect(environment.taskList.undoToken == phoneOffer)
        await wait { !session.contexts.isEmpty }
        let sent = try #require(session.contexts.last.flatMap(WatchSnapshot.decode))
        #expect(sent.appliedActionIDs == [id])
        #expect(await bridge.handle(try data(.undo(of: id)).1) == .done)
        #expect(!environment.taskList.items.contains { $0.id == created.id })
        // A malformed key is ignored as well.
        let (_, junk) = try data(.completeTask(key: "no-source", version: "1"))
        #expect(await bridge.handle(junk) == .done)
    }

    @Test func completeTask_completesOnce_andUndoReopensIt() async throws {
        let (environment, services) = try makeEnvironment()
        let executor = WatchActionExecutor(environment: environment, services: services, loadTimeout: Self.loadTimeout)
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let created = try #require(await environment.taskList.create(TaskDraft(title: "Write report", due: today(environment)), in: .local))
        let (actionID, payload) = try data(.completeTask(key: created.id.key, version: created.version))
        #expect(await bridge.handle(payload) == .done)
        #expect(!environment.taskList.items.contains { $0.id == created.id })
        #expect(await bridge.handle(payload) == .done)  // a repeat does nothing
        let (_, undo) = try data(.undo(of: actionID))
        #expect(await bridge.handle(undo) == .done)
        let reopened = try #require(environment.taskList.items.first { $0.id == created.id })
        #expect(!reopened.isCompleted)
    }

    @Test func undoAfterPhoneNoticeExpiresDuringTheWriteStillReopensTheTask() async throws {
        let (environment, services) = try makeEnvironment()
        let executor = WatchActionExecutor(environment: environment, services: services, loadTimeout: Self.loadTimeout)
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let tasks = environment.taskList
        let created = try #require(await tasks.create(TaskDraft(title: "Send report", due: today(environment)), in: .local))
        // Replace the phone notice before complete() returns, independent of host load or a real timer.
        let previous = tasks.onCompletionChanged
        let undo = environment.undo
        tasks.onCompletionChanged = { id, completed in
            if completed { undo.show(.init(title: "Another action", action: {})) }
            await previous?(id, completed)
        }
        let (actionID, payload) = try data(.completeTask(key: created.id.key, version: created.version))
        #expect(await bridge.handle(payload) == .done)
        #expect(!tasks.items.contains { $0.id == created.id })
        #expect(tasks.lastCompleted == nil)
        #expect(await bridge.handle(try data(.undo(of: actionID)).1) == .done)
        #expect(tasks.items.contains { $0.id == created.id && !$0.isCompleted })
    }

    @Test func undoAfterApply_reopensTask_evenWhenAnotherTaskWasCompletedLast() async throws {
        let (environment, services) = try makeEnvironment()
        let executor = WatchActionExecutor(environment: environment, services: services, loadTimeout: Self.loadTimeout)
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let first = try #require(await environment.taskList.create(TaskDraft(title: "First", due: today(environment)), in: .local))
        let second = try #require(await environment.taskList.create(TaskDraft(title: "Second", due: today(environment)), in: .local))
        let (firstAction, firstPayload) = try data(.completeTask(key: first.id.key, version: first.version))
        let (_, secondPayload) = try data(.completeTask(key: second.id.key, version: second.version))
        _ = await bridge.handle(firstPayload)
        _ = await bridge.handle(secondPayload)
        let (_, undo) = try data(.undo(of: firstAction))
        _ = await bridge.handle(undo)
        #expect(environment.taskList.items.contains { $0.id == first.id && !$0.isCompleted })
        #expect(!environment.taskList.items.contains { $0.id == second.id })
    }

    @Test func logWater_receivedAfterMidnight_keepsHistoryAndHealthTimeAndUndoesByID() async throws {
        let health = FakeHealthStore()
        let (environment, services) = try makeEnvironment(health: health)
        let executor = WatchActionExecutor(environment: environment, services: services)
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let calendar = environment.capture.calendar
        let today = PlanDay(date: .now, calendar: calendar)
        let yesterday = today.adding(days: -1, calendar: calendar)
        let captured = today.startDate(in: calendar).addingTimeInterval(-1)
        let entryID = UUID(), keptID = UUID()
        let delayed = WatchAction(createdAt: captured, kind: .logWater(milliliters: 250, entryID: entryID))
        _ = await bridge.handle(try data(.logWater(milliliters: 250, entryID: keptID)).1)
        let payload = try delayed.encoded()
        #expect(await bridge.handle(payload) == .done)

        let drinks = environment.intake.drinks(on: yesterday, calendar: calendar)
        #expect(drinks.map(\.id) == [entryID])
        #expect(drinks.first?.date == captured)
        #expect(environment.capture.todayIntake.waterMilliliters == 250)
        #expect(health.drinks.first { $0.id == entryID }?.date == captured)

        _ = await bridge.handle(try data(.undo(of: delayed.id)).1)
        #expect(environment.intake.drinks(on: yesterday, calendar: calendar).isEmpty)
        #expect(environment.intake.drinks(on: today, calendar: calendar).map(\.id) == [keptID])
        #expect(health.deleted == [entryID])
    }

    @Test func logWater_undo_deletesThatEntry() async throws {
        let (environment, services) = try makeEnvironment()
        let executor = WatchActionExecutor(environment: environment, services: services)
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let calendar = environment.capture.calendar
        let day = PlanDay(date: .now, calendar: calendar)
        let keptEntry = UUID(), watchEntry = UUID()
        _ = await bridge.handle(try data(.logWater(milliliters: 330, entryID: keptEntry)).1)
        let (actionID, payload) = try data(.logWater(milliliters: 250, entryID: watchEntry))
        _ = await bridge.handle(payload)
        #expect(environment.intake.drinks(on: day, calendar: calendar).map(\.id).contains(watchEntry))
        #expect(environment.capture.undo == nil)
        _ = await bridge.handle(try data(.undo(of: actionID)).1)
        let remaining = environment.intake.drinks(on: day, calendar: calendar)
        #expect(remaining.map(\.id) == [keptEntry])
        #expect(environment.capture.undo == nil)  // no "Eintrag gelöscht" bar on the phone
    }

    @Test func checkHabit_checksAndUnchecks_andUndo() async throws {
        let (environment, services) = try makeEnvironment()
        let executor = WatchActionExecutor(environment: environment, services: services)
        let bridge = makeBridge(session: FakeWatchSession(), executor: executor)
        let habit = Habit(name: "Lesen", symbol: "book", order: 0, start: environment.habits.today)
        environment.habits.save(habit)
        func isChecked() -> Bool {
            environment.habits.refreshLocal(notify: false)
            return environment.habits.facts.manualChecks[habit.id]?.contains(environment.habits.today) == true
        }
        let (checkAction, check) = try data(.checkHabit(id: habit.id, on: true))
        _ = await bridge.handle(check)
        #expect(isChecked())
        _ = await bridge.handle(try data(.undo(of: checkAction)).1)
        #expect(!isChecked())
        _ = await bridge.handle(try data(.checkHabit(id: habit.id, on: true)).1)
        _ = await bridge.handle(try data(.checkHabit(id: habit.id, on: false)).1)
        #expect(!isChecked())
        // A habit that is gone is ignored.
        #expect(await bridge.handle(try data(.checkHabit(id: UUID(), on: true)).1) == .done)
    }

    @Test func backgroundActions_refreshCachedPlanBeforeReply() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (environment, services) = try makeEnvironment()
        let habit = Habit(name: "Read", symbol: "book", order: 0, start: environment.habits.today)
        environment.habits.save(habit)
        var plan = snapshot()
        plan.tasks = [WatchTask(key: "local:x", title: "Report", due: nil, hasTime: false,
                                isDeadline: false, source: .local, version: "1")]
        plan.entries = [SnapshotEntry(id: "event", title: "Meeting", start: plan.createdAt,
                                      end: plan.createdAt.addingTimeInterval(600), kind: .event, colorHex: nil, isAllDay: false)]
        let cached = plan
        let first = WatchBridge(session: FakeWatchSession(), executor: CountingExecutor(),
                                snapshotProvider: { _ in cached }, directory: directory)
        first.sendSnapshot(force: true)
        let saved = try #require(WatchSnapshot.load(from: directory))

        // A new bridge has only the persisted plan. No task source has loaded yet.
        let session = FakeWatchSession()
        let executor = WatchActionExecutor(environment: environment, services: services)
        let bridge = WatchBridge(session: session, executor: executor, snapshotProvider: { [directory] applied in
            WatchSnapshotBuilder.make(environment: environment, appliedActionIDs: applied, directory: directory)
        }, directory: directory, debounce: .seconds(60))
        #expect(!environment.taskList.allSourcesSettled)
        let (waterID, water) = try data(.logWater(milliliters: 250, entryID: UUID()))
        #expect(await bridge.handle(water) == .done)
        let progress = try #require(session.contexts.last.flatMap(WatchSnapshot.decode))
        #expect(progress.water?.milliliters == 250)
        #expect(progress.appliedActionIDs == [waterID])
        let (checkID, check) = try data(.checkHabit(id: habit.id, on: true))
        #expect(await bridge.handle(check) == .done)
        let sent = try #require(session.contexts.last.flatMap(WatchSnapshot.decode))
        #expect(sent.tasks == saved.tasks && sent.entries == saved.entries)
        #expect(sent.habits.contains { $0.id == habit.id && $0.done })
        #expect(sent.habitCounter == environment.habits.todayCounter)
        #expect(sent.habitCounter?.done == 1)
        #expect(sent.water == progress.water)
        #expect(sent.appliedActionIDs == [waterID, checkID])
        #expect(WatchSnapshot.load(from: directory) == sent)
        #expect(await bridge.handle(check) == .done)
        #expect(session.contexts.count == 3)
    }

    @Test func backgroundSnapshot_requiresSetupAndTodaysCache() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let (environment, _) = try makeEnvironment()
        let cached = snapshot()
        func make(at now: Date) -> WatchSnapshot? {
            WatchSnapshotBuilder.make(environment: environment, appliedActionIDs: [], directory: directory, now: now)
        }
        #expect(make(at: cached.createdAt) == nil)
        try cached.write(to: directory)
        let tomorrow = cached.day.adding(days: 1, calendar: environment.planning.calendar)
        #expect(make(at: tomorrow.startDate(in: environment.planning.calendar)) == nil)
        environment.settings.setupCompleted = false
        #expect(make(at: cached.createdAt) == nil)
    }

    @Test func snapshot_isSentAfterChanges_debounced() async throws {
        let session = FakeWatchSession()
        let bridge = makeBridge(session: session, executor: CountingExecutor())
        for _ in 0..<5 { bridge.snapshotInputsChanged() }
        await wait { !session.contexts.isEmpty }
        try await Task.sleep(for: .milliseconds(150))
        #expect(session.contexts.count == 1)
        // The same content is not sent again; a forced send (the watch just became ready) is.
        bridge.snapshotInputsChanged()
        try await Task.sleep(for: .milliseconds(150))
        #expect(session.contexts.count == 1)
        bridge.sendSnapshot(force: true)
        #expect(session.contexts.count == 2)
    }

    @Test func snapshot_waitsForAPairedWatchWithTheApp() async throws {
        let session = FakeWatchSession()
        session.canSendContext = false
        let bridge = makeBridge(session: session, executor: CountingExecutor())
        bridge.sendSnapshot(force: true)
        #expect(session.contexts.isEmpty)
    }

    @Test func unsupportedSession_doesNothing() async throws {
        let session = FakeWatchSession()
        session.isSupported = false
        let bridge = makeBridge(session: session, executor: CountingExecutor())
        bridge.start()
        bridge.snapshotInputsChanged()
        bridge.sendSnapshot(force: true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(session.activations == 0)
        #expect(session.contexts.isEmpty)
        #expect(session.onAction == nil)
    }

    @Test func start_activatesTheSession_andSendsWhenReady() async throws {
        let session = FakeWatchSession()
        let bridge = makeBridge(session: session, executor: CountingExecutor())
        bridge.start()
        #expect(session.activations == 1)
        session.onReady?()
        #expect(session.contexts.count == 1)
    }

    // MARK: Waiting marks

    private func dueDay(_ environment: AppEnvironment, offset: Int) -> DueDate {
        let calendar = environment.planning.calendar
        let day = PlanDay(date: .now, calendar: calendar).adding(days: offset, calendar: calendar)
        return DueDate(year: day.year, month: day.month, day: day.day)
    }

    /// The tasks of the snapshot the builder makes from the real models, with the marks wired to the list.
    private func snapshotTitles(_ environment: AppEnvironment) async throws -> [String] {
        await environment.taskList.reload()
        let snapshot = WatchSnapshotBuilder.build(environment: environment, appliedActionIDs: [])
        return snapshot.tasks.map(\.title)
    }

    @Test func snapshot_neverContainsADormantTask() async throws {
        let (environment, _) = try makeEnvironment()
        let calendar = environment.planning.calendar
        let today = PlanDay(date: .now, calendar: calendar)
        let none = try #require(await environment.taskList.create(TaskDraft(title: "Ruhend ohne Frist"), in: .local))
        let tomorrow = try #require(await environment.taskList.create(TaskDraft(title: "Ruhend bis morgen", due: dueDay(environment, offset: 1)), in: .local))
        let open = try #require(await environment.taskList.create(TaskDraft(title: "Fällig heute", due: dueDay(environment, offset: 0)), in: .local))
        let followUp = today.adding(days: 3, calendar: calendar)
        environment.waitingStore.set(WaitingDraft(personName: "Anna Weber", note: "Geheime Notiz", followUp: followUp), for: none)
        environment.waitingStore.set(WaitingDraft(personName: "Hr. Brandt", followUp: followUp), for: tomorrow)
        #expect(try await snapshotTitles(environment) == [open.title])
    }

    @Test func snapshot_keepsWaitingTaskDueToday() async throws {
        let (environment, _) = try makeEnvironment()
        let calendar = environment.planning.calendar
        let today = PlanDay(date: .now, calendar: calendar)
        let due = try #require(await environment.taskList.create(TaskDraft(title: "Vertrag zurückschicken", due: dueDay(environment, offset: 0)), in: .local))
        // Waiting, but due today: the task comes back with its own day, so the watch keeps it.
        environment.waitingStore.set(WaitingDraft(personName: "Kanzlei Brandt", followUp: today.adding(days: 2, calendar: calendar)), for: due)
        #expect(try await snapshotTitles(environment) == [due.title])
    }
}
