import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusProfileTransferTests {
    private func profile() -> FocusProfile {
        var value = FocusProfile(name: "Private reading", timer: .init(workMinutes: 45, shortBreakMinutes: 7,
                                                                        longBreakMinutes: 20, rounds: 3))
        value.sources = [.github, .jira, .local]
        value.projectKeys = ["gitHubRepository:synthetic/project", "jira:board"]
        value.labels = ["Review", "Draft", "Überblick"]
        value.defaultLoad = .medium
        return value
    }

    @Test func undoOfFirstImportRestoresMissingIndexAndLegacyEmptyIndexRemainsExplicit() throws {
        let support = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let store = FocusProfileStore.deviceStore(in: support)
        #expect(try store.portableCatalog() == nil)
        let undo = try #require(try store.replaceCatalog(.init(profiles: [profile()])))
        try undo()
        #expect(try store.portableCatalog() == nil)
        #expect(try FocusProfileStore.deviceStore(in: support).portableCatalog() == nil)

        let data = Data(#"{"catalog":{"profiles":[]}}"#.utf8)
        try data.write(to: support.appending(path: "FocusProfiles.json"))
        let legacy = FocusProfileStore.deviceStore(in: support)
        #expect(try legacy.portableCatalog() == FocusProfileCatalog())
        #expect(legacy.matchesCheckpoint(generation: nil))
    }

    @Test func deviceIndexMigratesOnceAndKeepsLocalSelectionsOutOfThePortableCatalog() throws {
        let support = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let old = support.appending(path: "FocusProfiles.json")
        let key = UUID()
        let profile = try FocusProfileStore(file: old).save(profile(), selectionID: key)
        let migrated = FocusProfileStore.deviceStore(in: support)
        #expect(!migrated.unreadable && !FileManager.default.fileExists(atPath: old.path))
        #expect(migrated.selectionID(for: profile) == key)
        try migrated.save(FocusProfile(name: "New"), selectionID: nil)
        let reopened = FocusProfileStore.deviceStore(in: support)
        #expect(reopened.catalog == migrated.catalog && reopened.selectionID(for: profile) == key)
        #if canImport(Darwin)
        let folder = support.appending(path: "FocusProfiles")
        #expect(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #endif
    }

    @Test func stableRowsOnlyContainPortablePropertiesAndRejectInjectedFields() throws {
        let local = FocusProfileStore()
        let key = UUID()
        let original = try local.save(profile(), selectionID: key)
        var reordered = original
        reordered.labels = Set(original.labels.reversed())
        reordered.sources = Set(original.sources.reversed())
        reordered.projectKeys = Set(original.projectKeys.reversed())
        let rows = try FocusProfileCloud.rows(for: #require(try local.portableCatalog()))
        #expect(try FocusProfileCloud.rows(for: .init(profiles: [reordered])) == rows)
        let name = "FocusProfile/" + original.id.uuidString
        let data = try #require(rows[name])
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["id", "name", "timer", "defaultLoad", "sources", "labels", "projectKeys"])
        #expect(!String(decoding: data, as: UTF8.self).contains(key.uuidString))
        let remote = FocusProfileStore()
        try remote.replaceCatalog(FocusProfileCloud.catalog(in: rows))
        #expect(remote.catalog == local.catalog && remote.selectionID(for: original) == nil)

        for field in ["selectionID", "applicationTokens", "accessToken", "profileJSON"] {
            var modified = object
            modified[field] = key.uuidString
            let injected = try JSONSerialization.data(withJSONObject: modified, options: .sortedKeys)
            #expect(throws: CloudFailure.invalidData) { try FocusProfileCloud.catalog(in: [name: injected]) }
        }
        object["name"] = "  "
        let empty = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        for malformed in [[name: empty], ["FocusProfile/" + UUID().uuidString: data], ["FocusProfile": data],
                          ["FocusProfileRun/session": data], ["FocusShield/selection": data]] {
            #expect(throws: CloudFailure.invalidData) { try FocusProfileCloud.catalog(in: malformed) }
        }
    }

    @Test func replacementDetachesOnlyAffectedChoicesAndUndoRestoresTheEntireDeviceIndex() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let library = FocusProfileStore(file: file)
        var changes = 0
        library.catalogDidChange = { changes += 1 }
        var edited = try library.save(profile(), selectionID: UUID())
        let retainedID = UUID()
        let retained = try library.save(FocusProfile(name: "Unchanged"), selectionID: retainedID)
        let removedID = UUID()
        let removed = try library.save(FocusProfile(name: "Removed"), selectionID: removedID)
        let editedID = UUID()
        try library.save(edited, selectionID: editedID)
        #expect(changes == 3)
        let before = library.catalog
        edited.timer.workMinutes = 90
        let added = FocusProfile(name: "Added")
        let rows = try FocusProfileCloud.rows(for: .init(profiles: [added, retained, edited]))
        let catalog = try FocusProfileCloud.catalog(in: rows, keepingOrderOf: before)
        #expect(catalog.profiles == [edited, retained, added])
        let undo = try #require(try library.replaceCatalog(catalog))
        #expect(library.selectionID(for: edited) == nil && library.selectionID(for: added) == nil)
        #expect(library.selectionID(for: removed) == nil && library.selectionID(for: retained) == retainedID)
        try undo()
        let reopened = FocusProfileStore(file: file)
        #expect(reopened.catalog == before && changes == 5)
        #expect(reopened.selectionID(for: before.profiles[0]) == editedID)
        #expect(reopened.selectionID(for: removed) == removedID && reopened.selectionID(for: retained) == retainedID)
    }

    @Test func legacySnapshotPreservesProfilesButCurrentEmptySnapshotDeletesThem() throws {
        let item = profile()
        let rows = try FocusProfileCloud.rows(for: .init(profiles: [item]))
        let local = rows.merging(["settings/other": Data([1])]) { a, _ in a }
        let baseline = local.mapValues(CloudSnapshot.digest)
        for version in [1, 2, FocusProfileCloud.snapshotVersion] {
            var remote = CloudSnapshot(version: version, rows: ["settings/other": Data([2])])
            if version == FocusProfileCloud.snapshotVersion { remote.focusProfilesVersion = FocusProfileCloud.catalogVersion }
            let hashes = FocusProfileCloud.baseline(baseline, for: remote)
            guard case .merged(let merged) = CloudMerge.merge(local: local, remote: remote.rows, baseline: hashes, defaults: [:]) else {
                Issue.record("A legacy snapshot must not cause a conflict")
                return
            }
            #expect(merged["settings/other"] == Data([2]))
            let result = try FocusProfileCloud.catalog(in: merged)
            #expect(result.profiles == (version < FocusProfileCloud.snapshotVersion ? [item] : []))
        }
    }

    @Test func profileSnapshotRequiresAnExplicitSupportedCatalogVersionEvenAfterTheLastDeletion() throws {
        let version = FocusProfileCloud.snapshotVersion
        var snapshot = CloudSnapshot(version: version, rows: ["settings/other": Data([1])])
        let encoder = PropertyListEncoder()
        #expect(throws: CloudFailure.invalidData) { try CloudSnapshot.decode(encoder.encode(snapshot)) }
        snapshot.focusProfilesVersion = FocusProfileCloud.catalogVersion
        #expect(try CloudSnapshot.decode(encoder.encode(snapshot)) == snapshot)
        snapshot.focusProfilesVersion = 999
        #expect(throws: CloudFailure.newerVersion) { try CloudSnapshot.decode(encoder.encode(snapshot)) }
        let unmarked = CloudSnapshot(rows: try FocusProfileCloud.rows(for: .init(profiles: [profile()])))
        #expect(throws: CloudFailure.invalidData) { try CloudSnapshot.decode(encoder.encode(unmarked)) }
    }

    @Test func conflictReviewRedactsNamesAndRejectsAnOutdatedDeletionChoice() throws {
        var edited = profile()
        let base = try FocusProfileCloud.rows(for: .init(profiles: [edited])).mapValues(CloudSnapshot.digest)
        edited.name = "Private draft"
        let local = try FocusProfileCloud.rows(for: .init(profiles: [edited]))
        let other = FocusProfile(name: "Independent")
        let remote = try FocusProfileCloud.rows(for: .init(profiles: [other]))
        guard case .needsReview(let review) = CloudMerge.merge(local: local, remote: remote, baseline: base, defaults: [:]) else {
            Issue.record("Editing and deleting one profile requires review")
            return
        }
        let item = try #require(review.items.first)
        #expect(item.title == item.category && !item.title.contains(edited.name))
        #expect(item.localState == .modified && item.remoteState == .deleted)
        edited.labels.insert("Later")
        let latest = try FocusProfileCloud.rows(for: .init(profiles: [edited]))
        let choice = CloudResolution(review: review, choice: .remote)
        guard case .needsReview(let updated) = CloudMerge.merge(local: latest, remote: remote, baseline: base,
                                                                defaults: [:], resolution: choice) else {
            Issue.record("An old review must not delete a newer edit")
            return
        }
        #expect(!updated.matches(review))
        let keep = CloudResolution(review: updated, choice: .local)
        guard case .merged(let result) = CloudMerge.merge(local: latest, remote: remote, baseline: base,
                                                          defaults: [:], resolution: keep) else {
            Issue.record("The current review should resolve this conflict")
            return
        }
        let profiles = try FocusProfileCloud.catalog(in: result).profiles
        #expect(profiles.count == 2 && profiles.contains(edited) && profiles.contains(other))
    }
}
