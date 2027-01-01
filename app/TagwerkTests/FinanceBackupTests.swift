import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// Finance data in the backup: only an encrypted file holds them (plain file, plain safety copy and the automatic backup follow the
/// same rule), a restore replaces them only when the file carries them, and the sheets name them without amounts. All names and
/// amounts are invented and distinctive, so a search through a plain file finds any leak.
@MainActor
struct FinanceBackupTests {
    final class Clock { var now = testNow() }
    let clock = Clock()
    let calendar = testCalendar()

    /// Titles and amounts of the test data that must never show up in a plain file.
    static let secretWords = ["Zebrabank", "Mietzahlung", "Rücklage", "Wasserschaden", "Rechnung Dach"]
    static let secretNumbers = ["7654321", "1234567", "998877", "445566", "-3210987"]

    @MainActor
    struct Side {
        let container: ModelContainer
        let settings: AppSettings
        let service: BackupService
        var context: ModelContext { container.mainContext }
    }

    private func makeSide(withFinance: Bool = false) throws -> Side {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let clock = self.clock
        let service = BackupService(context: container.mainContext, settings: settings, calendar: calendar, appVersion: "1.0-test",
                                    now: { clock.now }, attachments: nil, keyStore: .inMemory(),
                                    safetyCopyDirectory: FileManager.default.temporaryDirectory
                                        .appending(path: "finance-safety-" + UUID().uuidString, directoryHint: .isDirectory))
        let side = Side(container: container, settings: settings, service: service)
        if withFinance { Self.populateFinance(container.mainContext, settings: settings, now: clock.now) }
        return side
    }

    /// A key with few iterations: the tests do not wait for the real cost of the derivation.
    private func cheapMaterial(_ password: String = "tagwerk password") -> BackupCrypto.KeyMaterial {
        let salt = Data((0..<16).map { UInt8($0 + 40) })
        return BackupCrypto.KeyMaterial(key: BackupCrypto.deriveKey(password: password, salt: salt, iterations: 1_000), salt: salt, iterations: 1_000)
    }

    /// One record of each of the six models and every setting, with values that differ from the defaults (negative cents, `nil` and
    /// non-`nil` optionals).
    static func populateFinance(_ context: ModelContext, settings: AppSettings, now: Date) {
        let checking = FinanceAccountRecord(name: "Girokonto Zebrabank", kind: .checking, createdAt: now)
        checking.sortIndex = 2
        checking.note = "Hauptkonto"
        let loan = FinanceAccountRecord(name: "Darlehen", kind: .liability, createdAt: now.addingTimeInterval(60))
        loan.sortIndex = 1
        loan.isArchived = true
        loan.countsAsLiquid = true
        context.insert(checking)
        context.insert(loan)
        context.insert(FinanceBalanceRecord(accountID: checking.id, dayKey: "2026-11-18", amountCents: 7_654_321, createdAt: now))
        context.insert(FinanceBalanceRecord(accountID: loan.id, dayKey: "2026-11-18", amountCents: -3_210_987, createdAt: now))

        let goal = FinanceGoalRecord(title: "Rücklage Auto", targetCents: 1_234_567, targetDayKey: "2027-06-30", createdAt: now)
        goal.savedCents = 445_566
        goal.accountID = checking.id
        context.insert(goal)

        let rent = FinanceRecurringRecord(title: "Mietzahlung", direction: .expense, amountCents: 998_877, createdAt: now)
        rent.intervalMonths = 3
        rent.anchorDayKey = "2026-01-31"
        rent.endDayKey = "2028-12-31"
        rent.adjustBasisPointsPerYear = -250
        rent.categoryRaw = FinanceCategory.housing.rawValue
        rent.cancelByDayKey = "2027-09-30"
        rent.cancelTaskKey = "local:TASK-1"
        rent.isPaused = true
        rent.note = "Kaution gezahlt"
        context.insert(rent)
        let saving = FinanceRecurringRecord(title: "Sparrate", direction: .saving, amountCents: 20_000, createdAt: now.addingTimeInterval(1))
        saving.anchorDayKey = "2026-12-01"
        saving.goalID = goal.id
        context.insert(saving)

        let planned = FinancePlannedItemRecord(title: "Wasserschaden", direction: .expense, amountCents: 445_566, dayKey: "2027-02-14",
                                               createdAt: now)
        planned.isIncluded = false
        planned.note = "Versicherung fragen"
        context.insert(planned)

        let calculation = FinanceCalculationRecord(kind: .loan, title: "Rechnung Dach", parameters: Data("{\"amount\":1234567}".utf8),
                                                   createdAt: now)
        calculation.parametersVersion = 2
        context.insert(calculation)

        settings.financeEnabled = true
        settings.financeIntroShown = true
        settings.financeEncryptionPromptShown = true
        settings.financeLockEnabled = false
        settings.financeInBackup = true
        settings.financeVariableSpendingCents = 42_000
        settings.financeVariableMarginPercent = 20
        settings.financeBufferCents = 60_000
        settings.financeCancelTaskOffered = false
        settings.financeBalanceTaskOffered = false
        settings.financeBalanceTaskKey = "local:TASK-2"
        settings.financeTaxRateMilliPercent = 20_000
        settings.financeTaxAllowanceCents = 51_200
        settings.financeTaxPartialExemptionPercent = 15
        settings.financeTaxValuesDayKey = "2026-11-01"
        try? context.save()
    }

