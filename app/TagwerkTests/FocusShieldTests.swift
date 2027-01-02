import DeviceActivity
import FamilyControls
import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusShieldTests {
    private final class Probe {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        var access: FocusShieldController.Access = .approved
        var fails = false
        var blocked = false
        var requests = 0
        var registered: FocusShieldPlan?

        var store: FocusShieldStore {
            FocusShieldStore(directory: directory) { [weak self] in self?.blocked = $0 != nil }
        }

        @MainActor func controller(_ clock: FocusTestClock, registrationGate: Gate? = nil,
                                   authorizationGate: Gate? = nil, hasStoredProfile: ((UUID) -> Bool)? = nil) -> FocusShieldController {
            FocusShieldController(store: store, access: { self.access }, hasStoredProfile: hasStoredProfile, authorize: {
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
        shield.select(shield.selection)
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
        probe.access = .denied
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
        probe.access = .denied
        restored.checkRevocation()
        await restored.settle()
        #expect(!restored.isConfigured && restored.problem == .access && !probe.blocked)
        #expect(try probe.store.read() == FocusShieldState(isEnabled: false))

        probe.access = .approved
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
        typealias Settings = FocusShieldSettings<String>
        var settings = try decoder.decode(Settings.self, from: encoder.encode(legacy))
        #expect(settings.isEnabled && settings.activeExceptions(at: clock.now) == legacy.exceptions)
        settings.setEnabled(false)
        settings = try decoder.decode(Settings.self, from: encoder.encode(settings))
        #expect(!settings.isEnabled && settings.isConfigured && settings.plan == nil)
        #expect(settings.exceptions == legacy.exceptions && settings.activeExceptions(at: clock.now) == nil)
        settings.setEnabled(true)
        try settings.refresh { Set($0.map { $0 + "-fresh" }) }
        settings.plan = plan
        #expect(settings.activeExceptions(at: clock.now) == ["one-fresh", "two-fresh"])
        #expect(throws: CocoaError.self) { try settings.refresh { _ in ["one-fresh"] } }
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

    @Test func readingFocusSharesShieldAndActivityAcrossPauses() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let shield = probe.controller(clock)
        let activity = FakeFocusActivity()
        let timer = FocusTimerModel(store: FocusStore(context: container.mainContext), settings: { .init() },
                                    activity: activity, notifications: FakeFocusNotifications(),
                                    now: { clock.now }, wakesAtPhaseEnd: false, shield: shield)
        await configure(shield)
        await timer.start(task: nil, block: nil, choice: .minutes(8), readingID: UUID())
        #expect(probe.blocked && probe.registered?.work.first?.duration == 480)
        #expect(activity.latest?.phaseEnd == clock.now.addingTimeInterval(480))
        clock.advance(minutes: 2)
        await timer.handle(.togglePause, for: try #require(timer.session?.id))
        #expect(!probe.blocked && activity.latest?.pausedRemaining == 360)
        clock.advance(minutes: 3)
        await timer.handle(.togglePause, for: try #require(timer.session?.id))
        #expect(probe.blocked && activity.latest?.phaseEnd == clock.now.addingTimeInterval(360))
        await timer.stop()
        #expect(!activity.isActive && !probe.blocked && probe.registered == nil)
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
        await model.handle(.togglePause, for: try #require(model.session?.id))
        #expect(!probe.blocked && probe.registered == nil)
        try probe.store.reconcile(first.name(at: 0), now: { clock.now })
        #expect(!probe.blocked)
        clock.advance(minutes: 3)
        await model.handle(.togglePause, for: try #require(model.session?.id))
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
        probe.access = .denied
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

    @Test func profileAllowsOnlyItsOwnCompleteNonemptyExceptionSet() throws {
        let id = UUID()
        let selection = try FocusProfileExceptions(id: id, tokens: ["a", "b"])
        let data = try PropertyListEncoder().encode(selection)
        let stored = try PropertyListDecoder().decode(FocusProfileExceptions<String>.self, from: data)
        let updated = try stored.refreshed(for: id) { Set($0.map { $0 + "-fresh" }) }
        #expect(updated.tokens == ["a-fresh", "b-fresh"])
        #expect(throws: CocoaError.self) { try stored.refreshed(for: UUID()) { $0 } }
        #expect(throws: CocoaError.self) { try stored.refreshed(for: id) { _ in ["a"] } }
        #expect(throws: CocoaError.self) { try FocusProfileExceptions<String>(id: id, tokens: []) }
        #expect(throws: CocoaError.self) { try FocusProfileExceptions(id: id, tokens: Set(0...50)) }
    }

    @Test func profileOnlyColdStartRevalidatesOnceAndChecksTheSelectionAgainAfterAccess() async throws {
        let gate = Gate()
        let id = UUID()
        probe.access = .notDetermined
        let shield = probe.controller(clock, authorizationGate: gate, hasStoredProfile: { $0 == id })
        let profile = FocusProfileRun(name: "Read", load: nil, selectionID: id)
        #expect(!shield.isConfigured)
        shield.sync(running, profile: profile)
        try #require(shield.isRequesting)
        await gate.waitUntilEntered()
        shield.sync(running, verifySchedules: true)
        #expect(probe.requests == 1 && !probe.blocked && probe.registered == nil)
        // The preflight saw an opted-in selection, but it no longer exists by the time access returns.
        probe.access = .approved
        gate.open()
        await shield.settle()
        #expect(shield.hasVerifiedAccess && !shield.isRequesting && shield.problem == .expired)
        #expect(!probe.blocked && shield.plan == nil && probe.registered == nil)
    }

    @Test func lateProfileRevalidationCannotRearmAfterStop() async throws {
        let gate = Gate()
        let id = UUID()
        probe.access = .notDetermined
        let shield = probe.controller(clock, authorizationGate: gate, hasStoredProfile: { $0 == id })
        shield.sync(running, profile: FocusProfileRun(name: "Read", load: nil, selectionID: id))
        try #require(shield.isRequesting)
        await gate.waitUntilEntered()
        shield.sync(nil)
        probe.access = .approved
        gate.open()
        await shield.settle()
        #expect(!shield.usesProfile && !shield.isRequesting && !shield.hasVerifiedAccess)
        #expect(!probe.blocked && probe.registered == nil && shield.plan == nil)
    }

    @Test func missingDamagedOrRevokedProfileNeverRequestsAccessOnColdStart() async throws {
        let id = UUID()
        let profile = FocusProfileRun(name: "Read", load: nil, selectionID: id)
        probe.access = .notDetermined
        let missing = probe.controller(clock)
        missing.sync(running, profile: profile)
        await missing.settle()
        #expect(missing.problem == .expired && probe.requests == 0)
        let file = try writeUnreadableSelection(id)
        let damaged = probe.controller(clock)
        damaged.sync(running, profile: profile)
        await damaged.settle()
        #expect(damaged.problem == .expired && probe.requests == 0 && !probe.blocked)
        probe.access = .denied
        let denied = probe.controller(clock, hasStoredProfile: { $0 == id })
        denied.sync(running, profile: profile)
        await denied.settle()
        #expect(denied.problem == .access && probe.requests == 0 && !probe.blocked)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func interruptedProfileAuthorizationPreservesTheLocalSelectionWithoutRepeatedPrompts() async throws {
        let id = UUID()
        let file = try writeUnreadableSelection(id)
        probe.access = .notDetermined
        let shield = probe.controller(clock, hasStoredProfile: { $0 == id })
        shield.sync(running, profile: FocusProfileRun(name: "Read", load: nil, selectionID: id))
        await shield.settle()
        shield.sync(running, verifySchedules: true)
        await shield.settle()
        #expect(shield.problem == .access && !shield.hasVerifiedAccess && !shield.isRequesting)
        #expect(probe.requests == 1 && !probe.blocked && probe.registered == nil)
        #expect(try Data(contentsOf: file) == Data([0, 1, 2]))
        probe.access = .denied
        shield.sync(running)
        await shield.settle()
        #expect(probe.requests == 1 && !FileManager.default.fileExists(atPath: file.path))
    }

    @Test func metadataEditsKeepUnreadableSelectionUntilExplicitRemoval() async throws {
        let id = UUID()
        let file = try writeUnreadableSelection(id)
        let library = FocusProfileStore()
        var profile = try library.save(FocusProfile(name: "Old"), selectionID: id)
        probe.access = .notDetermined
        let shield = probe.controller(clock)
        var apps = FocusProfileAppSelection.unchanged(shield.profileSelection(id))
        #expect(apps.value == nil)
        apps.pick(FamilyActivitySelection(includeEntireCategory: false))
        profile.name = "Renamed"
        profile = try shield.saveProfile(profile, selection: apps, in: library)
        #expect(library.selectionID(for: profile) == id)
        #expect(try Data(contentsOf: file) == Data([0, 1, 2]))
        probe.access = .approved
        shield.requestAccess(forProfile: true)
        await shield.settle()
        apps.reload(shield.profileSelection(id))
        profile.timer.workMinutes = 40
        profile = try shield.saveProfile(profile, selection: apps, in: library)
        #expect(library.selectionID(for: profile) == id)
        #expect(try Data(contentsOf: file) == Data([0, 1, 2]))
        profile = try shield.saveProfile(profile, selection: .remove, in: library)
        #expect(library.selectionID(for: profile) == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aReloadUpdatesAnUntouchedEditorAndRespectsAnExplicitRemoval() {
        var apps = FocusProfileAppSelection.unchanged(nil)
        let loaded = FamilyActivitySelection(includeEntireCategory: false)
        apps.reload(loaded)
        #expect(apps.value != nil)
        apps = .remove
        apps.reload(loaded)
        #expect(apps.value == nil)
    }

    @Test func losingAccessDiscardsCachedAndDraftSelectionsButKeepsAnExplicitRemoval() {
        let selection = FamilyActivitySelection(includeEntireCategory: false)
        for initial in [FocusProfileAppSelection.unchanged(selection), .replace(selection), .unchanged(nil)] {
            var apps = initial
            apps.discardInaccessibleSelection()
            #expect(apps.value == nil)
            apps.reload(selection)
            #expect(apps.value != nil)
        }
        var removed = FocusProfileAppSelection.remove
        removed.discardInaccessibleSelection()
        removed.reload(selection)
        #expect(removed.value == nil)
    }

    private func writeUnreadableSelection(_ id: UUID) throws -> URL {
        let folder = probe.directory.appending(path: "profiles")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: id.uuidString)
        try Data([0, 1, 2]).write(to: file)
        return file
    }

    @Test func missingOrDamagedProfileSelectionNeverFallsBackToGlobalBlocking() async throws {
        let shield = probe.controller(clock)
        await configure(shield)
        shield.sync(running)
        await shield.settle()
        let old = try #require(shield.plan)
        #expect(probe.blocked)
        let id = UUID()
        let profile = FocusProfileRun(name: "Test", load: .low, selectionID: id)
        shield.sync(running, profile: profile)
        await shield.settle()
        #expect(!probe.blocked && probe.registered == nil && shield.problem == .expired)
        try probe.store.reconcile(old.name(at: 0), now: { clock.now })
        #expect(!probe.blocked)
        _ = try writeUnreadableSelection(id)
        shield.sync(running, profile: profile, verifySchedules: true)
        await shield.settle()
        #expect(!probe.blocked && shield.plan == nil && probe.requests == 1)
        shield.sync(nil)
        shield.sync(running)
        await shield.settle()
        #expect(probe.blocked && shield.isConfigured)
        let restored = probe.controller(clock)
        restored.sync(running, profile: FocusProfileRun(name: "New device", load: nil, selectionID: nil))
        await restored.settle()
        #expect(!probe.blocked && restored.plan == nil && probe.requests == 1)
        #expect(try probe.store.read()?.confirmedWithoutExceptions == true)
    }

    @Test func coldRevocationAndImportedProfilesNeverReactivateGlobalBlocking() async throws {
        let first = probe.controller(clock)
        first.sync(running)
        await configure(first)
        await first.settle()
        #expect(probe.blocked)
        let profiles = FocusProfileStore()
        let id = UUID()
        var profile = try profiles.save(FocusProfile(name: "Original"), selectionID: id)
        let folder = probe.directory.appending(path: "profiles")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: id.uuidString)
        try Data([1]).write(to: file)
        probe.access = .denied
        let restored = probe.controller(clock)
        restored.checkRevocation(denied: true)
        await restored.settle()
        #expect(!probe.blocked && probe.registered == nil && restored.problem == .access)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        profile.name = "Imported"
        try profiles.replaceCatalog(.init(profiles: [profile]))
        probe.access = .approved
        restored.sync(running, profile: .init(name: profile.name, load: nil, selectionID: profiles.selectionID(for: profile)))
        await restored.settle()
        #expect(restored.usesProfile && !restored.isConfigured && restored.plan == nil)
        #expect(!probe.blocked && probe.requests == 1)
    }

    @Test func profileRevocationOrCorruptSessionLeavesAppsFree() async throws {
        let shield = probe.controller(clock)
        await configure(shield)
        shield.sync(running)
        await shield.settle()
        let record = FocusSessionRecord(taskKey: nil, blockEventID: nil, title: "", state: running)
        record.profileJSON = Data([0])
        let unavailable = try #require(record.profile)
        shield.sync(running, profile: unavailable)
        await shield.settle()
        #expect(!probe.blocked && shield.usesProfile && !shield.isEnabled)
        probe.access = .denied
        shield.checkRevocation()
        await shield.settle()
        #expect(!probe.blocked && shield.problem == .access && probe.registered == nil)
        let plan = FocusShieldPlan(work: [DateInterval(start: clock.now, duration: 300)], selectionID: UUID())
        var settings = FocusShieldSettings<String>()
        settings.confirmWithoutExceptions()
        settings.plan = plan
        #expect(settings.activeExceptions(at: clock.now) == nil)
    }

    @Test func inFlightGlobalRegistrationCannotRearmAfterSwitchingToAnUnconfiguredProfile() async {
        let gate = Gate()
        let shield = probe.controller(clock, registrationGate: gate)
        shield.sync(running)
        await configure(shield)
        await gate.waitUntilEntered()
        shield.sync(running, profile: FocusProfileRun(name: "Free", load: nil, selectionID: nil))
        gate.open()
        await shield.settle()
        #expect(!probe.blocked && shield.plan == nil && shield.usesProfile)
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
        #expect(!FocusShieldController.accepts(apps: 0, categories: 0, websites: 0))
        #expect(FocusShieldController.accepts(apps: 1, categories: 0, websites: 0))
        #expect(FocusShieldController.accepts(apps: 50, categories: 0, websites: 0))
        #expect(!FocusShieldController.accepts(apps: 51, categories: 0, websites: 0))
        #expect(!FocusShieldController.accepts(apps: 1, categories: 1, websites: 0))
        #expect(!FocusShieldController.accepts(apps: 1, categories: 0, websites: 1))
    }
}
