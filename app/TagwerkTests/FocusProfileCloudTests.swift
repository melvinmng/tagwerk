import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusProfileCloudTests {
    @Test func profileOnlyChangesSyncAcrossDevicesWithoutSelectionsOrActiveSessions() async throws {
        let database = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(database)
        let second = try CloudSyncTests.Device(database)
        defer { first.cleanUp(); second.cleanUp() }
        first.sync.observe(first.context)
        second.sync.observe(second.context)
        let source = first.store.focusProfiles
        let target = second.store.focusProfiles
        let firstKey = UUID()
        var profile = try source.save(FocusProfile(name: "Read"), selectionID: firstKey)
        let running = FocusSessionRecord(taskKey: nil, blockEventID: nil, title: "Active",
                                         state: .init(start: testNow(), settings: profile.timer),
                                         profile: .init(name: "Running", load: .low, selectionID: firstKey))
        first.context.insert(running)
        try first.context.save()
        await first.sync.sync()
        let snapshot = try #require(database.snapshot)
        #expect(snapshot.version == FocusProfileCloud.snapshotVersion)
        #expect(snapshot.rows["FocusSessionRecord/" + running.id.uuidString] == nil)
        #expect(!snapshot.rows.values.contains { String(decoding: $0, as: UTF8.self).contains(firstKey.uuidString) })
        await second.sync.sync()
        #expect(target.catalog == source.catalog && target.selectionID(for: profile) == nil)
        #expect(FocusStore(context: second.context).openSessions().isEmpty)
        let secondKey = UUID()
        try target.save(profile, selectionID: secondKey)
        let writes = database.writes
        await second.sync.sync()
        #expect(database.writes == writes && source.selectionID(for: profile) == firstKey)
        let other = try source.save(FocusProfile(name: "Write"), selectionID: UUID())
        await first.sync.sync()
        await second.sync.sync()
        #expect(target.selectionID(for: profile) == secondKey && target.selectionID(for: other) == nil)
        profile.timer.workMinutes = 75
        try source.save(profile, selectionID: firstKey)
        var changed = other
        changed.labels = ["Draft"]
        try target.save(changed, selectionID: nil)
        await first.sync.sync()
        await second.sync.sync()
        await first.sync.sync()
        #expect(first.sync.failure == nil && second.sync.failure == nil)
        #expect(source.catalog.profiles == [profile, changed] && target.catalog == source.catalog)
        #expect(target.selectionID(for: profile) == nil && source.selectionID(for: changed) == nil)
        #expect(source.selectionID(for: profile) == firstKey)
        try target.replaceCatalog(.init())
        await second.sync.sync()
        await first.sync.sync()
        #expect(source.catalog.profiles.isEmpty && database.snapshot?.version == FocusProfileCloud.snapshotVersion)
        #expect(running.isRunning && running.profile?.selectionID == firstKey && running.state.settings.workMinutes == 25)
    }

    @Test func competingEditsNeedReviewAndADeletedProfileNeverReclaimsLocalApps() async throws {
        let database = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(database)
        let second = try CloudSyncTests.Device(database)
        defer { first.cleanUp(); second.cleanUp() }
        let source = first.store.focusProfiles
        let target = second.store.focusProfiles
        var left = try source.save(FocusProfile(name: "Original"), selectionID: nil)
        await first.sync.sync()
        await second.sync.sync()
        var right = left
        left.name = "Confidential"
        right.defaultLoad = .medium
        let key = UUID()
        try source.save(left, selectionID: nil)
        try target.save(right, selectionID: key)
        await first.sync.sync()
        await second.sync.sync()
        let review = try #require(second.sync.review)
        #expect(review.items.map(\.title) == [String(localized: "Fokusprofil")])
        #expect(target.selectionID(for: right) == key)
        await second.sync.sync(resolution: .init(review: review, choice: .remote))
        #expect(target.catalog == source.catalog && target.selectionID(for: left) == nil)
        try target.save(left, selectionID: key)
        try source.replaceCatalog(.init())
        await first.sync.sync()
        await second.sync.sync()
        #expect(target.catalog.profiles.isEmpty)
        try source.save(left, selectionID: nil)
        await first.sync.sync()
        await second.sync.sync()
        #expect(target.catalog == source.catalog && target.selectionID(for: left) == nil)
    }

    @Test func malformedProfileAndSessionCollisionStopPublicationBeforeAnyImport() async throws {
        let database = CloudSyncTests.Database()
        let device = try CloudSyncTests.Device(database)
        defer { device.cleanUp() }
        let profiles = device.store.focusProfiles
        let original = try profiles.save(FocusProfile(name: "Keep"), selectionID: UUID())
        let active = FocusSessionRecord(taskKey: nil, blockEventID: nil, title: "Active",
                                        state: .init(start: testNow(), settings: original.timer))
        device.context.insert(active)
        try device.context.save()
        await device.sync.sync()
        let clean = try #require(database.snapshot)
        let writes = database.writes
        device.settings.bufferMinutes = 17
        database.snapshot?.rows["FocusProfile/" + original.id.uuidString] = Data([0, 1])
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && database.writes == writes)
        database.snapshot = clean
        var collision = FocusSessionBackup(active)
        collision.outcomeRaw = FocusOutcome.completed.rawValue
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        database.snapshot?.rows["FocusSessionRecord/" + active.id.uuidString] = try encoder.encode(collision)
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && database.writes == writes)
        #expect(active.isRunning && profiles.catalog.profiles == [original])
    }

    @Test func staleReadCannotOverwriteANewerProfileAndStorageFailureRollsBackPreferences() throws {
        let device = try CloudSyncTests.Device(.init())
        defer { device.cleanUp() }
        let file = device.directory.appending(path: "profiles.json")
        let profiles = FocusProfileStore(file: file)
        let store = CloudLocalStore(context: device.context, settings: device.settings, attachments: device.files,
                                    focusProfiles: profiles, canProtect: { true })
        let original = try profiles.save(FocusProfile(name: "Before"), selectionID: UUID())
        var incoming = try store.read()
        let row = "FocusProfile/" + original.id.uuidString
        incoming[row] = nil
        var newer = original
        newer.name = "After"
        let key = UUID()
        try profiles.save(newer, selectionID: key)
        #expect(throws: CloudFailure.changed) { try store.apply(incoming, downloads: [:]) }
        #expect(profiles.selectionID(for: newer) == key)
        let oldMinutes = device.settings.bufferMinutes
        device.settings.bufferMinutes = oldMinutes + 1
        incoming = try store.read()
        incoming[row] = nil
        device.settings.bufferMinutes = oldMinutes
        _ = try store.read()
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        #expect(throws: (any Error).self) { try store.apply(incoming, downloads: [:]) }
        #expect(profiles.selectionID(for: newer) == key && device.settings.bufferMinutes == oldMinutes)
        let damaged = CloudLocalStore(context: device.context, settings: device.settings, attachments: device.files,
                                      focusProfiles: FocusProfileStore(file: file), canProtect: { true })
        #expect(throws: CloudFailure.invalidData) { try damaged.read() }
    }
}