    /// Every finance record and the finance settings as the backup types read them, sorted, so two sides compare field by field.
    struct Snapshot: Equatable {
        var accounts: [FinanceAccountBackup]
        var balances: [FinanceBalanceBackup]
        var recurring: [FinanceRecurringBackup]
        var planned: [FinancePlannedItemBackup]
        var goals: [FinanceGoalBackup]
        var calculations: [FinanceCalculationBackup]
        var settings: FinanceSettingsBackup
    }

    private func snapshot(_ side: Side) -> Snapshot {
        func fetch<T: PersistentModel>(_ type: T.Type) -> [T] { (try? side.context.fetch(FetchDescriptor<T>())) ?? [] }
        return Snapshot(
            accounts: fetch(FinanceAccountRecord.self).map(FinanceAccountBackup.init).sorted { $0.id.uuidString < $1.id.uuidString },
            balances: fetch(FinanceBalanceRecord.self).map(FinanceBalanceBackup.init).sorted { $0.id.uuidString < $1.id.uuidString },
            recurring: fetch(FinanceRecurringRecord.self).map(FinanceRecurringBackup.init).sorted { $0.id.uuidString < $1.id.uuidString },
            planned: fetch(FinancePlannedItemRecord.self).map(FinancePlannedItemBackup.init).sorted { $0.id.uuidString < $1.id.uuidString },
            goals: fetch(FinanceGoalRecord.self).map(FinanceGoalBackup.init).sorted { $0.id.uuidString < $1.id.uuidString },
            calculations: fetch(FinanceCalculationRecord.self).map(FinanceCalculationBackup.init).sorted { $0.id.uuidString < $1.id.uuidString },
            settings: FinanceSettingsBackup(side.settings))
    }

