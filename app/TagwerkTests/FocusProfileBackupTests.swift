import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FocusProfileBackupTests {
    private let password = "Synthetic backup password"
    private let material: BackupCrypto.KeyMaterial

    init() {
        let salt = Data(repeating: 7, count: 16)
        material = BackupCrypto.KeyMaterial(key: BackupCrypto.deriveKey(password: password, salt: salt, iterations: 1_000),
                                            salt: salt, iterations: 1_000)
    }

    private func service(_ container: ModelContainer, _ profiles: FocusProfileStore,
                         alarms: @escaping @MainActor ([WakePlan]) throws -> Void = { _ in }) throws -> BackupService {
        let context = container.mainContext
        return try BackupService(context: context, settings: AppSettings.current(in: context), keyStore: .inMemory(),
                                 focusProfiles: profiles, wakePlansRestorer: alarms)
    }

    @Test func missingIndexOmitsProfilesFromEncryptedCopiesButStoredEmptyCatalogClearsThem() throws {
        let support = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        let original = FocusProfileStore.deviceStore(in: support)
        let profile = try original.save(FocusProfile(name: "Read"), selectionID: UUID())
        try FileManager.default.removeItem(at: support.appending(path: "FocusProfiles/index.json"))
        let missing = FocusProfileStore.deviceStore(in: support)
        let source = try ModelContainerFactory.make(inMemory: true)
        let writer = try service(source, missing)
        try writer.enableEncryption(with: material)
        let target = try ModelContainerFactory.make(inMemory: true)
        let local = FocusProfileStore()
        let key = UUID()
        try local.save(profile, selectionID: key)
        try local.select(.manual(profile.id))
        let receiver = try service(target, local)
        for data in [try writer.makeBackupFile().data, try writer.makeSafetyCopyData()] {
            #expect(BackupCrypto.isEncrypted(data))
            let inspection = try receiver.inspectFile(data, password: password)
            #expect(inspection.entities.focusProfiles == nil)
            try receiver.restore(inspection)
            #expect(local.preferred == profile && local.selectionID(for: profile) == key)
        }

        try missing.save(profile, selectionID: nil)
        try FocusShieldController().deleteProfile(profile, from: missing)
        let reopened = try service(source, FocusProfileStore.deviceStore(in: support))
        try reopened.enableEncryption(with: material)
        for data in [try reopened.makeBackupFile().data, try reopened.makeSafetyCopyData()] {
            #expect(BackupCrypto.isEncrypted(data))
            let inspection = try receiver.inspectFile(data, password: password)
            #expect(inspection.entities.focusProfiles == FocusProfileCatalog())
            try receiver.restore(inspection)
            #expect(local.catalog.profiles.isEmpty && local.preferred == nil)
        }
    }

    @Test func onlyEncryptedArchivesAndSafetyCopiesCarryProfilesAndNeverSessionOrDeviceChoices() throws {
        let source = try ModelContainerFactory.make(inMemory: true)
        let profiles = FocusProfileStore()
        let writer = try service(source, profiles)
        let selection = UUID()
        var profile = FocusProfile(name: "Private draft", timer: .init(workMinutes: 45, isPomodoro: false))
        profile.labels = ["Sensitive label"]
        profile.sources = [.local, .github]
        profile.defaultLoad = .high
        profile.projectKeys = ["gitHubRepository:synthetic/project"]
        try profiles.save(profile, selectionID: selection)
        let session = FocusSessionRecord(taskKey: nil, blockEventID: nil, title: "Local session",
                                         state: .init(start: testNow(), settings: profile.timer),
                                         profile: .init(name: "Local context", load: .low, selectionID: selection))
        source.mainContext.insert(session)
        try source.mainContext.save()
        let plain = try writer.makeBackupFile(includePrivate: true).data
        for data in [plain, try writer.makeSafetyCopyData(), try writer.makeBackupData(includePrivate: true)] {
            let text = String(decoding: data, as: UTF8.self)
            #expect(!text.contains("focusProfiles") && !text.contains(profile.name) && !text.contains(profile.id.uuidString))
            #expect(try writer.inspectFile(data).entities.focusProfiles == nil)
        }
        try writer.enableEncryption(with: material)
        let target = try ModelContainerFactory.make(inMemory: true)
        let local = FocusProfileStore()
        let receiver = try service(target, local)
        // Even a closed session with an identical identity must not replace the target's active timer.
        let running = FocusSessionRecord(id: session.id, taskKey: nil, blockEventID: nil, title: "Keep",
                                         state: .init(start: testNow(), settings: .init()),
                                         profile: .init(name: "Keep", load: .high, selectionID: UUID()))
        target.mainContext.insert(running)
        try target.mainContext.save()
        let file = try writer.makeBackupFile(includePrivate: false).data
        session.outcome = .completed
        session.endedAt = testNow()
        try source.mainContext.save()
        for data in [file, try writer.makeSafetyCopyData()] {
            let json = String(decoding: try BackupCrypto.decrypt(data, key: material.key), as: UTF8.self)
            #expect(!json.contains(selection.uuidString) && !json.contains("selections") && !json.contains("profileJSON"))
            #expect(!json.contains("Local context") && !json.contains("applicationTokens"))
            let inspection = try receiver.inspectFile(data, password: password)
            #expect(inspection.entities.focusProfiles == profiles.catalog && inspection.counts.focusProfiles == 1)
            try receiver.restore(inspection)
            #expect(local.catalog == profiles.catalog && local.selectionID(for: profile) == nil)
            #expect(FocusStore(context: target.mainContext).runningSession()?.id == running.id)
            #expect(running.profile?.name == "Keep" && running.isRunning && running.title == "Keep")
        }
        let localKey = UUID()
        try local.save(profile, selectionID: localKey)
        let counts = receiver.currentCounts()
        #expect(counts.focusProfiles == 1)
        for data in [plain, try BackupCrypto.encrypt(plain, with: material)] {
            let legacy = try receiver.inspectFile(data, password: password)
            #expect(RestoreComparison.rows(device: counts, inspection: legacy).contains {
                $0.title == String(localized: "Fokusprofile") && $0.file == nil && $0.device == 1
            })
            try receiver.restore(legacy)
            #expect(local.selectionID(for: profile) == localKey)
        }
        try profiles.replaceCatalog(.init())
        let empty = try writer.inspectFile(writer.makeBackupFile().data)
        #expect(RestoreComparison.rows(device: counts, inspection: empty).contains {
            $0.title == String(localized: "Fokusprofile") && $0.file == 0 && $0.hasFewerEntriesInBackup
        })
        #expect(RestoreComparison.warnsAboutFocusProfiles(device: counts, inspection: empty, encryptionEnabled: false))
        #expect(!RestoreComparison.warnsAboutFocusProfiles(device: counts, inspection: empty, encryptionEnabled: true))
        try receiver.restore(empty)
        #expect(local.catalog.profiles.isEmpty && local.selectionID(for: profile) == nil)
    }

    @Test(arguments: [true, false])
    func lateFailureRestoresTheLocalSelectionEvenWhenSafetyCopyOmitsIt(encrypted: Bool) throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let profiles = FocusProfileStore(file: file)
        let key = UUID()
        let original = try profiles.save(FocusProfile(name: "Original"), selectionID: key)
        var incoming = original
        incoming.name = "Changed"
        let other = FocusProfileStore()
        try other.save(incoming, selectionID: UUID())
        let source = try ModelContainerFactory.make(inMemory: true)
        let writer = try service(source, other)
        try writer.enableEncryption(with: material)
        let target = try ModelContainerFactory.make(inMemory: true)
        var reachedAlarms = false
        let receiver = try service(target, profiles) { _ in
            reachedAlarms = true
            #expect(profiles.catalog == other.catalog && profiles.selectionID(for: incoming) == nil)
            throw CocoaError(.fileWriteOutOfSpace)
        }
        if encrypted { try receiver.enableEncryption(with: material) }
        let inspection = try receiver.inspectFile(writer.makeBackupFile().data, password: password)
        let safety = try receiver.makeSafetyCopyData()
        #expect(try receiver.inspectFile(safety).entities.focusProfiles == (encrypted ? profiles.catalog : nil))
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try receiver.restore(inspection, recoveringFrom: safety)
        }
        #expect(reachedAlarms && profiles.selectionID(for: original) == key)
        #expect(FocusProfileStore(file: file).selectionID(for: original) == key)
    }

    @Test func unreadableLocalIndexAndInvalidInputCannotReplaceOtherRecords() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data([0, 1]).write(to: file)
        let target = try ModelContainerFactory.make(inMemory: true)
        let receiver = try service(target, FocusProfileStore(file: file))
        target.mainContext.insert(LocalTask(title: "Keep"))
        try target.mainContext.save()
        let source = try ModelContainerFactory.make(inMemory: true)
        let profiles = FocusProfileStore()
        let profile = try profiles.save(FocusProfile(name: "One"), selectionID: nil)
        let writer = try service(source, profiles)
        var envelope = try JSONDecoder().decode(BackupService.Envelope.self, from: writer.makeBackupData())
        envelope.entities.focusProfiles = profiles.catalog
        #expect(throws: BackupService.BackupError.damaged) { try writer.inspect(JSONEncoder().encode(envelope)) }
        try writer.enableEncryption(with: material)
        var invalid = profile
        invalid.timer.rounds = 0
        for values in [[profile, profile], [invalid], [FocusProfile(name: " ")]] {
            envelope.entities.focusProfiles = .init(profiles: values)
            let data = try BackupCrypto.encrypt(JSONEncoder().encode(envelope), with: material)
            #expect(throws: BackupService.BackupError.damaged) { try writer.inspectFile(data) }
        }
        try receiver.enableEncryption(with: material)
        let incoming = try writer.inspectFile(writer.makeBackupFile().data)
        #expect(receiver.currentCounts().focusProfilesUnavailable)
        #expect(throws: BackupService.BackupError.focusProfilesUnavailable) { try receiver.makeSafetyCopyData() }
        #expect(throws: BackupService.BackupError.focusProfilesUnavailable) { try receiver.makeBackupFile() }
        #expect(throws: BackupService.BackupError.focusProfilesUnavailable) { try receiver.restore(incoming) }
        #expect(try target.mainContext.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Keep"])
        #expect(try Data(contentsOf: file) == Data([0, 1]))
    }
}
