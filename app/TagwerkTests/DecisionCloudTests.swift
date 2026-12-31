import Foundation
import SwiftData
import Testing
@testable import Tagwerk

@MainActor
struct DecisionCloudTests {
    private func store(_ device: CloudSyncTests.Device) -> DecisionStore {
        let store = DecisionStore(container: device.container, lock: device.decisionLock)
        store.onChange = { [weak sync = device.sync] in sync?.decisionsDidChange() }
        return store
    }

    @Test func syncedOptOutDoesNotRenewLocalRemindersOnReactivation() async throws {
        let db = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(db)
        let second = try CloudSyncTests.Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        first.settings.decisionsModuleEnabled = true
        await first.sync.sync()
        await second.sync.sync()
        #expect(second.settings.decisionsModuleEnabled)
        second.settings.decisionReviewNotifications = true
        try second.context.save()
        for enabled in [false, true] {
            first.settings.decisionsModuleEnabled = enabled
            try first.context.save()
            await first.sync.sync()
            await second.sync.sync()
            #expect(first.sync.failure == nil && second.sync.failure == nil)
            #expect(second.settings.decisionsModuleEnabled == enabled)
            #expect(!second.settings.decisionReviewNotifications)
        }
    }

    @Test func lockedSyncUsesTheSharedSnapshotAndInvalidatesShortContextWritesImmediately() async throws {
        let db = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(db)
        let second = try CloudSyncTests.Device(db)
        defer { first.sync.setEnabled(false); second.sync.setEnabled(false); first.cleanUp(); second.cleanUp() }
        let a = store(first)
        let b = store(second)
        first.sync.observe(first.context)
        second.sync.observe(second.context)
        first.settings.decisionsModuleEnabled = true
        let recall = RecallStore(context: first.context)
        try recall.createDeck(name: "Synthetic")
        await first.sync.sync()
        #expect(db.snapshot?.version == 2)

        let original = DecisionTransferTests.card(project: .remindersList("local-only"))
        try a.create(original)
        #expect(first.store.hasPendingLocalChanges)
        first.settings.decisionLockEnabled = true
        await first.sync.sync()
        let snapshot = try #require(db.snapshot)
        #expect(snapshot.version == 3)
        #expect(snapshot.rows["settings/decisionLockEnabled"] == nil)
        #expect(snapshot.rows[DecisionCloud.preference] == Data("true".utf8))
        #expect(snapshot.rows.values.allSatisfy { !String(decoding: $0, as: UTF8.self).contains("local-only") })
        #expect(!first.decisionLock.canRead)
        await second.sync.sync()
        #expect(second.sync.failure == nil && second.settings.decisionsModuleEnabled)
        #expect(second.decisionLock.enabled && !second.decisionLock.canRead)
        #expect(throws: DecisionStoreError.unavailable) { try b.cards() }
        #expect(await second.decisionLock.authenticate())
        let portable = original.replacingProject(nil)
        #expect(try b.cards() == [portable])
        let review = DecisionTransferTests.review(true)
        try b.complete(portable, with: review)
        await second.sync.sync()
        await first.sync.sync()
        #expect(!first.decisionLock.canRead)
        #expect(await first.decisionLock.authenticate())
        var completed = original
        completed.review = review
        #expect(try !a.isCurrent(original))
        #expect(try a.cards() == [completed])
        #expect(try a.pendingReviews().isEmpty)
        try a.delete(completed)
        await first.sync.sync()
        await second.sync.sync()
        #expect(db.snapshot?.version == 2)
        #expect(!second.decisionLock.canRead && second.settings.decisionLockEnabled)
        #expect(await second.decisionLock.authenticate())
        #expect(try b.cards().isEmpty)
        first.settings.decisionsModuleEnabled = false
        await first.sync.sync()
        await second.sync.sync()
        #expect(!second.settings.decisionsModuleEnabled && second.settings.decisionLockEnabled)
        #expect(first.sync.failure == nil && second.sync.failure == nil)
    }