    /// No title and no amount of the test data in the bytes.
    private func expectNoFinanceContent(in data: Data, _ label: String) {
        let text = String(decoding: data, as: UTF8.self)
        for word in Self.secretWords + Self.secretNumbers { #expect(!text.contains(word), "\(label) leaks \(word)") }
        #expect(!text.contains("financeSettings"), "\(label) holds the finance settings")
    }

    // MARK: Test data

    @Test func theTestData_holdsARecordOfEveryFinanceModel() throws {
        let side = try makeSide(withFinance: true)
        let entities = try BackupEntities(collecting: side.context, settings: side.settings, includePrivate: true, includeFinance: true)
        var counts: [String: Int] = [:]
        for child in Mirror(reflecting: entities).children {
            if let list = child.value as? [any BackupEntity], let first = list.first { counts[type(of: first).modelName, default: 0] += list.count }
        }
        let financeNames: Set<String> = ["FinanceAccountRecord", "FinanceBalanceRecord", "FinanceRecurringRecord", "FinancePlannedItemRecord",
                                         "FinanceGoalRecord", "FinanceCalculationRecord"]
        #expect(financeNames.isSubset(of: BackupEntities.modelNames))
        #expect(financeNames.isSubset(of: Set(counts.keys)))
        #expect(entities.financeSettings != nil)
        // Without the flag nothing financial is collected.
        let without = try BackupEntities(collecting: side.context, settings: side.settings, includePrivate: true)
        #expect(without.financeAccounts.isEmpty && without.financeBalances.isEmpty && without.financeRecurring.isEmpty)
        #expect(without.financePlannedItems.isEmpty && without.financeGoals.isEmpty && without.financeCalculations.isEmpty)
        #expect(without.financeSettings == nil)
    }

    // MARK: Writing

    @Test func encryptedBackup_containsFinance_roundTrip() throws {
        let source = try makeSide(withFinance: true)
        try source.service.enableEncryption(with: cheapMaterial())
        let file = try source.service.makeBackupFile()
        #expect(BackupCrypto.isEncrypted(file.data))
        // Encrypted: the file bytes do not carry the words.
        expectNoFinanceContent(in: file.data, "encrypted bytes")

        let inspection = try source.service.inspectFile(file.data)
        #expect(inspection.header.includesFinance == true)
        #expect(inspection.entities.financeAccounts.count == 2 && inspection.entities.financeBalances.count == 2)
        #expect(inspection.entities.financeRecurring.count == 2 && inspection.entities.financePlannedItems.count == 1)
        #expect(inspection.entities.financeGoals.count == 1 && inspection.entities.financeCalculations.count == 1)
        #expect(inspection.entities.financeSettings == FinanceSettingsBackup(source.settings))

        let target = try makeSide()
        try target.service.enableEncryption(with: cheapMaterial())
        try target.service.restore(try target.service.inspectFile(file.data))
        #expect(snapshot(target) == snapshot(source))
        // All fifteen values arrived as they were.
        #expect(target.settings.financeEnabled && target.settings.financeIntroShown && target.settings.financeEncryptionPromptShown)
        #expect(!target.settings.financeLockEnabled && target.settings.financeInBackup)
        #expect(target.settings.financeVariableSpendingCents == 42_000 && target.settings.financeVariableMarginPercent == 20)
        #expect(target.settings.financeBufferCents == 60_000 && !target.settings.financeCancelTaskOffered && !target.settings.financeBalanceTaskOffered)
        #expect(target.settings.financeBalanceTaskKey == "local:TASK-2" && target.settings.financeTaxRateMilliPercent == 20_000)
        #expect(target.settings.financeTaxAllowanceCents == 51_200 && target.settings.financeTaxPartialExemptionPercent == 15)
        #expect(target.settings.financeTaxValuesDayKey == "2026-11-01")
        // The optional fields kept their `nil` and non-`nil` values.
        let sparrate = try #require(try target.context.fetch(FetchDescriptor<FinanceRecurringRecord>()).first { $0.title == "Sparrate" })
        #expect(sparrate.endDayKey == nil && sparrate.adjustBasisPointsPerYear == nil && sparrate.goalID != nil)
    }

    @Test func plainBackup_containsNoFinance() throws {
        let source = try makeSide(withFinance: true)
        // Encryption is off: neither the plain JSON nor the file the settings page writes holds anything financial.
        let plain = try source.service.makeBackupData()
        expectNoFinanceContent(in: plain, "makeBackupData")
        let file = try source.service.makeBackupFile()
        #expect(!BackupCrypto.isEncrypted(file.data))
        expectNoFinanceContent(in: file.data, "plain backup file")
        for data in [plain, file.data] {
            let inspection = try source.service.inspect(data)
            #expect(inspection.header.includesFinance != true)
            #expect(inspection.entities.financeAccounts.isEmpty && inspection.entities.financeSettings == nil)
        }
        // Even with the finance switch on, the module on and data present.
        #expect(source.settings.financeEnabled && source.settings.financeInBackup)
    }

    @Test func plainBackup_settingsCarryNoFinanceField() throws {
        let source = try makeSide(withFinance: true)
        let encoder = JSONEncoder()
        let settingsJSON = String(decoding: try encoder.encode(AppSettingsBackup(source.settings)), as: UTF8.self)
        #expect(!settingsJSON.lowercased().contains("finance"))
        // Also inside the encrypted file: the finance values live in their own part, not in the general settings.
        try source.service.enableEncryption(with: cheapMaterial())
        let inspection = try source.service.inspectFile(try source.service.makeBackupFile().data)
        let general = try #require(inspection.entities.settings)
        #expect(!String(decoding: try encoder.encode(general), as: UTF8.self).lowercased().contains("finance"))
    }

    @Test func switchOff_leavesFinanceOut_evenEncrypted() throws {
        let source = try makeSide(withFinance: true)
        source.settings.financeInBackup = false
        try source.service.enableEncryption(with: cheapMaterial())
        let inspection = try source.service.inspectFile(try source.service.makeBackupFile().data)
        #expect(inspection.header.includesFinance != true)
        #expect(inspection.entities.financeAccounts.isEmpty && inspection.entities.financeRecurring.isEmpty)
        #expect(inspection.entities.financeSettings == nil)
    }

    @Test func moduleOff_withData_isStillBackedUp() throws {
        let source = try makeSide(withFinance: true)
        source.settings.financeEnabled = false
        try source.service.enableEncryption(with: cheapMaterial())
        let inspection = try source.service.inspectFile(try source.service.makeBackupFile().data)
        #expect(inspection.header.includesFinance == true && inspection.entities.financeAccounts.count == 2)
        // Module off and nothing stored: there is no finance part at all.
        let empty = try makeSide()
        try empty.service.enableEncryption(with: cheapMaterial())
        let emptyInspection = try empty.service.inspectFile(try empty.service.makeBackupFile().data)
        #expect(emptyInspection.header.includesFinance != true && emptyInspection.entities.financeSettings == nil)
        // Module on and nothing stored: the (empty) part with the settings travels.
        empty.settings.financeEnabled = true
        let onInspection = try empty.service.inspectFile(try empty.service.makeBackupFile().data)
        #expect(onInspection.header.includesFinance == true && onInspection.entities.financeSettings?.enabled == true)
    }

    @Test func safetyCopy_plain_containsNoFinance() throws {
        let source = try makeSide(withFinance: true)
        let data = try source.service.makeSafetyCopyData()
        #expect(!BackupCrypto.isEncrypted(data))
        expectNoFinanceContent(in: data, "plain safety copy")
        #expect(try source.service.inspectFile(data).header.includesFinance != true)
        // The copy written to a folder is the same data.
        let directory = FileManager.default.temporaryDirectory.appending(path: "finance-copy-" + UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try source.service.writeSafetyCopy(into: directory)
        expectNoFinanceContent(in: try Data(contentsOf: url), "safety copy file")
    }

    @Test func safetyCopy_encrypted_containsFinance() throws {
        let source = try makeSide(withFinance: true)
        try source.service.enableEncryption(with: cheapMaterial())
        let data = try source.service.makeSafetyCopyData()
        #expect(BackupCrypto.isEncrypted(data))
        expectNoFinanceContent(in: data, "encrypted safety copy bytes")
        let inspection = try source.service.inspectFile(data)
        #expect(inspection.header.includesFinance == true && inspection.entities.financeAccounts.count == 2)
    }

    @Test func automaticBackup_followsTheSameRule() throws {
        let source = try makeSide(withFinance: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "finance-auto-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try source.service.chooseFolder(folder)
        source.settings.autoBackupEnabled = true

        guard case .written(let plainName) = source.service.runAutomaticBackup() else { Issue.record("expected a written plain backup"); return }
        let plain = try Data(contentsOf: folder.appendingPathComponent(plainName))
        #expect(!BackupCrypto.isEncrypted(plain))
        expectNoFinanceContent(in: plain, "automatic plain backup")

        try source.service.enableEncryption(with: cheapMaterial())
        guard case .written(let encryptedName) = source.service.runAutomaticBackup() else { Issue.record("expected a written encrypted backup"); return }
        #expect(encryptedName != plainName)
        let encrypted = try Data(contentsOf: folder.appendingPathComponent(encryptedName))
        #expect(BackupCrypto.isEncrypted(encrypted))
        let inspection = try source.service.inspectFile(encrypted)
        #expect(inspection.header.includesFinance == true && inspection.entities.financeBalances.count == 2)
    }

    // MARK: Restoring

    @Test func restore_fileWithoutFinance_keepsTheDeviceData() throws {
        let source = try makeSide(withFinance: true)
        let target = try makeSide()
        // The device has its own finance data and settings.
        let account = FinanceAccountRecord(name: "Konto des Geräts", kind: .savings, createdAt: clock.now)
        target.context.insert(account)
        target.context.insert(FinanceBalanceRecord(accountID: account.id, dayKey: "2026-11-01", amountCents: 500, createdAt: clock.now))
        target.settings.financeEnabled = true
        target.settings.financeBufferCents = 99
        try target.context.save()
        let before = snapshot(target)

        // A plain file written by a device that has finance data.
        let plain = try source.service.makeBackupData()
        try target.service.restore(try target.service.inspect(plain))
        #expect(snapshot(target) == before)

        // A file from before the finance area: no header flag, no finance lists.
        var object = try #require(try JSONSerialization.jsonObject(with: plain) as? [String: Any])
        object.removeValue(forKey: "includesFinance")
        var entities = try #require(object["entities"] as? [String: Any])
        for key in ["financeAccounts", "financeBalances", "financeRecurring", "financePlannedItems", "financeGoals", "financeCalculations",
                    "financeSettings"] { entities.removeValue(forKey: key) }
        object["entities"] = entities
        let old = try JSONSerialization.data(withJSONObject: object)
        let inspection = try target.service.inspect(old)
        #expect(inspection.header.includesFinance == nil && inspection.entities.financeAccounts.isEmpty)
        try target.service.restore(inspection)
        #expect(snapshot(target) == before)
        #expect(target.settings.financeBufferCents == 99 && target.settings.financeEnabled)
    }

    @Test func restore_fileWithFinance_replacesTheDeviceData() throws {
        let source = try makeSide(withFinance: true)
        try source.service.enableEncryption(with: cheapMaterial())
        let file = try source.service.makeBackupFile().data

        let target = try makeSide()
        try target.service.enableEncryption(with: cheapMaterial())
        let own = FinanceAccountRecord(name: "Konto des Geräts", kind: .cash, createdAt: clock.now)
        target.context.insert(own)
        target.context.insert(FinanceGoalRecord(title: "Altes Ziel", targetCents: 1, targetDayKey: "2027-01-01", createdAt: clock.now))
        target.settings.financeBufferCents = 99
        try target.context.save()

        try target.service.restore(try target.service.inspectFile(file))

        #expect(snapshot(target) == snapshot(source))
        let names = try target.context.fetch(FetchDescriptor<FinanceAccountRecord>()).map(\.name)
        #expect(!names.contains("Konto des Geräts") && names.count == 2)
        #expect(try target.context.fetch(FetchDescriptor<FinanceGoalRecord>()).map(\.title) == ["Rücklage Auto"])
        #expect(target.settings.financeBufferCents == 60_000)
    }

    @Test func plainFilesCannotAdvertiseOrCarryFinance() throws {
        let side = try makeSide(withFinance: true)
        let before = snapshot(side)
        var file = try JSONDecoder().decode(BackupService.Envelope.self, from: side.service.makeBackupData())
        file.includesFinance = true
        let flagOnly = try JSONEncoder().encode(file)
        #expect(throws: BackupService.BackupError.damaged) { try side.service.inspectFile(flagOnly) }
        file.includesFinance = false
        file.entities.financeSettings = FinanceSettingsBackup(side.settings)
        let preferences = try JSONEncoder().encode(file)
        #expect(throws: BackupService.BackupError.damaged) { try side.service.inspectFile(preferences) }
        file.entities.financeSettings = nil
        file.entities.financeAccounts = try side.context.fetch(FetchDescriptor<FinanceAccountRecord>()).map(FinanceAccountBackup.init)
        let rows = try JSONEncoder().encode(file)
        #expect(throws: BackupService.BackupError.damaged) { try side.service.inspectFile(rows) }
        #expect(snapshot(side) == before)
    }

    @Test func lateAlarmFailureRestoresFinanceEvenWithAPlainSafetyCopy() throws {
        let source = try makeSide(withFinance: true)
        try source.service.enableEncryption(with: cheapMaterial())
        var incoming = try source.service.inspectFile(source.service.makeBackupFile().data)
        incoming.entities.wakePlans = [WakePlan(time: 420, date: clock.now)]

        let target = try makeSide(withFinance: true)
        target.settings.financeBufferCents = 99
        target.context.insert(FinanceAccountRecord(name: "Original", kind: .cash, createdAt: clock.now))
        try target.context.save()
        let before = snapshot(target)
        let service = BackupService(context: target.context, settings: target.settings, keyStore: .inMemory(),
                                    wakePlansRestorer: { _ in throw CocoaError(.fileWriteUnknown) })
        let safety = try service.makeSafetyCopyData()
        #expect(!BackupCrypto.isEncrypted(safety))
        expectNoFinanceContent(in: safety, "plain recovery file")
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try service.restore(incoming, recoveringFrom: safety)
        }
        #expect(snapshot(target) == before)
    }

    @Test(arguments: [false, true], [false, true])
    func recoverySaveKeepsOneCompleteFinanceRevisionOnDisk(encryptedCopy: Bool, failSave: Bool) throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "test.store")
        let source = try makeSide(withFinance: true)
        try source.service.enableEncryption(with: cheapMaterial())
        var incoming = try source.service.inspectFile(source.service.makeBackupFile().data)
        let imported = snapshot(source)
        let keys = BackupKeyStore.inMemory()
        let original: Snapshot
        let safety: Data
        do {
            let container = try ModelContainerFactory.make(url: url)
            let context = container.mainContext
            let settings = try AppSettings.current(in: context)
            let seed = BackupService(context: context, settings: settings, keyStore: keys)
            try seed.restore(incoming)
            try #require(snapshot(Side(container: container, settings: settings, service: seed)) == imported)
            if encryptedCopy { try seed.enableEncryption(with: cheapMaterial()) }
            // Keep the IDs of all six tables identical across the two revisions.
            let account = try #require(try context.fetch(FetchDescriptor<FinanceAccountRecord>()).first)
            account.name = "Previous account"
            settings.financeBufferCents = 99
            try context.save()
            original = snapshot(Side(container: container, settings: settings, service: seed))
            try #require(original.accounts != imported.accounts)
            try #require(original.settings != imported.settings)
            var attempts = 0
            let service = BackupService(context: context, settings: settings, keyStore: keys,
                                        safetyCopyDirectory: root.appending(path: "safety"),
                                        wakePlansRestorer: { _ in throw CocoaError(.fileWriteUnknown) },
                                        saveRecoveredFinance: { staged in
                                            attempts += 1
                                            if failSave { throw CocoaError(.fileWriteOutOfSpace) }
                                            try staged.save()
                                        })
            incoming.entities.wakePlans = [WakePlan(time: 420, date: clock.now)]
            let result = BackupSettingsView.performRestore(incoming, service: service)
            #expect(attempts == 1)
            if failSave {
                let detail = encryptedCopy
                    ? String(localized: "Die verschlüsselte Kopie unter „Sicherheitskopien“ enthält die bisherigen Finanzdaten.")
                    : String(localized: "Die Kopie unter „Sicherheitskopien“ enthält keine bisherigen Finanzdaten. Dafür brauchst du eine ältere verschlüsselte Sicherung mit Finanzdaten.")
                #expect(result == .failed(BackupService.message(for: .recoveryFailed) + " " + detail))
            } else {
                #expect(result == .failed(BackupService.message(for: .wakePlansRestoreFailed)))
            }
            let copy = try #require(service.safetyCopies().first)
            safety = try service.safetyCopyData(copy)
            #expect(BackupCrypto.isEncrypted(safety) == encryptedCopy)
            if !encryptedCopy { expectNoFinanceContent(in: safety, "plain recovery file") }
        }

        let reopened = try ModelContainerFactory.make(url: url)
        let settings = try AppSettings.current(in: reopened.mainContext)
        let service = BackupService(context: reopened.mainContext, settings: settings, keyStore: keys)
        let side = Side(container: reopened, settings: settings, service: service)
        let committed = failSave ? imported : original
        #expect(snapshot(side) == committed)
        let copy = try service.inspectFile(safety)
        #expect((copy.header.includesFinance == true) == encryptedCopy)
        try service.restore(copy)
        #expect(snapshot(side) == (encryptedCopy ? original : committed))
    }

