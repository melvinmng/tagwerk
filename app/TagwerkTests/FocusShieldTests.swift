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

    private func configure(_ shield: FocusShieldController) async {
        shield.requestAccess()
        await shield.settle()
        shield.confirmWithoutExceptions()
    }

    @Test func defaultPreferenceRequiresAccessAndASeparateConfirmation() async throws {
        let shield = probe.controller(clock)
        shield.sync(running)
        shield.confirmWithoutExceptions()
        await shield.settle()
        #expect(shield.isEnabled && !shield.isConfigured && !shield.hasVerifiedAccess)
        #expect(!probe.blocked && probe.requests == 0 && probe.registered == nil)
        #expect(try probe.store.read() == nil)
        shield.requestAccess()
        await shield.settle()
        #expect(shield.hasVerifiedAccess && !shield.isConfigured && !probe.blocked)
        shield.select(shield.selection(for: .allExcept), for: .allExcept)
        #expect(shield.problem == .selection && !shield.isConfigured && !probe.blocked)
        shield.sync(running)
        await shield.settle()
        #expect(probe.requests == 1 && probe.registered == nil)
        shield.confirmWithoutExceptions()
        await shield.settle()
        #expect(shield.isConfigured && probe.blocked && probe.registered != nil)
        #expect(try probe.store.read()?.confirmedWithoutExceptions == true)
    }

    @Test func denialLeavesTheTimerFreeAndNeverPromptsOnRelaunch() async throws {
        probe.granted = false
        let shield = probe.controller(clock)
        shield.sync(running)
        shield.requestAccess()
        await shield.settle()
        #expect(shield.problem == .access)
        #expect(!shield.isEnabled && !probe.blocked && probe.registered == nil)
        #expect(try probe.store.read() == FocusShieldState(isEnabled: false))
        let restored = probe.controller(clock)
        restored.sync(running)
        await restored.settle()
        #expect(!restored.isEnabled && !probe.blocked && probe.requests == 1)
    }

    @Test func explicitOffBeforeAnySetupSurvivesRelaunch() async throws {
        let first = probe.controller(clock)
        first.setEnabled(false)
        await first.settle()
        let next = probe.controller(clock)
        next.sync(running)
        await next.settle()
        #expect(!next.isEnabled && !next.isConfigured && !probe.blocked)
        next.setEnabled(true)
        await next.settle()
        #expect(next.isEnabled && !next.isConfigured && !probe.blocked && probe.requests == 0)
    }

    @Test func switchingOffKeepsTheChoiceButResetAndRevocationForgetIt() async throws {
        let shield = probe.controller(clock)
        shield.sync(running)
        await configure(shield)
        await shield.settle()
        let plan = try #require(shield.plan)
        shield.setEnabled(false)
        await shield.settle()
        try probe.store.reconcile(plan.name(at: 0), now: { clock.now })
        #expect(!probe.blocked && shield.isConfigured && probe.registered == nil)
        shield.setEnabled(true)
        await shield.settle()
        #expect(probe.blocked && probe.requests == 1 && shield.plan != plan)
        shield.setEnabled(false)
        await shield.settle()

        let restored = probe.controller(clock)
        restored.sync(running)
        await restored.settle()
        #expect(!restored.isEnabled && restored.isConfigured && probe.requests == 1 && !probe.blocked)
        restored.setEnabled(true)
        await restored.settle()
        #expect(probe.blocked && probe.requests == 2)
        restored.setEnabled(false)
        probe.granted = false
        restored.checkRevocation()
        await restored.settle()
        #expect(!restored.isConfigured && restored.problem == .access && !probe.blocked)
        #expect(try probe.store.read() == FocusShieldState(isEnabled: false))

        probe.granted = true
        restored.setEnabled(true)
        await configure(restored)
        await restored.settle()
        #expect(probe.blocked)
        restored.clearSelection()
        await restored.settle()
        #expect(try probe.store.read() == FocusShieldState(isEnabled: false))
        #expect(!restored.hasVerifiedAccess && !restored.isConfigured && !probe.blocked)
    }

    private struct LegacyPreferences: Codable {
        let exceptions: Set<String>
        let plan: FocusShieldPlan?
    }

    @Test func oldCustomSelectionSurvivesUpdatesPausingAndTokenRefresh() throws {
        let plan = FocusShieldPlan(work: [DateInterval(start: clock.now, duration: 300)])
        let legacy = LegacyPreferences(exceptions: ["one", "two"], plan: plan)
        let encoder = PropertyListEncoder()
        let decoder = PropertyListDecoder()
        typealias Settings = FocusShieldSettings<String, String>
        var settings = try decoder.decode(Settings.self, from: encoder.encode(legacy))
        #expect(settings.isEnabled && settings.activeRule(at: clock.now) == .allExcept(legacy.exceptions))
        settings.setEnabled(false)
        settings = try decoder.decode(Settings.self, from: encoder.encode(settings))
        #expect(!settings.isEnabled && settings.isConfigured && settings.plan == nil)
        #expect(settings.exceptions == legacy.exceptions && settings.activeRule(at: clock.now) == nil)
        settings.setEnabled(true)
        try settings.refresh(apps: { Set($0.map { $0 + "-fresh" }) }, categories: { $0 })
        settings.plan = plan
        #expect(settings.activeRule(at: clock.now) == .allExcept(["one-fresh", "two-fresh"]))
        #expect(throws: CocoaError.self) { try settings.refresh(apps: { _ in ["one-fresh"] }, categories: { $0 }) }
    }

    @Test func legacyEmptySelectionAndDisabledPlansNeverArmTheExtension() throws {
        let plan = FocusShieldPlan(work: [DateInterval(start: clock.now, duration: 300)])
        let legacy = LegacyPreferences(exceptions: [], plan: plan)
        let encoded = try PropertyListEncoder().encode(legacy)
        var settings = try PropertyListDecoder().decode(FocusShieldState.self, from: encoded)
        #expect(settings.isEnabled && !settings.isConfigured)
        for disabled in [false, true] {
            if disabled {
                settings.confirmWithoutExceptions()
                settings.setEnabled(false)
                settings.plan = plan
            }
            try probe.store.replace(with: settings, now: { clock.now })
            #expect(!probe.blocked)
            try probe.store.reconcile(plan.name(at: 0), now: { clock.now })
            #expect(!probe.blocked)
            #expect(try probe.store.read()?.plan == nil)
        }
    }

    @Test func timerPauseResumeBreakSkipAndControlStop() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let shield = probe.controller(clock)
        let model = FocusTimerModel(store: FocusStore(context: container.mainContext), settings: { .init(rounds: 2) },
                                    activity: FakeFocusActivity(), notifications: FakeFocusNotifications(),
                                    now: { clock.now }, wakesAtPhaseEnd: false, shield: shield)
        await configure(shield)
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
        await configure(shield)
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
        await configure(first)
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
        #expect(try probe.store.read() == FocusShieldState(isEnabled: false))
        #expect(probe.registered == nil)
    }

    @Test func scheduleFailureDoesNotLockAndRetryCanRecover() async throws {
        let shield = probe.controller(clock)
        probe.fails = true
        shield.sync(running)
        await configure(shield)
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
        let paused = try #require(try probe.store.read())
        #expect(!paused.isEnabled && paused.isConfigured && paused.plan == nil)
    }

    @Test func foregroundVerifiesTheScheduleAndReleasesOnFailure() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let shield = probe.controller(clock)
        let model = FocusTimerModel(store: FocusStore(context: container.mainContext), settings: { .init(rounds: 2) },
                                    activity: FakeFocusActivity(), notifications: FakeFocusNotifications(),
                                    now: { clock.now }, wakesAtPhaseEnd: false, shield: shield)
        await configure(shield)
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
        shield.requestAccess()
        await gate.waitUntilEntered()
        shield.setEnabled(false)
        gate.open()
        await shield.settle()
        #expect(!shield.isEnabled && !shield.isRequesting && !probe.blocked)
        #expect(probe.registered == nil)
        #expect(try probe.store.read() == FocusShieldState(isEnabled: false))
    }

    @Test func registrationThatFinishesAfterTheLastPhaseLeavesAppsAvailable() async throws {
        let gate = Gate()
        let shield = probe.controller(clock, registrationGate: gate)
        shield.sync(running)
        await configure(shield)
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
        await configure(shield)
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

    @Test func revokedMonitorClearsThePlanAndCannotReapplyIt() async throws {
        let shield = probe.controller(clock)
        shield.sync(running)
        await configure(shield)
        await shield.settle()
        let plan = try #require(probe.registered)
        #expect(probe.blocked)
        try probe.store.reconcile(plan.name(at: 0), now: { clock.now }, revoked: true)
        #expect(!probe.blocked)
        #expect(try probe.store.read() == FocusShieldState(isEnabled: false))
        clock.advance(minutes: 30)
        try probe.store.reconcile(plan.name(at: 1), now: { clock.now })
        #expect(!probe.blocked)
    }

    @Test func invalidSwitchWhileRunningPreservesTheConfirmedRuleAndMonitors() async throws {
        let shield = probe.controller(clock)
        shield.sync(running)
        await configure(shield)
        await shield.settle()
        let previous = try #require(try probe.store.read())
        let draft = shield.selection(for: .selected)
        #expect(draft.applicationTokens.isEmpty && draft.categoryTokens.isEmpty && !draft.includeEntireCategory)
        shield.select(draft, for: .selected)
        #expect(shield.problem == .blockedSelection && shield.mode == .allExcept)
        #expect(try probe.store.read() == previous)
        #expect(probe.blocked && probe.registered == previous.plan)
        probe.granted = false
        shield.select(draft, for: .selected)
        await shield.settle()
        #expect(!probe.blocked && shield.problem == .access && probe.registered == nil)
    }

    @Test func taskBlockControlAndFollowUpUseTheSameShieldLifecycle() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let shield = probe.controller(clock)
        let model = FocusTimerModel(store: FocusStore(context: container.mainContext), settings: { .init() },
                                    activity: FakeFocusActivity(), notifications: FakeFocusNotifications(),
                                    now: { clock.now }, wakesAtPhaseEnd: false, shield: shield, asksDurationAtStart: { false })
        await configure(shield)
        await model.requestStart(task: makeTask("Task", source: .local), block: nil)
        #expect(probe.blocked)
        await model.stop()
        #expect(!probe.blocked)
        let block = CalendarEvent(id: "block", externalID: nil, calendarID: "plan", title: "Work", start: clock.now,
                                  end: clock.now.addingTimeInterval(600), isAllDay: false, url: nil, isBusy: true, version: "1")
        await model.start(task: nil, block: block, choice: .untilBlockEnd)
        let first = try #require(probe.registered)
        #expect(probe.blocked && first.work.last?.end == block.end)
        clock.advance(minutes: 10)
        await model.finish(.keepGoing)
        #expect(probe.blocked && probe.registered != first)
        await model.stop()
        #expect(!probe.blocked)
        #expect(await model.setRunning(true))
        #expect(probe.blocked)
        #expect(await model.setRunning(false))
        #expect(!probe.blocked)
    }

    @Test func rejectsCategoriesDomainsAndExcessiveAppSelections() {
        #expect(!FocusShieldMode.allExcept.accepts(apps: 0, categories: 0, websites: 0))
        #expect(FocusShieldMode.allExcept.accepts(apps: 1, categories: 0, websites: 0))
        #expect(FocusShieldMode.allExcept.accepts(apps: 50, categories: 0, websites: 0))
        #expect(!FocusShieldMode.allExcept.accepts(apps: 51, categories: 0, websites: 0))
        #expect(!FocusShieldMode.allExcept.accepts(apps: 1, categories: 1, websites: 0))
        #expect(!FocusShieldMode.allExcept.accepts(apps: 1, categories: 0, websites: 1))
    }
}

