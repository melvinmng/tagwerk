import Foundation
import SwiftData
import Testing
@testable import Tagwerk

@MainActor
struct LearningVersionTests {
    private func roundTrip(_ value: CloudSnapshot) throws -> CloudSnapshot {
        try CloudSnapshot.decode(PropertyListEncoder().encode(value))
    }

    @Test func learningFenceDominatesOtherCatalogsAndCannotBeStripped() throws {
        let deck = "RecallDeckRecord/" + UUID().uuidString
        let rows = [deck: Data(#"{"version":2}"#.utf8), CounterCloud.prefix + "sample": Data()]
        var head = CloudSnapshot.forSync(rows: rows, tracksPlaybooks: true, tracksProfiles: true)
        #expect(head.version == 7)
        #expect(head.learningVersion == 1)
        #expect(try roundTrip(head) == head)
        head.learningVersion = 2
        #expect(throws: CloudFailure.newerVersion) { try roundTrip(head) }
        head.learningVersion = nil
        #expect(throws: CloudFailure.newerVersion) { try roundTrip(head) }
        head.version = 6
        #expect(throws: CloudFailure.newerVersion) { try roundTrip(head) }
        head.version = 8
        #expect(throws: CloudFailure.newerVersion) { try roundTrip(head) }
    }

    @Test func legacyEnvelopesStillDecode() throws {
        let marker = ["setting": Data()]
        let rows: [CloudRows] = [
            marker, ["RecallDeckRecord/deck": Data(#"{"version":1}"#.utf8)],
            [StudyGoalBackup.modelName + "/goal": Data(#"{"version":1}"#.utf8)],
            marker, [DecisionBackup.modelName + "/entry": Data()], [CounterCloud.prefix + "entry": Data()]
        ]
        for (index, values) in rows.enumerated() {
            let head = CloudSnapshot.forSync(rows: values, tracksPlaybooks: false, tracksProfiles: index == 3)
            #expect(head.version == index + 1)
            #expect(head.learningVersion == nil)
            #expect(try roundTrip(head) == head)
        }
    }

    @Test func offlineWriterCannotDowngradeAnAdoptedEmptyCatalog() async throws {
        let db = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(db)
        let second = try CloudSyncTests.Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        first.settings.bufferMinutes = 23
        await first.sync.sync()
        await second.sync.sync()
        let legacy = try #require(db.snapshot)
        db.offline = true
        second.settings.bufferMinutes = 27
        await second.sync.sync()
        #expect(second.sync.failure == .unavailable)
        db.offline = false
        let adopted = CloudSnapshot.forSync(rows: legacy.rows, tracksPlaybooks: false,
                                            tracksProfiles: false, tracksLearning: true)
        db.snapshot = adopted
        let attempts = db.publishAttempts
        db.readerCeiling = 6
        await second.sync.sync()
        #expect(second.sync.failure == .newerVersion)
        #expect(db.publishAttempts == attempts)
        #expect(second.settings.bufferMinutes == 27)
        db.readerCeiling = nil
        await second.sync.sync()
        await first.sync.sync()
        #expect(second.sync.failure == nil && first.sync.failure == nil)
        #expect(db.snapshot?.version == 7 && db.snapshot?.learningVersion == 1)
        #expect(first.settings.bufferMinutes == 27)
        let writes = db.writes
        db.snapshot = legacy
        await first.sync.sync()
        #expect(first.sync.failure == .newerVersion)
        #expect(db.writes == writes)
        #expect(first.settings.bufferMinutes == 27)
    }
}
