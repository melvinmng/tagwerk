import Foundation
import HealthBridge
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct SleepHealthTests {
    private let suite: String
    private let defaults: UserDefaults
    private let container: ModelContainer
    private let health = FakeHealthStore()
    private let now = PlanDay(year: 2026, month: 11, day: 18).startDate(in: .tagwerk).addingTimeInterval(12 * 3600)

    init() throws {
        let suite = UUID().uuidString
        self.suite = suite
        defaults = try #require(UserDefaults(suiteName: suite))
        container = try ModelContainerFactory.make(inMemory: true)
    }

    private func cleanUp() { defaults.removePersistentDomain(forName: suite) }

    private func timer(started: Bool = false) -> SleepSession {
        if started { defaults.set(now.addingTimeInterval(-8 * 3600), forKey: "wake.sleepStart") }
        return SleepSession(history: SleepHistoryStore(context: container.mainContext), defaults: defaults,
                            now: { [now] in now }, sleepHealth: health)
    }

    private func review(_ session: SleepSession) throws -> WeekReviewModel {
        let context = container.mainContext
        return WeekReviewModel(store: IntakeStore(context: context), health: health, settings: try AppSettings.current(in: context),
                               now: { [now] in now }, sleep: session, completedReminders: { _ in [] }, completedLocalTasks: { _ in [] })
    }

    @Test func launchAndGeneralHealthConsentDoNotAccessSleepAndTheRealReviewUsesMigratedTimers() async throws {
        defer { cleanUp() }
        let end = UITestMode.now().addingTimeInterval(-1)
        let night = Night(start: end.addingTimeInterval(-7200), end: end, snores: nil)
        defaults.set(try JSONEncoder().encode([night]), forKey: SleepHistoryStore.legacyKey)
        let environment = try AppEnvironment(modelContainer: container, sleepDefaults: defaults,
                                             notificationCenter: FakeNotificationCenter(), health: health,
                                             reminderStore: InMemoryReminderStore())
        try await health.requestAuthorization()
        let model = environment.makeWeekReviewModel()
        await model.go(toWeekOf: PlanDay(date: end, calendar: model.calendar))
        #expect(model.weekSleep?.figures?.inBed?.meanDuration == 7200)
        #expect(!model.isWeekEmpty)
        #expect(health.sleepPermissions.isEmpty && health.sleepReads.isEmpty && health.sleepChecks == 0)
        #expect(health.sleepWrites.isEmpty && health.sleepDeletes.isEmpty)
        await environment.sleepSession.healthSync.enable(.read)
        #expect(health.sleepPermissions == [.read])
        _ = environment.modules.setEnabled(false, for: .alarm)
        await model.refreshSleep()
        #expect(model.weekSleep == nil)
        #expect(!environment.sleepSession.healthSync.reads && health.sleepReads.isEmpty)
    }

    @Test func watchSamplesNeverEnterHistoryCloudOrBackupAndRevocationRemovesFigures() async throws {
        let directory = URL.temporaryDirectory.appending(path: suite)
        defer { cleanUp(); try? FileManager.default.removeItem(at: directory) }
        let session = timer(started: true)
        let model = try review(session)
        let sample = HealthSleepInterval(state: .asleep, start: now.addingTimeInterval(-7200), end: now)
        health.sleepSamples = [sample, sample]
        await session.healthSync.enable(.read)
        session.stop()
        await model.reload()
        #expect(model.weekSleep?.figures?.asleep?.meanDuration == 7200)
        #expect(model.weekSleep?.figures?.inBed?.meanDuration == 28800)
        #expect(health.sleepChecks == 0 && health.sleepWrites.isEmpty)
        let context = container.mainContext
        let own = try #require(session.nights.first)
        #expect(try SleepNightBackup.collect(in: context).map(\.night) == [own])
        let cloud = CloudLocalStore(context: context, settings: model.settings,
                                    attachments: NoteAttachmentStore(context: context, directory: directory), canProtect: { true })
        #expect(try CloudLocalStore.sleepNights(from: cloud.read()).map(\.night) == [own])
        health.sleepSamples = []
        await model.refreshSleep()
        #expect(model.weekSleep?.healthStatus == .empty)
        #expect(model.weekSleep?.figures?.asleep == nil)
        health.failSleepRead = true
        await model.refreshSleep()
        #expect(model.weekSleep?.healthStatus == .failed)
        #expect(model.weekSleep?.figures?.inBed?.meanDuration == 28800)
        health.failSleepRead = false
        health.sleepSamples = [sample]
        let gate = Gate()
        health.sleepReadGate = gate
        let refresh = Task { await model.refreshSleep() }
        await gate.waitUntilEntered()
        session.healthSync.disable(.read)
        gate.open()
        await refresh.value
        #expect(model.weekSleep?.healthStatus == .off)
        #expect(model.weekSleep?.figures?.asleep == nil)
        let count = health.sleepReads.count
        await model.goBack()
        #expect(model.weekSleep?.isVisible == false)
        #expect(health.sleepReads.count == count)
    }

    @Test func aLateHealthAnswerCannotReplaceAnotherWeekOrReappearAfterReenabling() async throws {
        defer { cleanUp() }
        let session = timer()
        let review = SleepWeekReview(session: session)
        let calendar = Calendar(identifier: .gregorian)
        let current = try #require(calendar.dateInterval(of: .weekOfYear, for: now))
        let previous = try #require(calendar.dateInterval(of: .weekOfYear, for: current.start.addingTimeInterval(-1)))
        await session.healthSync.enable(.read)
        health.sleepSamples = [.init(state: .asleep, start: now.addingTimeInterval(-3600), end: now)]
        let gate = Gate()
        health.sleepReadGate = gate
        let first = Task { await review.load(in: current, calendar: calendar, now: now) }
        await gate.waitUntilEntered()
        health.sleepReadGate = nil
        await review.load(in: previous, calendar: calendar, now: now)
        gate.open()
        await first.value
        #expect(review.weekStart == previous.start)
        #expect(review.healthStatus == .empty)
        #expect(review.figures?.asleep == nil)
        await review.load(in: current, calendar: calendar, now: now)
        #expect(review.figures?.asleep?.meanDuration == 3600)
        session.healthSync.disable(.read)
        #expect(review.figures?.asleep == nil)
        await session.healthSync.enable(.read)
        #expect(review.figures?.asleep == nil)
    }

    @Test func failedRequestAndDeniedOrRevokedWriteNeverExport() async throws {
        defer { cleanUp() }
        let session = timer(started: true)
        let sync = session.healthSync
        health.failRequests = true
        await sync.enable(.read)
        #expect(sync.requestFailed && !sync.reads)
        health.failRequests = false
        health.sleepAccess = .denied
        await sync.enable(.write)
        #expect(!sync.writes && sync.writeDenied)
        health.sleepAccess = .allowed
        await sync.enable(.write)
        #expect(sync.writes && !sync.reads)
        health.sleepAccess = .denied
        session.stop()
        await sync.flush()
        #expect(sync.writeDenied && !sync.writes)
        #expect(health.sleepWrites.isEmpty && health.sleepReads.isEmpty)
        #expect(session.nights.count == 1)
        let relaunched = timer()
        #expect(!relaunched.healthSync.writes)
    }

    @Test func disablingWhilePermissionCheckIsSuspendedCancelsPendingWrite() async {
        defer { cleanUp() }
        let session = timer(started: true)
        health.sleepAccess = .allowed
        await session.healthSync.enable(.write)
        let gate = Gate()
        health.sleepAccessGate = gate
        session.stop()
        let flush = Task { await session.healthSync.flush() }
        await gate.waitUntilEntered()
        session.healthSync.disable(.write)
        gate.open()
        await flush.value
        #expect(health.sleepWrites.isEmpty)
    }

    @Test(arguments: [false, true])
    func failedExportCannotFollowRestoredTimesWithTheSameID(relaunch: Bool) async throws {
        defer { cleanUp() }
        let session = timer(started: true)
        health.sleepAccess = .allowed
        await session.healthSync.enable(.write)
        health.failWrites = true
        session.stop()
        await session.healthSync.flush()
        let own = try #require(session.nights.first)
        #expect(session.healthSync.writeFailed)
        let data = try #require(defaults.data(forKey: "wake.health.exports.v2"))
        let pairs = try #require(JSONSerialization.jsonObject(with: data) as? [Any])
        let entry = try #require(pairs.last as? [String: Any])
        #expect(Set(entry.keys) == ["version", "action", "fingerprint"])

        let restored = try #require(own.shortened(to: own.end.addingTimeInterval(-0.25)))
        let context = container.mainContext
        try SleepNightBackup.replace([SleepNightBackup(SleepNightRecord(restored))], in: context)
        try context.save()
        health.failWrites = false
        let active = relaunch ? timer() : session
        if !relaunch { active.reloadHistory(afterReplacement: true) }
        #expect(active.nights == [restored])
        await active.healthSync.flush()
        #expect(defaults.object(forKey: "wake.health.exports.v2") == nil)
        await timer().healthSync.flush()
        #expect(health.sleepWrites.map(\.end) == [own.end])
        #expect(health.sleepDeletes.isEmpty)
    }

    @Test func cloudReplacementDuringAccessCheckCannotChangeTheQueuedStart() async throws {
        let directory = URL.temporaryDirectory.appending(path: suite)
        defer { cleanUp(); try? FileManager.default.removeItem(at: directory) }
        let session = timer(started: true)
        health.sleepAccess = .allowed
        await session.healthSync.enable(.write)
        health.failWrites = true
        session.stop()
        await session.healthSync.flush()
        #expect(session.healthSync.writeFailed)
        let own = try #require(session.nights.first)
        let imported = Night(id: own.id, start: own.start.addingTimeInterval(60), end: own.end,
                             snores: own.snores, timeZoneID: own.timeZoneID)
        let context = container.mainContext
        let cloud = CloudLocalStore(context: context, settings: try AppSettings.current(in: context),
                                    attachments: NoteAttachmentStore(context: context, directory: directory), canProtect: { true })
        var rows = try cloud.read()
        rows["SleepNightRecord/" + own.id.uuidString] = try JSONEncoder().encode(SleepNightBackup(SleepNightRecord(imported)))
        health.failWrites = false
        let gate = Gate()
        health.sleepAccessGate = gate
        defer { gate.open() }
        session.healthSync.schedule()
        await gate.waitUntilEntered()
        try cloud.apply(rows, downloads: [:])
        session.reloadHistory()
        gate.open()
        await session.healthSync.flush()
        #expect(session.nights == [imported])
        #expect(health.sleepWrites.map(\.start) == [own.start])
        #expect(health.sleepDeletes.isEmpty)
    }

    @Test func restoredRecordCancelsAQueuedDeletion() async throws {
        defer { cleanUp() }
        let session = timer(started: true)
        health.sleepAccess = .allowed
        await session.healthSync.enable(.write)
        session.stop()
        await session.healthSync.flush()
        let own = try #require(session.nights.first)
        let restored = try #require(own.shortened(to: own.end.addingTimeInterval(-120)))
        let context = container.mainContext
        let gate = Gate()
        health.sleepAccessGate = gate
        defer { gate.open() }
        session.delete([own], undo: UndoCenter(timersEnabled: { false }, announce: { _ in }))
        await gate.waitUntilEntered()
        try SleepNightBackup.replace([SleepNightBackup(SleepNightRecord(restored))], in: context)
        try context.save()
        session.reloadHistory(afterReplacement: true)
        gate.open()
        await session.healthSync.flush()
        #expect(session.nights == [restored])
        #expect(health.sleepDeletes.isEmpty)
        #expect(health.sleepWrites.map(\.end) == [own.end])
    }

    @Test func localEditOfAnImportedTimeZoneCannotInheritACompletedExport() async throws {
        defer { cleanUp() }
        let session = timer(started: true)
        health.sleepAccess = .allowed
        await session.healthSync.enable(.write)
        session.stop()
        await session.healthSync.flush()
        let own = try #require(session.nights.first)
        let zone = own.timeZoneID == "Europe/Berlin" ? "America/New_York" : "Europe/Berlin"
        let imported = Night(id: own.id, start: own.start, end: own.end, snores: own.snores, timeZoneID: zone)
        let context = container.mainContext
        try SleepNightBackup.replace([SleepNightBackup(SleepNightRecord(imported))], in: context)
        try context.save()
        let active = timer()
        let trim = try #require(active.shorten(imported, to: imported.end.addingTimeInterval(-60)))
        await active.healthSync.flush()
        active.delete([trim.shortened], undo: UndoCenter(timersEnabled: { false }, announce: { _ in }))
        await active.healthSync.flush()
        #expect(health.sleepWrites.map(\.version) == [1])
        #expect(health.sleepDeletes.isEmpty)
    }

    @Test func oldQueueWithoutLocalFingerprintCannotEnrollExistingHistory() async throws {
        defer { cleanUp() }
        let night = Night(start: now.addingTimeInterval(-3600), end: now, snores: nil)
        try SleepHistoryStore(context: container.mainContext).insert([night])
        let legacy: [Any] = [night.id.uuidString, ["version": 1, "action": "save"] as [String: Any]]
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "wake.health.exports.v1")
        defaults.set(true, forKey: "wake.health.write")
        health.sleepAccess = .allowed
        let session = timer()
        await session.healthSync.flush()
        #expect(session.healthSync.writes)
        #expect(defaults.object(forKey: "wake.health.exports.v1") == nil)
        #expect(health.sleepWrites.isEmpty && health.sleepChecks == 0)
    }

    @Test func onlyNewStopsExportAndRetriesReuseIdentityWhileEditsAdvanceTheVersion() async throws {
        defer { cleanUp() }
        let old = Night(start: now.addingTimeInterval(-90000), end: now.addingTimeInterval(-86400), snores: 5)
        defaults.set(try JSONEncoder().encode([old]), forKey: SleepHistoryStore.legacyKey)
        let session = timer(started: true)
        health.sleepAccess = .allowed
        await session.healthSync.enable(.write)
        health.failWrites = true
        session.stop()
        session.stop()
        await session.healthSync.flush()
        #expect(session.healthSync.writeFailed)
        let night = try #require(session.nights.first)
        health.failWrites = false
        let relaunched = timer()
        let sync = relaunched.healthSync
        await sync.flush()
        await sync.flush()
        #expect(health.sleepWrites.map(\.id) == [night.id, night.id])
        #expect(health.sleepWrites.map(\.version) == [1, 1])
        let trim = try #require(relaunched.shorten(night, to: now.addingTimeInterval(-1800)))
        await sync.flush()
        #expect(health.sleepWrites.last?.end == trim.shortened.end)
        relaunched.undoTrim(trim)
        await sync.flush()
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        relaunched.delete([night, old], undo: undo)
        await sync.flush()
        #expect(health.sleepDeletes == [night.id])
        undo.perform()
        await sync.flush()
        #expect(health.sleepWrites.map(\.version) == [1, 1, 2, 3, 5])
        #expect(health.sleepWrites.allSatisfy { $0.id == night.id && $0.start == night.start })
        #expect(health.sleepWrites.last?.end == night.end)
        #expect(health.sleepReads.isEmpty && health.sleepPermissions == [.write])
    }
}
