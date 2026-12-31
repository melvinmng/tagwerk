import Foundation
import SwiftData
import Testing
@testable import Tagwerk

private enum PreSleepSchema: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] { ModelContainerFactory.preSleepModelTypes }
}

@MainActor
struct SleepPersistenceTests {
    private let suite: String
    private let defaults: UserDefaults
    private let start = Date(timeIntervalSinceReferenceDate: 82_800.125)

    init() throws {
        let suite = UUID().uuidString
        self.suite = suite
        defaults = try #require(UserDefaults(suiteName: suite))
    }

    private func cleanUp() { defaults.removePersistentDomain(forName: suite) }

    @Test func previousVersionedStoreUpgradesMigratesAndReopensWithoutReplayingDeletedNights() throws {
        let directory = URL.temporaryDirectory.appending(path: suite)
        defer { cleanUp(); try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "old.store")
        try autoreleasepool {
            let schema = Schema(versionedSchema: PreSleepSchema.self)
            #expect(!schema.entities.contains { $0.name == "SleepNightRecord" })
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let old = try ModelContainer(for: schema, configurations: config)
            old.mainContext.insert(LocalTask(title: "Migration sample"))
            let settings = try AppSettings.current(in: old.mainContext)
            settings.bufferMinutes = 23
            try old.mainContext.save()
        }

        let data = Data("""
        [
          {"id":"00000000-0000-0000-0000-000000000001","start":82800.125,"end":115200.5,"snores":7},
          {"id":"00000000-0000-0000-0000-000000000002","start":100,"end":200},
          {"id":"00000000-0000-0000-0000-000000000001","start":82800.125,"end":115200.5,"snores":7}
        ]
        """.utf8)
        let expected = Array(try JSONDecoder().decode([Night].self, from: data).prefix(2))
        defaults.set(data, forKey: "wake.nights")
        try autoreleasepool {
            let upgraded = try ModelContainerFactory.make(url: url)
            let history = SleepHistoryStore(context: upgraded.mainContext)
            let session = SleepSession(history: history, defaults: defaults)
            #expect(!session.historyError)
            #expect(session.nights == expected)
            #expect(session.nights.first?.timeZoneID == nil)
            #expect(defaults.object(forKey: "wake.nights") == nil)
            // Simulate process termination after the save but before clearing defaults.
            defaults.set(data, forKey: "wake.nights")
        }
        try autoreleasepool {
            let reopened = try ModelContainerFactory.make(url: url)
            let history = SleepHistoryStore(context: reopened.mainContext)
            try history.migrate(defaults: defaults)
            #expect(try history.nights() == expected)
            try history.remove([expected[0]])
        }
        try autoreleasepool {
            let reopened = try ModelContainerFactory.make(url: url)
            let context = reopened.mainContext
            let session = SleepSession(history: SleepHistoryStore(context: context), defaults: defaults)
            #expect(session.nights == [expected[1]])
            #expect(try context.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Migration sample"])
            #expect(try AppSettings.current(in: context).bufferMinutes == 23)
        }
    }

