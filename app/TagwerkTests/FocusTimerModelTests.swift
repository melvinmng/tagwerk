import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FocusTimerModelTests {
    let container: ModelContainer
    let store: FocusStore
    let clock = FocusTestClock()
    let activity = FakeFocusActivity()
    let notifications = FakeFocusNotifications()
    var timerSettings = FocusTimerSettings()

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = FocusStore(context: container.mainContext)
    }

    private func makeModel(settings: FocusTimerSettings = FocusTimerSettings(), store: FocusStore? = nil,
                           activity: FocusActivityControlling? = nil, asksDuration: Bool = true) -> FocusTimerModel {
        FocusTimerModel(store: store ?? self.store, settings: { settings }, activity: activity ?? self.activity,
                        notifications: notifications, now: { [clock] in clock.now }, wakesAtPhaseEnd: false,
                        asksDurationAtStart: { asksDuration })
    }

    private func block(from start: Date, minutes: Int) -> CalendarEvent {
        CalendarEvent(id: "b1", externalID: nil, calendarID: "plan", title: "Block", start: start,
                      end: start.addingTimeInterval(TimeInterval(minutes * 60)), isAllDay: false, url: nil, isBusy: true, version: "1")
    }

    @Test func startFromBlock_usesTheRemainingBlockLength() async {
        let single = FocusTimerSettings(isPomodoro: false)
        let model = makeModel(settings: single)
        // The block runs 10:00 to 11:00, it is 10:20 now: 40 minutes are left.
        clock.advance(minutes: 20)
        await model.start(task: makeTask("Aufgabe", source: .local), block: block(from: testNow(), minutes: 60))
        #expect(model.session?.state.settings.workMinutes == 40)
        #expect(model.session?.blockEventID == "b1")
        #expect(model.isPresented)
        await model.stop()
        // Almost over: at least five minutes.
        clock.advance(minutes: 38)
        await model.start(task: nil, block: block(from: testNow(), minutes: 60))
        #expect(model.session?.state.settings.workMinutes == 5)
    }

    @Test func requestStart_showsTheSheet() async {
        let model = makeModel()
        let task = makeTask("Aufgabe", source: .local)
        await model.requestStart(task: task, block: nil)
        #expect(model.pendingStart?.task == task)
        #expect(model.session == nil && !model.isPresented)
        #expect(activity.started.isEmpty)
    }

    @Test func requestStart_switchOff_startsAtOnce() async {
        let model = makeModel(asksDuration: false)
        await model.requestStart(task: makeTask("Aufgabe", source: .local), block: nil)
        #expect(model.pendingStart == nil)
        #expect(model.session != nil && model.isPresented)
        #expect(model.session?.state.settings.workMinutes == 25)
    }

    @Test func requestStart_whileRunning_opensTheSession() async {
        let model = makeModel()
        await model.start(task: nil, block: nil)
        model.isPresented = false
        await model.requestStart(task: makeTask("Andere", source: .local), block: nil)
        #expect(model.pendingStart == nil)
        #expect(model.isPresented)
        #expect(activity.started.count == 1)
    }

    @Test func start_withMinutes_storesTheSessionSettings() async {
        let model = makeModel()
        model.pendingStart = FocusTimerModel.StartRequest(task: nil, block: nil)
        await model.start(task: nil, block: nil, choice: .minutes(45))
        #expect(model.pendingStart == nil)
        #expect(model.session?.state.settings.workMinutes == 45 && model.session?.state.settings.isPomodoro == false)
        // The stored session carries the settings it started with, not the current ones.
        #expect(store.runningSession()?.state.settings.workMinutes == 45)
        #expect(notifications.pending?.fireDate == testNow().addingTimeInterval(45 * 60))
    }

    @Test(arguments: [(22, 5), (60, 40), (170, 120)])
    func start_untilBlockEnd_matchesThePreview(blockLength: Int, expectedMinutes: Int) async {
        let base = FocusTimerSettings()
        let model = makeModel(settings: base)
        clock.advance(minutes: 20)
        let block = block(from: testNow(), minutes: blockLength)
        let preview = FocusStartSheet.BlockDurationPreview(block: block, now: clock.now, base: base)
        await model.start(task: nil, block: block, choice: .untilBlockEnd)
        #expect(model.session?.state.settings.workMinutes == expectedMinutes)
        #expect(model.session?.state.settings.workMinutes == preview.timerMinutes)
        #expect(model.session?.state.settings.isPomodoro == false)
    }

    @Test func setRunning_neverShowsTheSheet() async {
        let model = makeModel()
        #expect(await model.setRunning(true))
        #expect(model.pendingStart == nil)
        #expect(model.session != nil && !model.isPresented)
    }

    @Test func start_schedulesOneNotificationAndStartsTheActivity() async {
        let model = makeModel()
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        #expect(activity.started.count == 1)
        #expect(activity.latest?.kind == .work)
        #expect(notifications.pending?.fireDate == testNow().addingTimeInterval(25 * 60))
        #expect(notifications.pending?.endingKind == .work)
        #expect(notifications.pending?.taskKey == "local:Aufgabe")
    }

    @Test func accessoryActions_pauseResumeAndReachCompletion() async throws {
        let model = makeModel()
        await model.start(task: makeTask("Bericht", source: .local), block: nil, choice: .minutes(25))
        model.isPresented = false

        @MainActor func accessory() throws -> FocusTimerPresentation {
            let session = try #require(model.session)
            let snapshot = try #require(model.snapshot(at: clock.now))
            return FocusTimerPresentation(title: session.title, snapshot: snapshot)
        }

        clock.advance(minutes: 6 + 18.0 / 60)
        let running = try accessory()
        #expect(running.title == "Bericht")
        #expect(running.accessibilityValue == "Fokus, noch 18 Minuten und 42 Sekunden")
        let pause = try #require(running.barAction)
        #expect(pause.title == "Pausieren")
        await pause.perform(on: model)

        clock.advance(minutes: 30)
        let paused = try accessory()
        #expect(paused.accessibilityValue == "Fokus, Pausiert, noch 18 Minuten und 42 Sekunden")
        let resume = try #require(paused.barAction)
        #expect(resume.title == "Fortsetzen")
        await resume.perform(on: model)
        let resumed = try accessory()
        #expect(resumed.accessibilityValue == running.accessibilityValue)
        #expect(resumed.barAction == .pause)

        clock.advance(minutes: 19)
        let finished = try accessory()
        #expect(finished.accessibilityValue == "Geschafft")
        #expect(finished.barAction == nil)
        #expect(finished.barHint == "Öffnet die Abschlussauswahl")
        #expect(!model.isPresented)
        FocusAccessoryBar.openTimer(model)
        #expect(model.isPresented)
        #expect(model.snapshot(at: clock.now)?.phase == .finished)
        #expect(model.session?.taskKey == "local:Bericht")
    }

    @Test func pause_removesThePendingNotification() async {
        let model = makeModel()
        await model.start(task: nil, block: nil)
        clock.advance(minutes: 10)
        await model.pause()
        #expect(notifications.pending == nil)
        #expect(activity.latest?.pausedRemaining == 15 * 60)
        #expect(activity.latest?.phaseEnd == nil)
        clock.advance(minutes: 30)
        await model.resume()
        // The clock stopped for the thirty minutes of the pause.
        #expect(notifications.pending?.fireDate == clock.now.addingTimeInterval(15 * 60))
        #expect(model.snapshot(at: clock.now)?.focusedSeconds == 10 * 60)
    }

    @Test func skipBreak_startsTheNextRound() async {
        let model = makeModel()
        await model.start(task: nil, block: nil)
        clock.advance(minutes: 26)
        #expect(model.snapshot(at: clock.now)?.phase == .shortBreak(round: 1))
        await model.skipBreak()
        #expect(model.snapshot(at: clock.now)?.phase == .work(round: 2))
        #expect(activity.latest?.kind == .work && activity.latest?.round == 2)
        #expect(notifications.pending?.fireDate == clock.now.addingTimeInterval(25 * 60))
    }

    @Test func finishComplete_completesTheTaskOnce() async {
        let model = makeModel(settings: FocusTimerSettings(isPomodoro: false))
        var completed: [String] = []
        var sessionWasSaved = false
        model.completeTask = { [store] key in
            completed.append(key)
            // The session is already ended and saved, so the effort of the completion sees its focus time.
            sessionWasSaved = store.runningSession() == nil && store.sessions(for: key, since: nil).first?.focusedSeconds == 25 * 60
        }
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        clock.advance(minutes: 25)
        await model.finish(.complete)
        #expect(completed == ["local:Aufgabe"])
        #expect(sessionWasSaved)
        #expect(model.session == nil)
        #expect(model.lastPiece == .completed(.three))
        #expect(activity.endCount == 1)
        #expect(notifications.pending == nil)
        // A second tap changes nothing.
        await model.finish(.complete)
        #expect(completed.count == 1)
    }

    @Test func finishPostpone_assignsTomorrow() async {
        let model = makeModel(settings: FocusTimerSettings(isPomodoro: false))
        var postponed: [String] = []
        model.postponeTask = { postponed.append($0) }
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        clock.advance(minutes: 25)
        await model.finish(.postpone)
        #expect(postponed == ["local:Aufgabe"])
        #expect(model.session == nil)
        #expect(store.finishedSessions().first?.outcome == .completed)
    }

    @Test func finishKeepGoing_afterTheEnd_startsAFollowUpSession() async {
        let model = makeModel(settings: FocusTimerSettings(isPomodoro: false))
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        let first = model.session?.id
        clock.advance(minutes: 26)
        await model.finish(.keepGoing)
        #expect(model.session != nil && model.session?.id != first)
        #expect(model.session?.taskKey == "local:Aufgabe")
        #expect(store.finishedSessions().count == 1)
        #expect(store.finishedSessions().first?.outcome == .completed)
    }

    /// One-shot hooks delay the activity call until the intervening timer actions have completed.
    @MainActor
    private final class ProbeActivity: FocusActivityControlling {
        weak var model: FocusTimerModel?
        private(set) var presentedAtEnd: [Bool] = []
        func adopt(for sessionID: UUID?) -> Bool { false }
        var duringStart: (@MainActor () async -> Void)?
        var duringUpdate: (@MainActor () async -> Void)?
        var duringEnd: (@MainActor () async -> Void)?

        func start(_ content: FocusActivityContent) async {
            let action = duringStart
            duringStart = nil
            await action?()
        }

        func update(_ content: FocusActivityContent) async {
            let action = duringUpdate
            duringUpdate = nil
            await action?()
        }

        func end() async {
            presentedAtEnd.append(model?.isPresented ?? false)
            let action = duringEnd
            duringEnd = nil
            await action?()
        }
    }

    @Test func delayedStart_doesNotEndTheReplacementActivity() async {
        let probe = ProbeActivity()
        let model = makeModel(activity: probe)
        probe.duringStart = {
            await model.stop()
            await model.start(task: makeTask("Replacement", source: .local), block: nil)
        }

        await model.start(task: nil, block: nil)

        #expect(model.session?.taskKey == "local:Replacement")
        #expect(probe.presentedAtEnd.count == 1)
    }

    @Test func skipBreak_whilePaused_commitsTheSkipBeforeAReplacementStarts() async throws {
        let probe = ProbeActivity()
        let model = makeModel(activity: probe)
        await model.start(task: nil, block: nil)
        clock.advance(minutes: 26)
        let pausedAt = clock.now
        await model.pause()
        clock.advance(minutes: 10)
        probe.duringUpdate = {
            #expect(model.snapshot(at: clock.now)?.phase == .work(round: 2))
            await model.stop()
            await model.start(task: makeTask("Replacement", source: .local), block: nil)
        }

        await model.skipBreak()

        let ended = try #require(store.finishedSessions().first)
        #expect(ended.state.pauses == [DateInterval(start: pausedAt, end: clock.now)])
        #expect(ended.state.skips == [clock.now])
        #expect(model.session?.taskKey == "local:Replacement")
        #expect(model.session?.state.skips == [])
        #expect(store.runningSession()?.state.skips == [])
        #expect(notifications.pending?.taskKey == "local:Replacement")
    }

    @Test func finishKeepGoing_replacementDuringActivityEnd_keepsItsRecordAndNotice() async throws {
        let probe = ProbeActivity()
        let model = makeModel(settings: FocusTimerSettings(isPomodoro: false), activity: probe)
        await model.start(task: makeTask("Original", source: .local), block: nil)
        clock.advance(minutes: 26)
        probe.duringEnd = {
            await model.start(task: makeTask("Replacement", source: .local), block: nil)
        }

        await model.finish(.keepGoing)

        let replacement = try #require(model.session)
        #expect(replacement.taskKey == "local:Replacement")
        #expect(store.openSessions().map(\.id) == [replacement.id])
        #expect(store.finishedSessions().first?.outcome == .completed)
        #expect(notifications.pending?.taskKey == replacement.taskKey)
        #expect(notifications.scheduleCount == 2)
    }

    @Test func finishKeepGoing_replacementAlreadyStopped_doesNotRestartTheOriginal() async {
        let probe = ProbeActivity()
        let model = makeModel(settings: FocusTimerSettings(isPomodoro: false), activity: probe)
        await model.start(task: nil, block: nil)
        clock.advance(minutes: 26)
        probe.duringEnd = {
            await model.start(task: nil, block: nil)
            await model.stop()
        }

        await model.finish(.keepGoing)

        #expect(model.session == nil)
        #expect(store.openSessions().isEmpty)
        #expect(!model.isPresented)
        #expect(notifications.pending == nil)
    }

    @MainActor
    private final class DelayedCancellation: FocusNotificationScheduling {
        var pending: FocusPhaseNotice?
        var duringCancel: (@MainActor () async -> Void)?

        func schedule(_ notice: FocusPhaseNotice) async { pending = notice }

        func cancel() async {
            let action = duringCancel
            duringCancel = nil
            await action?()
            pending = nil
        }
    }

    @Test func stop_cancellationFinishingAfterReplacement_restoresItsNotice() async {
        let scheduler = DelayedCancellation()
        let model = FocusTimerModel(store: store, settings: { FocusTimerSettings() }, activity: activity,
                                    notifications: scheduler, now: { [clock] in clock.now }, wakesAtPhaseEnd: false)
        await model.start(task: nil, block: nil)
        scheduler.duringCancel = {
            await model.start(task: makeTask("Replacement", source: .local), block: nil)
        }

        await model.stop()

        #expect(model.session?.taskKey == "local:Replacement")
        #expect(scheduler.pending?.taskKey == "local:Replacement")
        #expect(scheduler.pending?.fireDate == clock.now.addingTimeInterval(25 * 60))
    }

    @Test func finishKeepGoing_keepsTheSheetOpenWhileTheFinishedSessionEnds() async {
        let probe = ProbeActivity()
        let model = FocusTimerModel(store: store, settings: { FocusTimerSettings(isPomodoro: false) }, activity: probe,
                                    notifications: notifications, now: { [clock] in clock.now }, wakesAtPhaseEnd: false,
                                    asksDurationAtStart: { true })
        probe.model = model
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        clock.advance(minutes: 26)
        await model.finish(.keepGoing)
        // The sheet must never close in between: a presentation set again right after a dismissal is dropped by SwiftUI.
        #expect(probe.presentedAtEnd == [true])
        #expect(model.isPresented)
        #expect(model.session != nil)
    }

    @Test func stop_closesTheSheetBeforeTheActivityEnds() async {
        let probe = ProbeActivity()
        let model = FocusTimerModel(store: store, settings: { FocusTimerSettings(isPomodoro: false) }, activity: probe,
                                    notifications: notifications, now: { [clock] in clock.now }, wakesAtPhaseEnd: false,
                                    asksDurationAtStart: { true })
        probe.model = model
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        clock.advance(minutes: 10)
        await model.stop()
        #expect(probe.presentedAtEnd == [false])
        #expect(!model.isPresented)
    }

    @Test func stopWithinAMinute_discardsTheSession() async {
        let model = makeModel()
        await model.start(task: nil, block: nil)
        clock.advance(minutes: 0.5)
        await model.stop()
        #expect(model.session == nil)
        #expect(model.lastPiece == nil)
        #expect(store.finishedSessions().first?.outcome == .discarded)
        #expect(activity.endCount == 1)
    }

    @Test func stopDuringThePhase_leavesAnEarlyPiece() async {
        let model = makeModel()
        await model.start(task: nil, block: nil)
        clock.advance(minutes: 10)
        await model.stop()
        #expect(model.lastPiece == .endedEarly(.two))
        #expect(store.finishedSessions().first?.outcome == .aborted)
    }

    @Test func completeDuringTheWorkPhase_isCompleted_withTheReachedStage() async {
        let model = makeModel()
        var completed: [String] = []
        model.completeTask = { completed.append($0) }
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        // 18 of 25 minutes: "Erledigt" ends the session as completed, with the stage reached and not marked early.
        clock.advance(minutes: 18)
        await model.finish(.complete)
        #expect(completed == ["local:Aufgabe"])
        #expect(store.finishedSessions().first?.outcome == .completed)
        #expect(store.finishedSessions().first?.focusedSeconds == 18 * 60)
        #expect(model.lastPiece == .completed(.two))
        #expect(model.lastPiece?.isEndedEarly == false)
    }

    @Test func completeDuringABreak_isCompleted() async {
        let model = makeModel()
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        // 25 minutes of work, 2 minutes into the short break.
        clock.advance(minutes: 27)
        #expect(model.snapshot(at: clock.now)?.phase == .shortBreak(round: 1))
        await model.finish(.complete)
        #expect(store.finishedSessions().first?.outcome == .completed)
        #expect(model.lastPiece == .completed(.three))
    }

    @Test func completeWithinTheFirstMinute_leavesNoPiece() async {
        let model = makeModel()
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        clock.advance(minutes: 0.5)
        await model.finish(.complete)
        #expect(model.session == nil)
        #expect(model.lastPiece == nil)
        #expect(store.finishedSessions().first?.piece == nil)
    }

    @Test func storedAbortedSession_readsAsEndedEarly() {
        // Sessions stored before the rename keep their raw value "aborted" and read as "ended early".
        let record = FocusSessionRecord(taskKey: nil, blockEventID: nil, title: "Alt",
                                        state: FocusTimerState(start: clock.now, settings: FocusTimerSettings()))
        record.outcomeRaw = "aborted"
        record.focusedSeconds = 12 * 60
        #expect(record.piece == .endedEarly(.two))
        record.outcomeRaw = "completed"
        #expect(record.piece == .completed(.two))
    }

    @Test func relaunch_restoresTheRunningSession() async {
        let first = makeModel()
        await first.start(task: makeTask("Aufgabe", source: .local), block: nil)
        clock.advance(minutes: 31)
        // The app was killed; a new model starts with the same store, the Live Activity still exists.
        let secondActivity = FakeFocusActivity()
        secondActivity.existing = true
        let second = makeModel(activity: secondActivity)
        await second.restore()
        #expect(second.session?.taskKey == "local:Aufgabe")
        #expect(second.snapshot(at: clock.now)?.phase == .work(round: 2))
        #expect(secondActivity.adoptCount == 1)
        #expect(secondActivity.started.isEmpty)
        #expect(secondActivity.latest?.kind == .work && secondActivity.latest?.round == 2)
        #expect(notifications.pending?.fireDate == testNow().addingTimeInterval(55 * 60))
    }

    @Test func relaunch_withoutActivity_startsOne() async {
        let first = makeModel()
        await first.start(task: nil, block: nil)
        let secondActivity = FakeFocusActivity()
        let second = makeModel(activity: secondActivity)
        await second.restore()
        #expect(secondActivity.started.count == 1)
    }

    @Test func relaunch_endsAStaleSession() async {
        let first = makeModel()
        await first.start(task: nil, block: nil)
        clock.advance(minutes: 13 * 60)
        let secondActivity = FakeFocusActivity()
        secondActivity.existing = true
        let second = makeModel(activity: secondActivity)
        await second.restore()
        #expect(second.session == nil)
        #expect(store.runningSession() == nil)
        #expect(secondActivity.endCount == 1)
        #expect(notifications.pending == nil)
        // It ran through (pomodoro finished long ago), so it counts as completed with its 100 focus minutes.
        let ended = store.finishedSessions().first
        #expect(ended?.outcome == .completed)
        #expect(ended?.focusedSeconds == 100 * 60)
    }

    @Test func relaunch_endsAnAbandonedSessionWithoutFocusAsDiscarded() async {
        let first = makeModel(settings: FocusTimerSettings(workMinutes: 120, isPomodoro: false))
        await first.start(task: nil, block: nil)
        await first.pause()
        clock.advance(minutes: 13 * 60)
        let second = makeModel()
        await second.restore()
        #expect(store.finishedSessions().first?.outcome == .discarded)
    }

    @Test func onlyOneSessionRuns() async {
        let model = makeModel()
        await model.start(task: makeTask("Erste", source: .local), block: nil)
        model.isPresented = false
        await model.start(task: makeTask("Zweite", source: .local), block: nil)
        #expect(model.session?.taskKey == "local:Erste")
        #expect(model.isPresented)
        #expect(activity.started.count == 1)
        let count = (try? container.mainContext.fetchCount(FetchDescriptor<FocusSessionRecord>())) ?? 0
        #expect(count == 1)
    }

    @Test func completingTheTaskElsewhere_endsTheSession() async {
        let model = makeModel()
        await model.start(task: makeTask("Aufgabe", source: .local), block: nil)
        clock.advance(minutes: 12)
        await model.didComplete(taskKey: "local:Andere")
        #expect(model.session != nil)
        await model.didComplete(taskKey: "local:Aufgabe")
        #expect(model.session == nil)
        #expect(store.finishedSessions().first?.outcome == .completed)
        #expect(store.finishedSessions().first?.focusedSeconds == 12 * 60)
    }
}
