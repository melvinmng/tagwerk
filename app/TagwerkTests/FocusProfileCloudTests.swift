import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusProfileCloudTests {
    /// Reopen the device files while retaining the same SwiftData store and checkpoint.
    private func launch(_ device: CloudSyncTests.Device, _ database: CloudSyncTests.Database,
                        freshInstall: Bool = false) throws -> (profiles: FocusProfileStore, sync: CloudSync) {
        let profiles = FocusProfileStore.deviceStore(in: device.directory)
        let store = CloudLocalStore(context: device.context, settings: device.settings, attachments: device.files,
                                    focusProfiles: profiles, canProtect: { true })
        let defaults = try #require(UserDefaults(suiteName: device.suite))
        let sync = CloudSync(local: store, database: database, defaults: defaults,
                             checkpointURL: device.directory.appending(path: "checkpoint"), freshInstall: freshInstall)
        return (profiles, sync)
    }

    @Test(arguments: [false, true])
    func missingIndexRecoversProfilesButAnExplicitDeletionSurvivesRelaunch(legacy: Bool) async throws {
        let database = CloudSyncTests.Database()
        let device = try CloudSyncTests.Device(database)
        defer { device.cleanUp() }
        let profile = FocusProfile(name: "Read")
        let selection = UUID()
        if legacy {
            struct LegacyIndex: Encodable {
                let catalog: FocusProfileCatalog
                let selections: [UUID: UUID]
            }
            let old = LegacyIndex(catalog: .init(profiles: [profile]), selections: [profile.id: selection])
            try FileManager.default.createDirectory(at: device.directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(old).write(to: device.directory.appending(path: "FocusProfiles.json"))
        }
        let original = try launch(device, database, freshInstall: true)
        if !legacy { try original.profiles.save(profile, selectionID: selection) }
        #expect(original.profiles.selectionID(for: profile) == selection)
        try original.profiles.select(.focusFilter(profile.id))
        await original.sync.sync()
        let snapshot = try #require(database.snapshot)
        #expect(try FocusProfileCloud.catalog(in: snapshot.rows).profiles == [profile])
        let writes = database.writes
        try FileManager.default.removeItem(at: device.directory.appending(path: "FocusProfiles/index.json"))

        let restored = try launch(device, database)
        #expect(restored.sync.lastSync != nil)
        #expect(try restored.profiles.portableCatalog() == nil)
        await restored.sync.sync()
        #expect(restored.sync.failure == nil && database.writes == writes && database.snapshot == snapshot)
        #expect(restored.profiles.catalog.profiles == [profile])
        #expect(restored.profiles.selectionID(for: profile) == nil)
        #expect(restored.profiles.preferred == nil && !restored.profiles.usesFocusFilter)

        let reopened = try launch(device, database)
        try #require(reopened.profiles.catalog.profiles == [profile])
        try FocusShieldController().deleteProfile(profile, from: reopened.profiles)
        let deleted = try launch(device, database)
        #expect(try deleted.profiles.portableCatalog() == FocusProfileCatalog())
        await deleted.sync.sync()
        let empty = try #require(database.snapshot)
        #expect(deleted.sync.failure == nil && database.writes == writes + 1)
        #expect(try FocusProfileCloud.catalog(in: empty.rows).profiles.isEmpty)
    }

    @Test func newIndexBeforeReconnectPreservesCloudProfilesAndUnrelatedDeletions() async throws {
        let database = CloudSyncTests.Database()
        let device = try CloudSyncTests.Device(database)
        defer { device.cleanUp() }
        let original = try launch(device, database, freshInstall: true)
        let task = LocalTask(title: "Remove")
        device.context.insert(task)
        let remote = try original.profiles.save(FocusProfile(name: "Read"), selectionID: UUID())
        await original.sync.sync()
        let snapshot = try #require(database.snapshot)
        let taskKey = "LocalTask/" + task.id.uuidString
        try #require(snapshot.rows[taskKey] != nil)
        try FileManager.default.removeItem(at: device.directory.appending(path: "FocusProfiles/index.json"))
        device.context.delete(task)
        try device.context.save()
        let offline = FocusProfileStore.deviceStore(in: device.directory)
        let selection = UUID()
        let local = try offline.save(FocusProfile(name: "Study"), selectionID: selection)
        try offline.select(.manual(local.id))

        let restarted = try launch(device, database)
        await restarted.sync.sync()
        let merged = try #require(database.snapshot)
        #expect(restarted.sync.failure == nil && merged.rows[taskKey] == nil)
        #expect(restarted.profiles.catalog.profiles == [local, remote])
        #expect(try FocusProfileCloud.catalog(in: merged.rows, keepingOrderOf: restarted.profiles.catalog) == restarted.profiles.catalog)
        #expect(restarted.profiles.preferred == local && restarted.profiles.selectionID(for: local) == selection)
        #expect(restarted.profiles.selectionID(for: remote) == nil)
    }

    @Test func unrelatedFirstImportDoesNotCreateAnEmptyProfileIndex() async throws {
        let database = CloudSyncTests.Database()
        let source = try CloudSyncTests.Device(database)
        let target = try CloudSyncTests.Device(database)
        defer { source.cleanUp(); target.cleanUp() }
        source.context.insert(LocalTask(title: "Read"))
        await source.sync.sync()
        let fresh = try launch(target, database, freshInstall: true)
        await fresh.sync.sync()
        #expect(fresh.sync.failure == nil)
        #expect(try target.context.fetchCount(FetchDescriptor<LocalTask>()) == 1)
        #expect(try fresh.profiles.portableCatalog() == nil)
        #expect(!FileManager.default.fileExists(atPath: target.directory.appending(path: "FocusProfiles/index.json").path))
    }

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