    @Test func conflictingReviewsAndDeletionNeedNewChoicesWithoutExposingEitherReview() async throws {
        let db = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(db)
        let second = try CloudSyncTests.Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let a = store(first)
        let b = store(second)
        first.settings.decisionsModuleEnabled = true
        let original = DecisionTransferTests.card()
        try a.create(original)
        await first.sync.sync()
        await second.sync.sync()
        #expect(await second.decisionLock.authenticate())
        try a.complete(original, with: DecisionTransferTests.review(true))
        try b.complete(original, with: DecisionTransferTests.review(false))
        await first.sync.sync()
        await second.sync.sync()
        let conflict = try #require(second.sync.review)
        #expect(conflict.items.map(\.title) == [String(localized: "Entscheidungen")])
        try a.delete(try #require(try a.cards().first))
        await first.sync.sync()
        let writes = db.writes
        await second.sync.sync(resolution: CloudResolution(review: conflict, choice: .remote))
        #expect(second.sync.failure == .conflict && db.writes == writes)
        let fresh = try #require(second.sync.review)
        #expect(!fresh.matches(conflict))
        #expect(fresh.items.first?.remoteState == .deleted)
        await second.sync.sync(resolution: CloudResolution(review: fresh, choice: .local))
        await first.sync.sync()
        #expect(first.decisionLock.enabled && !first.decisionLock.canRead)
        #expect(await first.decisionLock.authenticate())
        #expect(try a.cards() == b.cards())
        #expect(try a.cards().first?.review?.occurred == false)
    }

    @Test func oldSnapshotDoesNotEraseLocalDataAndUnprotectedTargetCannotPublishOrImport() async throws {
        let db = CloudSyncTests.Database()
        let source = try CloudSyncTests.Device(db)
        let target = try CloudSyncTests.Device(db, canProtect: false)
        defer { source.cleanUp(); target.cleanUp() }
        var legacy = try source.store.defaults()
        legacy[DecisionCloud.preference] = nil
        db.snapshot = CloudSnapshot(rows: legacy)
        source.settings.decisionsModuleEnabled = true
        let card = DecisionTransferTests.card()
        try store(source).create(card)
        await source.sync.sync()
        #expect(source.sync.failure == nil && source.settings.decisionsModuleEnabled)
        #expect(try store(source).cards() == [card])
        let writes = db.writes
        target.settings.bufferMinutes = 23
        await target.sync.sync()
        #expect(target.sync.failure == .protectionRequired && db.writes == writes)
        #expect(!target.settings.decisionsModuleEnabled && !target.settings.decisionLockEnabled)
        #expect(try target.context.fetchCount(FetchDescriptor<DecisionRecord>()) == 0)
    }

    @Test func malformedOrStaleRowsCannotOverwriteLocalChanges() async throws {
        let db = CloudSyncTests.Database()
        let device = try CloudSyncTests.Device(db)
        defer { device.cleanUp() }
        device.settings.decisionsModuleEnabled = true
        let a = store(device)
        let card = DecisionTransferTests.card()
        try a.create(card)
        await device.sync.sync()
        let snapshot = try #require(db.snapshot)
        let key = DecisionCloud.prefix + card.id.uuidString
        let writes = db.writes
        device.settings.bufferMinutes = 25
        db.snapshot?.rows[key] = Data([0xff])
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && db.writes == writes)
        db.snapshot = snapshot
        var newer = DecisionBackup(card)
        newer.version = 2
        db.snapshot?.rows[key] = try JSONEncoder().encode(newer)
        await device.sync.sync()
        #expect(device.sync.failure == .newerVersion && db.writes == writes)
        var incoming = try device.store.read()
        incoming[key] = nil
        try a.complete(card, with: DecisionTransferTests.review(true))
        #expect(throws: CloudFailure.changed) { try device.store.apply(incoming, downloads: [:]) }
        #expect(try a.cards().first?.review?.occurred == true)
    }
}
