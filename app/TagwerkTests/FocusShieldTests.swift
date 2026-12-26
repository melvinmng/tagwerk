import DeviceActivity
import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusShieldTests {
    private final class Probe {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        var granted = true
        var fails = false
        var blocked = false
        var requests = 0
        var registered: FocusShieldPlan?

        var store: FocusShieldStore {
            FocusShieldStore(directory: directory) { [weak self] in self?.blocked = $0 != nil }
        }

        @MainActor func controller(_ clock: FocusTestClock, registrationGate: Gate? = nil,
                                   authorizationGate: Gate? = nil) -> FocusShieldController {
            FocusShieldController(store: store, approved: { self.granted }, authorize: {
                self.requests += 1
                await authorizationGate?.wait()
            }, register: { plan in
                if plan != nil { await registrationGate?.wait() }
                if self.fails && plan != nil { throw CocoaError(.fileWriteUnknown) }
                self.registered = plan
            }, now: { clock.now })
        }

        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    private let probe = Probe()
    private let clock = FocusTestClock()
    private var running: FocusTimerState { FocusTimerState(start: clock.now, settings: .init(rounds: 2)) }

    @Test func offByDefaultNoPromptAndNoAccessLeavesAppsAvailable() async throws {
        let shield = probe.controller(clock)
        shield.sync(running)
        await shield.settle()
        #expect(!shield.isEnabled && !probe.blocked && probe.requests == 0)
        probe.granted = false
        shield.setEnabled(true)
        await shield.settle()
        #expect(shield.problem == .access)
        #expect(!shield.isEnabled && !probe.blocked && probe.registered == nil)
        #expect(try probe.store.read() == nil)
    }

    @Test func timerPauseResumeBreakSkipAndControlStop() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let shield = probe.controller(clock)
        let model = FocusTimerModel(store: FocusStore(context: container.mainContext), settings: { .init(rounds: 2) },
                                    activity: FakeFocusActivity(), notifications: FakeFocusNotifications(),
                                    now: { clock.now }, wakesAtPhaseEnd: false, shield: shield)
        shield.setEnabled(true)
        await shield.settle()
        #expect(!probe.blocked && probe.requests == 1)
        await model.start(task: nil, block: nil)
        let first = try #require(probe.registered)
        #expect(probe.blocked && first.work.count == 2)
        clock.advance(minutes: 21)
        await model.handle(.togglePause)
        #expect(!probe.blocked && probe.registered == nil)
        try probe.store.reconcile(first.name(at: 0), now: { clock.now })
        #expect(!probe.blocked)
        clock.advance(minutes: 3)
        await model.handle(.togglePause)
        let resumed = try #require(probe.registered)
        #expect(probe.blocked && resumed.revision != first.revision)
        #expect(resumed.work.first?.duration == 240)
        clock.advance(minutes: 4)
        await model.refresh()
        #expect(!probe.blocked)
        clock.advance(minutes: 1)
        await model.skipBreak()
        #expect(probe.blocked)
        #expect(await model.setRunning(false))
        #expect(!probe.blocked && probe.registered == nil)
        #expect(try probe.store.read()?.plan == nil)
    }

    @Test func extensionUsesCurrentTimeAndIgnoresOldRevisions() async throws {
        let shield = probe.controller(clock)
        shield.sync(running)
        shield.setEnabled(true)
        await shield.settle()
        let plan = try #require(probe.registered)
        let name = plan.name(at: 0)
        #expect(probe.blocked)
        clock.advance(minutes: 25)
        try probe.store.reconcile(name, now: { clock.now })
        #expect(!probe.blocked)
        clock.advance(minutes: 5)
        try probe.store.reconcile(name, now: { clock.now })
        #expect(probe.blocked)
        try probe.store.reconcile(FocusShieldPlan(work: plan.work).name(at: 0), now: { .distantFuture })
        #expect(probe.blocked)
        clock.advance(minutes: 25)
        try probe.store.reconcile(plan.name(at: 1), now: { clock.now })
        #expect(!probe.blocked)
        #expect(try probe.store.read()?.plan == nil)
    }

    @Test func coldStartRestoresOnlyAnExistingSessionAndHonorsRevocation() async throws {
        let first = probe.controller(clock)
        let state = running
        first.sync(state)
        first.setEnabled(true)
        await first.settle()
        #expect(probe.blocked)
        let second = probe.controller(clock)
        second.sync(nil)
        #expect(!probe.blocked)
        await second.settle()
        #expect(second.isEnabled && probe.registered == nil)
        second.sync(state)
        await second.settle()
        #expect(probe.blocked)
        probe.granted = false
        second.checkRevocation()
        #expect(!probe.blocked && !second.isEnabled && second.problem == .access)
        await second.settle()
        #expect(try probe.store.read() == nil)
        #expect(probe.registered == nil)
    }

    @Test func scheduleFailureDoesNotLockAndRetryCanRecover() async throws {
        let shield = probe.controller(clock)
        probe.fails = true
        shield.sync(running)
        shield.setEnabled(true)
        await shield.settle()
        #expect(!probe.blocked && shield.problem == .schedule)
        #expect(try probe.store.read()?.plan == nil)
        probe.fails = false
        shield.retry()
        await shield.settle()
        #expect(probe.blocked && shield.problem == nil)
        shield.setEnabled(false)
        #expect(!probe.blocked)
        await shield.settle()
        #expect(try probe.store.read() == nil)
    }

    @Test func foregroundVerifiesTheScheduleAndReleasesOnFailure() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let shield = probe.controller(clock)
        let model = FocusTimerModel(store: FocusStore(context: container.mainContext), settings: { .init(rounds: 2) },
                                    activity: FakeFocusActivity(), notifications: FakeFocusNotifications(),
                                    now: { clock.now }, wakesAtPhaseEnd: false, shield: shield)
        shield.setEnabled(true)
        await shield.settle()
        await model.start(task: nil, block: nil)
        #expect(probe.blocked)
        probe.fails = true
        await model.restore()
        #expect(!probe.blocked && shield.problem == .schedule)
        #expect(try probe.store.read()?.plan == nil)
        probe.fails = false
        await model.restore()
        #expect(probe.blocked && shield.problem == nil)
        clock.advance(minutes: 25)
        await model.restore()
        #expect(!probe.blocked && probe.registered != nil)
    }

    @Test func lateAuthorizationCannotReactivateADisabledShield() async throws {
        let gate = Gate()
        let shield = probe.controller(clock, authorizationGate: gate)
        shield.sync(running)
        shield.setEnabled(true)
        await gate.waitUntilEntered()
        shield.setEnabled(false)
        gate.open()
        await shield.settle()
        #expect(!shield.isEnabled && !shield.isRequesting && !probe.blocked)
        #expect(probe.registered == nil)
        #expect(try probe.store.read() == nil)
    }

    @Test func registrationThatFinishesAfterTheLastPhaseLeavesAppsAvailable() async throws {
        let gate = Gate()
        let shield = probe.controller(clock, registrationGate: gate)
        shield.sync(running)
        shield.setEnabled(true)
        await gate.waitUntilEntered()
        clock.advance(minutes: 55)
        gate.open()
        await shield.settle()
        #expect(!probe.blocked && shield.plan == nil)
        #expect(try probe.store.read()?.plan == nil)
    }

    @Test func delayedRegistrationCannotRearmAfterStop() async {
        let gate = Gate()
        let shield = probe.controller(clock, registrationGate: gate)
        shield.sync(running)
        shield.setEnabled(true)
        await gate.waitUntilEntered()
        shield.sync(nil)
        gate.open()
        await shield.settle()
        #expect(!probe.blocked && shield.plan == nil)
    }

    @Test func shortWindowKeepsExactEndAndNeverStartsEarly() throws {
        let start = Date(timeIntervalSince1970: 1_798_329_600)
        let work = DateInterval(start: start, duration: 300)
        let plan = FocusShieldPlan(work: [work])
        let window = FocusShieldPlan.Window(work)
        #expect(window.end == work.end && window.start == start.addingTimeInterval(-600))
        #expect(window.warningSeconds == 300)
        #expect(!plan.isWorking(at: window.start))
        #expect(plan.isWorking(at: start))
        #expect(!plan.isWorking(at: work.end))
        let schedule = FocusShieldSchedules.schedule(for: window)
        #expect(!schedule.repeats && schedule.warningTime == DateComponents(minute: 5, second: 0))
        #expect(schedule.intervalEnd.date == work.end)
        let regular = FocusShieldPlan.Window(DateInterval(start: start, duration: 1500))
        #expect(regular.start == start && regular.warningSeconds == nil)
    }

    @Test func rejectsCategoriesDomainsAndExcessiveAppSelections() {
        #expect(FocusShieldController.accepts(apps: 0, categories: 0, websites: 0))
        #expect(FocusShieldController.accepts(apps: 50, categories: 0, websites: 0))
        #expect(!FocusShieldController.accepts(apps: 51, categories: 0, websites: 0))
        #expect(!FocusShieldController.accepts(apps: 1, categories: 1, websites: 0))
        #expect(!FocusShieldController.accepts(apps: 1, categories: 0, websites: 1))
    }
}