/// Opaque stand-ins keep the selection and migration tests independent of real device tokens.
struct FocusShieldSelectionTests {
    typealias Settings = FocusShieldSettings<String, String>
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    var plan: FocusShieldPlan {
        FocusShieldPlan(work: [DateInterval(start: start, duration: 300),
                               DateInterval(start: start.addingTimeInterval(600), duration: 300)])
    }

    @Test func migrationPreservesExplicitOffAndRunningConfirmedPlans() throws {
        struct Previous: Codable {
            let isEnabled: Bool
            let exceptions: Set<String>
            let confirmedWithoutExceptions: Bool
            let plan: FocusShieldPlan
        }
        for enabled in [true, false] {
            for allowed: Set<String> in [[], ["phone"]] {
                let old = Previous(isEnabled: enabled, exceptions: allowed, confirmedWithoutExceptions: allowed.isEmpty, plan: plan)
                let migrated = try PropertyListDecoder().decode(Settings.self, from: PropertyListEncoder().encode(old))
                #expect(migrated.mode == .allExcept && migrated.isEnabled == enabled && migrated.plan == old.plan)
                #expect(migrated.activeRule(at: start) == (enabled ? .allExcept(allowed) : nil))
                #expect(migrated.blockedApps.isEmpty && migrated.blockedCategories.isEmpty)
            }
        }
    }