    /// The recovery path of a failed restore reads the safety copy the same way: an encrypted copy brings the finance data back.
    @Test func restore_fromAnEncryptedSafetyCopy_bringsTheFinanceDataBack() throws {
        let device = try makeSide(withFinance: true)
        try device.service.enableEncryption(with: cheapMaterial())
        let safetyCopy = try device.service.makeSafetyCopyData()
        let before = snapshot(device)
        FinanceStore(context: device.context, now: { self.clock.now }, calendar: calendar).deleteAll()
        #expect(snapshot(device) != before)

        try device.service.restore(try device.service.inspectFile(safetyCopy))

        #expect(snapshot(device) == before)
    }

    // MARK: Sheets

    @Test func comparison_namesFinanceCounts_withoutAmounts() throws {
        let source = try makeSide(withFinance: true)
        try source.service.enableEncryption(with: cheapMaterial())
        let device = source.service.currentCounts()
        // Two accounts, two recurring items, one planned item.
        #expect(device.finance == 5)
        let inspection = try source.service.inspectFile(try source.service.makeBackupFile().data)
        #expect(inspection.counts.finance == 5)
        let rows = RestoreComparison.rows(device: device, inspection: inspection)
        let row = try #require(rows.first { $0.title == "Finanzen" })
        #expect(row.device == 5 && row.file == 5)
        #expect(!row.hasFewerEntriesInBackup)
        #expect(rows.last?.title == "Tagebuch, Bible Study")
        for amount in Self.secretNumbers { #expect(!String(describing: rows).contains(amount)) }

        // A plain file leaves the device data alone: "bleibt erhalten".
        let plain = try source.service.inspect(try source.service.makeBackupData())
        let plainRow = try #require(RestoreComparison.rows(device: device, inspection: plain).first { $0.title == "Finanzen" })
        #expect(plainRow.device == 5 && plainRow.file == nil)
        #expect(!plainRow.hasFewerEntriesInBackup)

        // Neither side has finance data: the row stays out and the sheet shows nothing new.
        let empty = try makeSide()
        let emptyRows = RestoreComparison.rows(device: empty.service.currentCounts(), inspection: try empty.service.inspect(try empty.service.makeBackupData()))
        #expect(!emptyRows.contains { $0.title == "Finanzen" })
    }

    @Test func comparison_warnsWhenTheSafetyCopyLacksFinance() throws {
        let source = try makeSide(withFinance: true)
        try source.service.enableEncryption(with: cheapMaterial())
        let withFinance = try source.service.inspectFile(try source.service.makeBackupFile().data)
        let plain = try source.service.inspect(try source.service.makeBackupData())
        let device = source.service.currentCounts()
        // The file replaces data that the safety copy cannot hold: encryption is off on this device.
        #expect(RestoreComparison.warnsAboutFinance(device: device, inspection: withFinance, encryptionEnabled: false))
        #expect(!RestoreComparison.warnsAboutFinance(device: device, inspection: withFinance, encryptionEnabled: true))
        // A file without finance replaces nothing; a device without finance data loses nothing.
        #expect(!RestoreComparison.warnsAboutFinance(device: device, inspection: plain, encryptionEnabled: false))
        let empty = try makeSide()
        #expect(!RestoreComparison.warnsAboutFinance(device: empty.service.currentCounts(), inspection: withFinance, encryptionEnabled: false))
    }

    @Test func coverage_listsFinanceByState() {
        typealias State = BackupFinanceCoverage.State
        // Nothing is shown while the area is off and empty.
        #expect(BackupFinanceCoverage.state(moduleEnabled: false, hasData: false, encryptionEnabled: true, inBackup: true) == State.hidden)
        #expect(BackupFinanceCoverage.state(moduleEnabled: true, hasData: false, encryptionEnabled: true, inBackup: true) == .backedUp)
        #expect(BackupFinanceCoverage.state(moduleEnabled: false, hasData: true, encryptionEnabled: true, inBackup: true) == .backedUp)
        #expect(BackupFinanceCoverage.state(moduleEnabled: true, hasData: true, encryptionEnabled: false, inBackup: true) == .notBackedUp)
        #expect(BackupFinanceCoverage.state(moduleEnabled: true, hasData: true, encryptionEnabled: true, inBackup: false) == .notBackedUp)
    }
}