    @Test func corruptMalformedOrConflictingLegacyDataIsNeverRewrittenOrPartiallyImported() throws {
        defer { cleanUp() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        let first = Night(start: start, end: start.addingTimeInterval(10), snores: nil)
        let second = Night(start: start, end: first.end, snores: 0)
        let conflict = Night(id: first.id, start: start, end: first.end, snores: 8)
        let invalid = Night(start: first.end, end: start, snores: nil)
        let encoder = JSONEncoder()
        let foreign = Data(#"[{"id":"00000000-0000-0000-0000-000000000003","start":100,"end":200,"source":"healthKit"}]"#.utf8)
        let cases: [Any] = ["wrong type", Data("[{".utf8), foreign, try encoder.encode([second, invalid]),
                            try encoder.encode([second, first, conflict])]
        for value in cases {
            defaults.set(value, forKey: "wake.nights")
            let session = SleepSession(history: history, defaults: defaults)
            #expect(session.historyError)
            #expect(throws: SleepHistoryStore.Failure.pendingMigration) { try session.requireCompleteHistory() }
            #expect(try history.nights().isEmpty)
            if let data = value as? Data { #expect(defaults.data(forKey: "wake.nights") == data) }
            else { #expect(defaults.string(forKey: "wake.nights") == "wrong type") }
        }
        try history.insert([first])
        let data = try encoder.encode([second, conflict])
        defaults.set(data, forKey: "wake.nights")
        #expect(throws: SleepHistoryStore.Failure.conflictingID) { try history.migrate(defaults: defaults) }
        #expect(try history.nights() == [first])
        #expect(defaults.data(forKey: "wake.nights") == data)
    }

    @Test func saveFailureRollsBackOnlySleepAndRetryPreservesBothDistinctRecordings() throws {
        defer { cleanUp() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let first = Night(start: start, end: start.addingTimeInterval(3600), snores: 0)
        let second = Night(start: first.start, end: first.end, snores: nil)
        let data = try JSONEncoder().encode([first, second])
        defaults.set(data, forKey: "wake.nights")
        context.insert(LocalTask(title: "Unrelated pending task"))
        let failing = SleepHistoryStore(context: context, save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        let session = SleepSession(history: failing, defaults: defaults)
        #expect(session.historyError)
        #expect(defaults.data(forKey: "wake.nights") == data)
        #expect(try failing.nights().isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<LocalTask>()) == 1)
        let retry = SleepSession(history: SleepHistoryStore(context: context), defaults: defaults)
        #expect(!retry.historyError)
        #expect(Set(retry.nights.map(\.id)) == Set([first.id, second.id]))
        #expect(retry.nights.contains(first) && retry.nights.contains(second))
        #expect(defaults.object(forKey: "wake.nights") == nil)
    }

    @Test func failedStopRetriesWithExactEndAndIDAndBlocksIncompleteArchives() throws {
        defer { cleanUp() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let end = start.addingTimeInterval(30)
        defaults.set(start, forKey: "wake.sleepStart")
        let failing = SleepHistoryStore(context: context, save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        let session = SleepSession(history: failing, defaults: defaults, now: { end })
        session.stop()
        session.stop()
        #expect(session.start == nil && session.historyError)
        #expect(try failing.nights().isEmpty)
        #expect(throws: SleepHistoryStore.Failure.pendingMigration) { try session.requireCompleteHistory() }
        let pending = try #require(defaults.data(forKey: "wake.pendingNight"))
        let original = try JSONDecoder().decode(Night.self, from: pending)
        #expect(original.end == end)
        let retry = SleepSession(history: SleepHistoryStore(context: context), defaults: defaults)
        try retry.requireCompleteHistory()
        #expect(retry.start == nil && retry.nights == [original])
        #expect(defaults.object(forKey: "wake.pendingNight") == nil)
    }

    @Test func trimDeleteAndUndoUseIdentityAndNeverOverwriteLaterChanges() throws {
        defer { cleanUp() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        let original = Night(start: start, end: start.addingTimeInterval(3600), snores: 8, timeZoneID: "Europe/Berlin")
        let later = Night(start: original.end, end: original.end.addingTimeInterval(3600), snores: nil)
        try history.insert([original])
        let session = SleepSession(history: history, defaults: defaults)
        let first = try #require(session.shorten(original, to: start.addingTimeInterval(1800)))
        try history.insert([later])
        session.reloadHistory()
        session.undoTrim(first)
        #expect(try history.nights() == [later, original])
        let next = try #require(session.shorten(original, to: start.addingTimeInterval(600)))
        let last = try #require(session.shorten(next.shortened, to: start.addingTimeInterval(300)))
        session.undoTrim(next)
        #expect(try history.nights() == [later, last.shortened])
        #expect(last.shortened.snores == 8 && last.shortened.timeZoneID == original.timeZoneID)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        session.delete([last.shortened, later], undo: undo)
        #expect(try history.nights().isEmpty)
        undo.perform()
        #expect(try history.nights() == [later, last.shortened])
        session.delete([later], undo: undo)
        session.reloadHistory(afterReplacement: true)
        undo.perform()
        #expect(try history.nights() == [last.shortened])
        let failing = SleepHistoryStore(context: container.mainContext, save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        let failed = SleepSession(history: failing, defaults: defaults)
        failed.delete([last.shortened], undo: undo)
        #expect(failed.historyError && undo.notice == nil)
        #expect(failed.nights == [last.shortened])
        #expect(try history.nights() == failed.nights)
    }

    @Test func wakeIntervalsUseAbsoluteInstantsAcrossTimeZonesAndBothClockChanges() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
            let midnight = try #require(berlin.date(from: DateComponents(year: 2026, month: month, day: day)))
            let tomorrow = try #require(berlin.date(byAdding: .day, value: 1, to: midnight))
            let morning = try #require(berlin.date(bySettingHour: 7, minute: 0, second: 0, of: midnight))
            let boundary = Night(start: midnight.addingTimeInterval(-3600), end: midnight, snores: 0)
            let night = Night(start: boundary.start, end: morning, snores: nil, timeZoneID: berlin.timeZone.identifier)
            let next = Night(start: morning, end: tomorrow, snores: nil)
            try history.insert([boundary, next, night])
            #expect(tomorrow.timeIntervalSince(midnight) == Double(hours * 3600))
            #expect(night.duration == Double((hours - 16) * 3600))
            #expect(try history.nights(endingIn: midnight..<tomorrow) == [night, boundary])
            var pacific = berlin
            pacific.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
            let localDay = try #require(pacific.dateInterval(of: .day, for: morning))
            #expect(try history.nights(endingIn: localDay.start..<localDay.end) == [night, boundary])
            #expect(try history.nights(endingIn: tomorrow..<tomorrow.addingTimeInterval(1)) == [next])
        }
    }
}