    @Test func explicitSwitchKeepsBothListsSeparateAcrossBreaksAndRelaunch() throws {
        var state = Settings()
        state.plan = plan
        let revision = state.plan?.revision
        #expect(state.select(.allExcept, apps: ["phone"], categories: [], websites: 0) == true)
        #expect(state.activeRule(at: start) == .allExcept(["phone"]))
        #expect(state.select(.selected, apps: ["game"], categories: ["social"], websites: 0) == true)
        let limited = Settings.Rule.selected(apps: ["game"], categories: ["social"])
        #expect(state.activeRule(at: start) == limited)
        state = try PropertyListDecoder().decode(Settings.self, from: PropertyListEncoder().encode(state))
        #expect(state.mode == .selected && state.exceptions == ["phone"] && state.plan?.revision == revision)
        #expect(state.activeRule(at: start.addingTimeInterval(300)) == nil)
        #expect(state.activeRule(at: start.addingTimeInterval(600)) == limited)
        #expect(state.activeRule(at: start.addingTimeInterval(900)) == nil)
        state.setEnabled(false)
        #expect(state.plan == nil && state.activeRule(at: start) == nil)
        state.setEnabled(true)
        #expect(state.activeRule(at: start) == nil)
        state.plan = plan
        #expect(state.activeRule(at: start) == limited)
        #expect(state.select(.allExcept, apps: state.exceptions, categories: [], websites: 0) == true)
        #expect(state.activeRule(at: start) == .allExcept(["phone"]))
        #expect(state.blockedApps == ["game"] && state.blockedCategories == ["social"])
    }

