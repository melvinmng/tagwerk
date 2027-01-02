import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct DecisionBackupTests {
    private let material = BackupCrypto.KeyMaterial(key: Data(repeating: 3, count: 32),
                                                    salt: Data(repeating: 9, count: 16), iterations: 1_000)
    private let container: ModelContainer
    private let settings: AppSettings
    private let lock: DecisionLock
    private let store: DecisionStore
    private let service: BackupService

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        let lock = DecisionLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        self.lock = lock
        store = DecisionStore(container: container, lock: lock)
        service = BackupService(context: container.mainContext, settings: settings, keyStore: .inMemory(),
                                canProtectNotes: { true }, decisionsChanged: { lock.externalChange() })
    }

    @Test func encryptedRoundTripWhileLockedRestoresReviewedAndPendingCardsBehindFreshProtection() async throws {
        settings.decisionsModuleEnabled = true
        let first = DecisionTransferTests.card(project: .remindersList("local-only"))
        var second = DecisionTransferTests.card(project: .gitHubProject("P01"))
        try store.create(first)
        try store.create(second)
        let review = DecisionTransferTests.review(true)
        try store.complete(second, with: review)
        second.review = review
        settings.decisionLockEnabled = true
        try service.enableEncryption(with: material)
        #expect(throws: DecisionStoreError.unavailable) { try store.cards() }
        let bytes = try service.makeBackupFile(includePrivate: false).data
        let inspection = try service.inspectFile(bytes)
        let archive = try #require(inspection.entities.decisions)
        #expect(archive.decisionsModuleEnabled && archive.records.count == 2)
        #expect(try service.inspectFile(service.makeSafetyCopyData()).entities.decisions == archive)
        let plain = try BackupCrypto.decrypt(bytes, key: material.key)
        for key in ["local-only", "decisionLockEnabled", "pendingDayKey"] {
            #expect(plain.range(of: Data(key.utf8)) == nil)
        }
        let other = try DecisionBackupTests()
        try other.service.restore(inspection)
        #expect(other.lock.enabled && other.lock.moduleEnabled && !other.lock.canRead)
        #expect(throws: DecisionStoreError.unavailable) { try other.store.cards() }
        #expect(throws: DecisionStoreError.unavailable) { try other.store.isCurrent(first) }
        #expect(try other.store.pendingReviews() == [DecisionReviewDate(id: first.id, day: first.reviewDay)])
        #expect(await other.lock.authenticate())
        #expect(try other.store.isCurrent(second))
        let restored = try other.store.cards()
        #expect(restored.count == 2 && restored.contains(first.replacingProject(nil)) && restored.contains(second))
        try other.service.restore(inspection)
        #expect(!other.lock.canRead)
        #expect(!lock.canRead)

        settings.decisionsModuleEnabled = false
        let disabled = try service.inspectFile(service.makeBackupFile().data)
        try other.service.restore(disabled)
        #expect(!other.lock.moduleEnabled && other.lock.enabled)
        #expect(try other.store.pendingReviews().isEmpty)
        #expect(try other.container.mainContext.fetchCount(FetchDescriptor<DecisionRecord>()) == 2)
    }

    @Test func plaintextAndLegacyArchivesNeverReadOrReplaceTheGroup() throws {
        settings.decisionsModuleEnabled = true
        let original = DecisionTransferTests.card()
        try store.create(original)
        settings.decisionLockEnabled = true
        for plain in [try service.makeBackupFile().data, try service.makeSafetyCopyData(), try service.makeBackupData()] {
            for key in [original.question, "decisionsModuleEnabled", "decisionLockEnabled", original.id.uuidString] {
                #expect(plain.range(of: Data(key.utf8)) == nil)
            }
            let inspection = try service.inspectFile(plain)
            #expect(inspection.entities.decisions == nil)
            try service.restore(inspection)
        }
        try service.enableEncryption(with: material)
        let legacy = try BackupCrypto.encrypt(service.makeBackupData(), with: material)
        try service.restore(service.inspectFile(legacy))
        #expect(lock.moduleEnabled && lock.enabled && !lock.canRead)
        #expect(try DecisionStorage(context: container.mainContext, settings: settings).archive.validatedCards() == [original])
    }

    @Test func restoreFeedbackPreservesFailuresRegardlessOfCopyProtection() {
        typealias Result = BackupSettingsView.RestoreResult
        for excluded in [true, false] {
            for error in [BackupService.BackupError.wakePlansRestoreFailed, .recoveryFailed, .restoreFailed] {
                let text = BackupService.message(for: error)
                #expect(Result.failed(text).message(decisionsExcludedFromCopy: excluded) == text)
            }
            #expect(Result.stopped("Stopped").message(decisionsExcludedFromCopy: excluded) == "Stopped")
        }
        #expect(Result.restored.message(decisionsExcludedFromCopy: true) != Result.restored.message(decisionsExcludedFromCopy: false))
    }

    @Test func disabledArchiveClearsOnlyCommittedReminderConsent() throws {
        try service.enableEncryption(with: material)
        var incoming = try service.inspectFile(service.makeBackupFile().data)
        incoming.entities.wakePlans = [WakePlan(time: 420, date: Date(timeIntervalSince1970: 1_800_000_000))]
        settings.decisionsModuleEnabled = true
        settings.decisionReviewNotifications = true
        try container.mainContext.save()
        let failing = BackupService(context: container.mainContext, settings: settings, keyStore: .inMemory(),
                                    wakePlansRestorer: { _ in throw CocoaError(.fileWriteUnknown) })
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) { try failing.restore(incoming) }
        #expect(settings.decisionsModuleEnabled && settings.decisionReviewNotifications)
        try service.restore(incoming)
        #expect(!settings.decisionsModuleEnabled && !settings.decisionReviewNotifications)
        settings.decisionsModuleEnabled = true
        #expect(!settings.decisionReviewNotifications)
    }

    @Test func lateFailureRestoresLocalLinksSwitchAndProtectionEvenWithPlainSafetyCopy() throws {
        try service.enableEncryption(with: material)
        let empty = try service.inspectFile(service.makeBackupFile().data)
        settings.decisionsModuleEnabled = true
        let incoming = DecisionTransferTests.card()
        try store.create(incoming)
        var file = try service.inspectFile(service.makeBackupFile().data)
        file.entities.wakePlans = [WakePlan(time: 420, date: Date(timeIntervalSince1970: 1_800_000_000))]
        try store.delete(incoming)
        let original = DecisionTransferTests.card(project: .remindersList("device-only-list"))
        try store.create(original)
        settings.decisionsModuleEnabled = false
        try service.disableEncryption()
        let safety = try service.makeSafetyCopyData()
        #expect(try service.inspect(safety).entities.decisions == nil)
        let failing = BackupService(context: container.mainContext, settings: settings, keyStore: .inMemory(),
                                    canProtectNotes: { true }, wakePlansRestorer: { _ in throw CocoaError(.fileWriteUnknown) })
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try failing.restore(file, recoveringFrom: safety)
        }
        #expect(!lock.moduleEnabled && !lock.enabled)
        settings.decisionsModuleEnabled = true
        #expect(try store.cards() == [original])
        settings.decisionLockEnabled = true
        try service.restore(empty)
        #expect(lock.enabled && !lock.moduleEnabled)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<DecisionRecord>()) == 0)
    }

    @Test func damagedPlaintextAndUnprotectableImportsFailBeforeReplacement() throws {
        settings.decisionsModuleEnabled = true
        let card = DecisionTransferTests.card()
        try store.create(card)
        var envelope = try JSONDecoder().decode(BackupService.Envelope.self, from: service.makeBackupData())
        let record = DecisionBackup(card)
        envelope.entities.decisions = DecisionArchive(decisionsModuleEnabled: false, records: [record])
        let plain = try JSONEncoder().encode(envelope)
        #expect(throws: BackupService.BackupError.damaged) { try service.inspect(plain) }
        try service.enableEncryption(with: material)
        let encrypted = try BackupCrypto.encrypt(plain, with: material)
        var inspection = try service.inspectFile(encrypted)
        let unavailable = BackupService(context: container.mainContext, settings: settings, keyStore: .inMemory())
        #expect(throws: BackupService.BackupError.decisionProtectionRequired) { try unavailable.restore(inspection) }
        inspection.entities.decisions?.records.append(record)
        #expect(throws: BackupService.BackupError.damaged) { try service.restore(inspection) }
        envelope.entities.decisions?.records[0].version = 2
        let newer = try BackupCrypto.encrypt(JSONEncoder().encode(envelope), with: material)
        #expect(throws: BackupService.BackupError.newerVersion(2)) { try service.inspectFile(newer) }
        #expect(try store.cards() == [card])
        let row = try #require(try container.mainContext.fetch(FetchDescriptor<DecisionRecord>()).first)
        row.pendingDayKey = nil
        try container.mainContext.save()
        #expect(throws: BackupService.BackupError.writeFailed) { try service.makeBackupFile() }
        #expect(throws: BackupService.BackupError.writeFailed) { try service.makeSafetyCopyData() }
        #expect(try service.inspect(service.makeBackupData()).entities.decisions == nil)
    }
}