    @Test func aShortBlockListNeedsNoTokensForTheOther203Apps() throws {
        var state = Settings()
        state.plan = plan
        let installed = Set((0..<205).map(String.init))
        #expect(state.select(.selected, apps: ["3", "7"], categories: [], websites: 0) == true)
        guard case let .selected(apps, categories) = state.activeRule(at: start) else {
            Issue.record("Expected an explicit block list")
            return
        }
        #expect(installed.subtracting(apps).count == 203 && categories.isEmpty && state.exceptions.isEmpty)
        #expect(state.select(.selected, apps: [], categories: ["games"], websites: 0) == true)
        #expect(state.activeRule(at: start) == .selected(apps: [], categories: ["games"]))
    }

    @Test func rejectInvalidOrPartialSelectionsWithoutTruncationOrFallback() throws {
        var state = Settings()
        state.confirmWithoutExceptions()
        state.plan = plan
        let limit = Set((0..<50).map(String.init))
        let excess = limit.union(["extra"])
        #expect(state.select(.selected, apps: limit, categories: limit, websites: 0) == true)
        let before = state
        #expect(state.select(.selected, apps: excess, categories: [], websites: 0) == false)
        #expect(state.select(.selected, apps: [], categories: excess, websites: 0) == false)
        #expect(state.select(.selected, apps: [], categories: [], websites: 0) == false)
        #expect(state.select(.selected, apps: limit, categories: limit, websites: 1) == false)
        #expect(state.select(.allExcept, apps: excess, categories: [], websites: 0) == false)
        #expect(state == before)
        #expect(throws: CocoaError.self) {
            try state.refresh(apps: { Set($0.map { $0 + "-new" }) }, categories: { _ in [] })
        }
        #expect(state == before)
        try state.refresh(apps: { $0 }, categories: { Set($0.map { $0 + "-new" }) })
        #expect(state.blockedCategories == Set(limit.map { $0 + "-new" }))
        let data = try PropertyListEncoder().encode(state)
        var record = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        record.removeValue(forKey: "mode")
        let partial = try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0)
        #expect(throws: DecodingError.self) { try PropertyListDecoder().decode(Settings.self, from: partial) }
    }
}
