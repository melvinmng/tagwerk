import Foundation
import Observation
import OSLog
import SwiftData
import TagwerkCore

/// The data backup (#158): writes all own data into one JSON file, reads such a file back and, on request, writes a file into a
/// folder the user chose. Nothing here talks to a server. Secrets (Keychain: GitHub and ChatGPT sign-in) are not in the
/// database and never in the file.
@MainActor
@Observable
final class BackupService {
    /// The first lines of a file. Read on their own, so a file of a newer version is refused before its content is decoded.
    struct Header: Codable, Equatable {
        var format: String
        var schemaVersion: Int
        var appVersion: String
        /// ISO 8601, for people reading the file.
        var createdAt: String
        /// Whether journal and Bible Study content is in the file.
        var includesPrivateNotes: Bool
        /// Whether the finance data are in the file. Only an encrypted file holds them. Missing in files from before the finance
        /// area, which reads as `false`.
        var includesFinance: Bool?
    }

    struct Envelope: Codable, Equatable {
        var format: String
        var schemaVersion: Int
        var appVersion: String
        var createdAt: String
        var includesPrivateNotes: Bool
        var includesFinance: Bool?
        var entities: BackupEntities
        var readingLibrary: ReadingLibraryBackup?
    }

    /// A file that was read and checked, before anything is replaced.
    struct Inspection: Equatable {
        var header: Header
        var entities: BackupEntities
        var readingLibrary: ReadingLibraryBackup?
        var tasks: Int { entities.localTasks.count }
        var notes: Int { entities.notes.count }
        var habits: Int { entities.habits.count }
        var meals: Int { entities.meals.count }
        var friends: Int { entities.friends.count }
        /// Accounts and items of the finance area in the file (no amounts).
        var financeCount: Int { entities.financeAccounts.count + entities.financeRecurring.count + entities.financePlannedItems.count }
        /// The numbers of the comparison sheet: notes of the daily routine apart from journal and Bible Study.
        var counts: Counts {
            let privateFolders = BackupEntities.privateBackupFolderIDs(in: entities.noteFolders.map(\.info))
            let privateNotes = entities.notes.filter {
                !BackupEntities.isInDefaultBackup(noteKind: NoteKind(rawValue: $0.kindRaw) ?? .free, folderID: $0.folderID,
                                                  privateFolderIDs: privateFolders)
            }.count
            return Counts(tasks: tasks, notes: notes - privateNotes, habits: habits, meals: meals, friends: friends, privateNotes: privateNotes,
                          finance: financeCount, sleepNights: entities.sleepNights?.count ?? 0,
                          decks: entities.recall?.decks.count ?? 0,
                          cards: entities.recall?.cards.count ?? 0,
                          experiments: entities.experiments?.count ?? 0,
                          experimentRatings: ExperimentBackup.ratingCount(in: entities.experiments ?? []),
                          playbooks: entities.playbooks?.count ?? 0,
                          studyGoals: entities.studyGoals?.count ?? 0,
                          focusProfiles: entities.focusProfiles?.profiles.count ?? 0)
        }
    }

    /// What a file or this device holds, for the comparison before a restore. `privateNotes` are journal and Bible Study notes,
    /// the only notes a file may leave out (switch "Tagebuch und Bible Study einschließen").
    struct Counts: Equatable {
        var tasks: Int
        var notes: Int
        var habits: Int
        var meals: Int
        /// People of the friends list; the file always replaces them, a file written before the friends holds none.
        var friends: Int
        var privateNotes: Int
        /// Accounts, recurring items and planned items of the finance area; a plain file holds none.
        var finance = 0
        var sleepNights = 0
        var decks = 0
        var cards = 0
        var experiments = 0
        var experimentRatings = 0
        var experimentsUnavailable = false
        var playbooks = 0
        var studyGoals = 0
        var focusProfiles = 0
        var focusProfilesUnavailable = false
    }

    enum BackupError: Error, Equatable {
        case notABackup
        case newerVersion(Int)
        case unreadable
        case damaged
        case noFolder
        case folderUnavailable
        case writeFailed
        case recordsUnavailable
        case attachmentUnavailable
        case safetyCopyFailed
        case restoreNotStarted
        case restoreFailed
        case wakePlansUnavailable
        case wakePlansRestoreFailed
        case readingLibraryUnavailable
        case sleepHistoryUnavailable
        case experimentsUnavailable
        case playbooksUnavailable
        case decisionProtectionRequired
        case focusProfilesUnavailable
        /// The restore failed and so did putting the previous state back from the safety copy.
        case recoveryFailed
        /// The file is encrypted and neither the key of this device nor a password is available.
        case passwordRequired
        case wrongPassword
        /// Encryption is on, but the key is not in the Keychain of this iPhone (for example after a transfer to another device).
        case keyMissing
    }

    /// What the last automatic run did, for the settings page.
    enum Outcome: Equatable {
        case notDue
        case disabled
        case written(String)
        case failed(BackupError)
    }

    @ObservationIgnored private let logger = Logger(subsystem: "local.tagwerk", category: "backup")
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let saveRecoveredFinance: @MainActor (ModelContext) throws -> Void
    @ObservationIgnored private let recordSource: any BackupRecordSource
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let appVersion: String
    /// Runs after a restore, also after a failed one that put the old state back (the app files the notes into their folders).
    @ObservationIgnored private let afterRestore: @MainActor () -> Void
    /// Required when any note in the snapshot has an attachment.
    @ObservationIgnored private let attachments: NoteAttachmentStore?
    /// The key of the backup password; see `BackupKeyStore`.
    @ObservationIgnored private let keyStore: BackupKeyStore
    /// Where safety copies go when no backup folder is reachable: the app documents, as before.
    @ObservationIgnored private let localSafetyCopyDirectory: URL
    /// Device-owner authentication is shared by notes and decisions. Their lock settings remain local.
    @ObservationIgnored private let canProtectNotes: @MainActor () -> Bool
    @ObservationIgnored private let decisionsChanged: @MainActor () -> Void
    @ObservationIgnored private let books: BookLibrary?
    @ObservationIgnored private let focusProfiles: FocusProfileStore
    @ObservationIgnored private let requireSleepHistory: @MainActor () throws -> Void
    @ObservationIgnored private let wakePlansProvider: @MainActor () throws -> [WakePlan]
    @ObservationIgnored private let wakePlansRestorer: @MainActor ([WakePlan]) throws -> Void
    @ObservationIgnored private var cachedFolderBookmark: Data?
    @ObservationIgnored private var cachedFolderName: String?

    /// Whether the key of the backup password is in the Keychain of this iPhone.
    private(set) var hasKey: Bool

    init(context: ModelContext, settings: AppSettings, calendar: Calendar = .tagwerk, appVersion: String? = nil,
         now: @escaping () -> Date = Date.init, attachments: NoteAttachmentStore? = nil, keyStore: BackupKeyStore = BackupKeyStore(),
         safetyCopyDirectory: URL = BackupService.safetyCopyDirectory, canProtectNotes: @escaping @MainActor () -> Bool = { false },
         decisionsChanged: @escaping @MainActor () -> Void = {},
         books: BookLibrary? = nil, recordSource: (any BackupRecordSource)? = nil,
         focusProfiles: FocusProfileStore = FocusProfileStore(),
         requireSleepHistory: @escaping @MainActor () throws -> Void = {},
         wakePlansProvider: @escaping @MainActor () throws -> [WakePlan] = { [] },
         wakePlansRestorer: @escaping @MainActor ([WakePlan]) throws -> Void = { _ in },
         saveRecoveredFinance: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() },
         afterRestore: @escaping @MainActor () -> Void = {}) {
        self.saveRecoveredFinance = saveRecoveredFinance
        self.decisionsChanged = decisionsChanged
        self.books = books
        self.focusProfiles = focusProfiles
        self.keyStore = keyStore
        self.localSafetyCopyDirectory = safetyCopyDirectory
        self.canProtectNotes = canProtectNotes
        self.requireSleepHistory = requireSleepHistory
        self.wakePlansProvider = wakePlansProvider
        self.wakePlansRestorer = wakePlansRestorer
        self.afterRestore = afterRestore
        self.attachments = attachments
        self.context = context
        self.recordSource = recordSource ?? context
        self.settings = settings
        self.calendar = calendar
        self.now = now
        self.appVersion = appVersion ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")
        self.hasKey = keyStore.material() != nil
    }

    /// Number and total size of the attachments a full backup holds (for the backup page).
    var attachmentSummary: (count: Int, bytes: Int)? { attachments?.summary }

    /// What is on this device right now, counted like `Inspection` counts a file.
    func currentCounts() -> Counts {
        let notes = (try? context.fetch(FetchDescriptor<NoteRecord>())) ?? []
        let folders = (try? context.fetch(FetchDescriptor<NoteFolderRecord>())) ?? []
        let privateFolders = BackupEntities.privateBackupFolderIDs(in: folders.map(\.info))
        let privateNotes = notes.filter {
            !BackupEntities.isInDefaultBackup(noteKind: $0.kind, folderID: $0.folderID, privateFolderIDs: privateFolders)
        }.count
        let experiments = try? collectExperiments()
        return Counts(tasks: (try? context.fetchCount(FetchDescriptor<LocalTask>())) ?? 0, notes: notes.count - privateNotes,
                      habits: (try? context.fetchCount(FetchDescriptor<HabitRecord>())) ?? 0,
                      meals: (try? context.fetchCount(FetchDescriptor<MealRecord>())) ?? 0,
                      friends: (try? context.fetchCount(FetchDescriptor<FriendRecord>())) ?? 0, privateNotes: privateNotes,
                      finance: financeItemCount(),
                      sleepNights: (try? SleepHistoryStore(context: context).nights().count) ?? 0,
                      decks: (try? context.fetchCount(FetchDescriptor<RecallDeckRecord>())) ?? 0,
                      cards: (try? context.fetchCount(FetchDescriptor<RecallCardRecord>())) ?? 0,
                      experiments: experiments?.count ?? 0, experimentRatings: ExperimentBackup.ratingCount(in: experiments ?? []),
                      experimentsUnavailable: experiments == nil,
                      playbooks: (try? context.fetchCount(FetchDescriptor<PlaybookRecord>())) ?? 0,
                      studyGoals: (try? context.fetchCount(FetchDescriptor<StudyGoalRecord>())) ?? 0,
                      focusProfiles: focusProfiles.catalog.profiles.count, focusProfilesUnavailable: focusProfiles.unreadable)
    }

    /// The comparison only shows items. Export eligibility depends on the actual records read below.
    private func financeItemCount() -> Int {
        let accounts = (try? context.fetchCount(FetchDescriptor<FinanceAccountRecord>())) ?? 0
        let recurring = (try? context.fetchCount(FetchDescriptor<FinanceRecurringRecord>())) ?? 0
        let planned = (try? context.fetchCount(FetchDescriptor<FinancePlannedItemRecord>())) ?? 0
        return accounts + recurring + planned
    }

    // MARK: Writing a backup

    var suggestedFileName: String { BackupRules.fileName(for: now(), calendar: calendar, encrypted: settings.backupEncryptionEnabled) }

    /// Syncs the cached Keychain status after external changes (e.g. when returning to settings).
    func refreshKeyStatus() {
        hasKey = keyStore.material() != nil
    }

    /// The password is set: the key goes into the Keychain and encryption is on from now on. Older files keep the password they
    /// were written with.
    func enableEncryption(with material: BackupCrypto.KeyMaterial) throws {
        try keyStore.save(material)
        hasKey = true
        settings.backupEncryptionEnabled = true
        if settings.lastBackupError == Self.message(for: .keyMissing) { settings.lastBackupError = nil }
        try? context.save()
    }

    /// Removes the key and switches encryption off; files that exist stay as they are.
    func disableEncryption() throws {
        try keyStore.remove()
        hasKey = false
        settings.backupEncryptionEnabled = false
        if settings.lastBackupError == Self.message(for: .keyMissing) { settings.lastBackupError = nil }
        try? context.save()
    }

    /// The key for new files: `nil` while encryption is off; throws `.keyMissing` when it is on but the key is gone. A backup is
    /// never written unencrypted while the user asked for encryption.
    private func writingKey() throws -> BackupCrypto.KeyMaterial? {
        guard settings.backupEncryptionEnabled else { return nil }
        guard let material = keyStore.material() else {
            hasKey = false
            throw BackupError.keyMissing
        }
        if !hasKey { hasKey = true }
        return material
    }

    /// JSON or, with encryption on, the encrypted file, with the name that goes with it.
    func makeBackupFile(includePrivate: Bool? = nil) throws -> (data: Data, fileName: String) {
        let key = try writingKey()
        let envelope = try collectBackup(includePrivate: includePrivate, encrypted: key != nil, includeFinance: settings.financeInBackup)
        return (try encode(envelope, key: key), BackupRules.fileName(for: now(), calendar: calendar, encrypted: key != nil))
    }

    /// Plain exports and unencrypted safety copies never include financial records or decisions.
    func makeBackupData(includePrivate: Bool? = nil) throws -> Data {
        try encode(collectBackup(includePrivate: includePrivate, encrypted: false, includeFinance: false), key: nil)
    }

    private func collectBackup(includePrivate: Bool?, encrypted: Bool, includeFinance: Bool) throws -> Envelope {
        let includePrivate = includePrivate ?? settings.backupIncludesPrivateNotes
        let wakePlans: [WakePlan]
        do { wakePlans = try wakePlansProvider() }
        catch { throw BackupError.wakePlansUnavailable }
        var entities: BackupEntities
        do {
            entities = try BackupEntities(collecting: recordSource, settings: settings, includePrivate: includePrivate,
                                          includeFinance: encrypted && includeFinance, attachments: attachments, wakePlans: wakePlans)
        } catch let error as BackupError { throw error }
        catch { throw BackupError.recordsUnavailable }
        var readingLibrary: ReadingLibraryBackup?
        if encrypted {
            entities.counters = try context.backupRecords(CounterRecord.self).map(CounterRow.init)
            try CounterRow.validate(entities.counters ?? [])
            entities.sleepNights = try collectSleepHistory()
            do {
                entities.recall = try RecallStorage(context).archive
                entities.decisions = try DecisionStorage(context: context, settings: settings).archive
            } catch { throw BackupError.writeFailed }
            entities.experiments = try collectExperiments()
            entities.playbooks = try collectPlaybooks()
            do { entities.studyGoals = try StudyGoalBackup.collect(in: context) }
            catch { throw BackupError.unreadable }
            do { readingLibrary = try books?.backupMetadata() }
            catch { throw BackupError.readingLibraryUnavailable }
            do { entities.focusProfiles = try focusProfiles.portableCatalog() }
            catch { throw BackupError.focusProfilesUnavailable }
        }
        return Envelope(format: BackupRules.format, schemaVersion: BackupRules.schemaVersion, appVersion: appVersion,
                        createdAt: ISO8601DateFormatter().string(from: now()), includesPrivateNotes: includePrivate,
                        includesFinance: entities.financeSettings != nil, entities: entities, readingLibrary: readingLibrary)
    }

    private func encode(_ envelope: Envelope, key: BackupCrypto.KeyMaterial?) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(envelope)
        return try key.map { try BackupCrypto.encrypt(data, with: $0) } ?? data
    }

    private func collectPlaybooks() throws -> [PlaybookBackup] {
        do { return try PlaybookBackup.collect(in: context) }
        catch { throw BackupError.playbooksUnavailable }
    }

    private func collectSleepHistory() throws -> [SleepNightBackup] {
        do {
            try requireSleepHistory()
            return try SleepNightBackup.collect(in: context)
        } catch { throw BackupError.sleepHistoryUnavailable }
    }

    private func collectExperiments() throws -> [ExperimentBackup] {
        do { return try ExperimentBackup.collect(in: context) }
        catch { throw BackupError.experimentsUnavailable }
    }

    // MARK: Reading a backup

    /// Checks a file and decodes it. Nothing is changed. Throws `.notABackup` for other files and `.newerVersion` for files that a
    /// newer version of the app wrote.
    func inspect(_ data: Data) throws -> Inspection {
        try inspect(data, encrypted: false)
    }

    private func inspect(_ data: Data, encrypted: Bool) throws -> Inspection {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data) else { throw BackupError.notABackup }
        switch BackupRules.compatibility(format: header.format, schemaVersion: header.schemaVersion) {
        case .notABackup: throw BackupError.notABackup
        case .newerVersion(let version): throw BackupError.newerVersion(version)
        case .readable: break
        }
        guard let envelope = try? decoder.decode(Envelope.self, from: data),
              encrypted || (envelope.entities.sleepNights == nil && envelope.entities.experiments == nil
                            && envelope.entities.focusProfiles == nil && envelope.entities.playbooks == nil && envelope.entities.counters == nil && envelope.entities.studyGoals == nil) else { throw BackupError.damaged }
        let entities = envelope.entities
        if !encrypted || header.includesFinance != true {
            guard header.includesFinance != true, entities.financeSettings == nil,
                  !entities.hasFinanceRecords else { throw BackupError.damaged }
        }
        if let decisions = entities.decisions {
            guard encrypted else { throw BackupError.damaged }
            try Self.validateDecisions(decisions)
        }
        try Self.validateLearningMetadata(entities)
        if let archive = envelope.entities.recall {
            guard encrypted else { throw BackupError.damaged }
            try Self.validateRecall(archive)
        }
        if let library = envelope.readingLibrary {
            guard encrypted else { throw BackupError.damaged }
            do { try library.validate() }
            catch ReadingLibraryBackup.Failure.unsupportedVersion { throw BackupError.newerVersion(library.version) }
            catch { throw BackupError.damaged }
        }
        return Inspection(header: header, entities: envelope.entities, readingLibrary: envelope.readingLibrary)
    }

    private static func validateDecisions(_ archive: DecisionArchive) throws {
        do { _ = try archive.validatedCards() }
        catch DecisionBackup.Failure.newerVersion(let version) { throw BackupError.newerVersion(version) }
        catch { throw BackupError.damaged }
    }

    private static func validateLearningMetadata(_ entities: BackupEntities) throws {
        let decoder = JSONDecoder()
        for folder in entities.noteFolders {
            guard let data = folder.learningData else { continue }
            guard let value = try? decoder.decode(LearningFolder.self, from: data), value.version > 0 else {
                throw BackupError.damaged
            }
            guard value.version == 1 else { throw BackupError.newerVersion(value.version) }
        }
        for note in entities.notes {
            guard let data = note.learningData else { continue }
            guard let value = try? decoder.decode(LearningDocument.self, from: data), value.version > 0 else {
                throw BackupError.damaged
            }
            guard value.version == 1 else { throw BackupError.newerVersion(value.version) }
            guard value.validIdentity(for: note.text) else { throw BackupError.damaged }
        }
    }

    private static func validateRecall(_ archive: RecallArchive) throws {
        do { _ = try archive.library() }
        catch RecallArchive.Failure.unsupportedVersion(let version) where version > 1 {
            throw BackupError.newerVersion(version)
        } catch { throw BackupError.damaged }
    }

    /// Like `inspect`, for a file that may be encrypted. An encrypted file opens with the key of this device when its salt matches,
    /// otherwise with `password`; without either `.passwordRequired` is thrown. A wrong password throws `.wrongPassword`; nothing
    /// is decrypted into the store, replaced or written then.
    func inspectFile(_ data: Data, password: String? = nil) throws -> Inspection {
        guard BackupCrypto.isEncrypted(data) else { return try inspect(data) }
        guard let header = BackupCrypto.header(of: data) else { throw BackupError.damaged }
        if let key = deviceKey(for: header) { return try inspectEncrypted(data, key: key) }
        guard let password, !password.isEmpty else { throw BackupError.passwordRequired }
        return try inspectEncrypted(data, key: BackupCrypto.deriveKey(password: password, salt: header.salt, iterations: header.iterations))
    }

    /// Like `inspectFile(_:password:)` for a typed password, but the slow key derivation runs off the main actor.
    func inspectFile(_ data: Data, typedPassword: String) async throws -> Inspection {
        guard BackupCrypto.isEncrypted(data), let header = BackupCrypto.header(of: data), deviceKey(for: header) == nil, !typedPassword.isEmpty else {
            return try inspectFile(data, password: typedPassword)
        }
        let key = await Task.detached(priority: .userInitiated) {
            BackupCrypto.deriveKey(password: typedPassword, salt: header.salt, iterations: header.iterations)
        }.value
        return try inspectEncrypted(data, key: key)
    }

    /// The key of this device when its salt and iteration count are the ones of the file.
    private func deviceKey(for header: (salt: Data, iterations: Int)) -> Data? {
        let material = keyStore.material()
        let present = material != nil
        if hasKey != present { hasKey = present }
        guard let material, material.salt == header.salt, material.iterations == header.iterations else { return nil }
        return material.key
    }

    private func inspectEncrypted(_ data: Data, key: Data) throws -> Inspection {
        do {
            return try inspect(try BackupCrypto.decrypt(data, key: key), encrypted: true)
        } catch let error as BackupCrypto.CryptoError {
            switch error {
            case .wrongPassword: throw BackupError.wrongPassword
            case .unsupportedVersion(let version): throw BackupError.newerVersion(version)
            case .damaged: throw BackupError.damaged
            case .passwordTooShort: throw BackupError.unreadable
            }
        }
    }

    /// A plain safety copy deliberately excludes finance. Capture these rows with throwing fetches
    /// before replacing them, and keep the result in memory only for the duration of this restore.
    private func financeRecovery() throws -> @MainActor () throws -> Void {
        let accounts = try recordSource.backupRecords(FinanceAccountRecord.self).map(FinanceAccountBackup.init)
        let balances = try recordSource.backupRecords(FinanceBalanceRecord.self).map(FinanceBalanceBackup.init)
        let recurring = try recordSource.backupRecords(FinanceRecurringRecord.self).map(FinanceRecurringBackup.init)
        let planned = try recordSource.backupRecords(FinancePlannedItemRecord.self).map(FinancePlannedItemBackup.init)
        let goals = try recordSource.backupRecords(FinanceGoalRecord.self).map(FinanceGoalBackup.init)
        let calculations = try recordSource.backupRecords(FinanceCalculationRecord.self).map(FinanceCalculationBackup.init)
        let preferences = FinanceSettingsBackup(settings)
        return { [self] in
            // Attachment recovery can fail after deletion has already been saved. Restore these
            // tables independently, without reading or writing any attachment files.
            try clearFinanceRecords(FinanceAccountRecord.self)
            try clearFinanceRecords(FinanceBalanceRecord.self)
            try clearFinanceRecords(FinanceRecurringRecord.self)
            try clearFinanceRecords(FinancePlannedItemRecord.self)
            try clearFinanceRecords(FinanceGoalRecord.self)
            try clearFinanceRecords(FinanceCalculationRecord.self)
            // A failed save must leave the last committed rows and settings together.
            for item in accounts { context.insert(item.makeRecord()) }
            for item in balances { context.insert(item.makeRecord()) }
            for item in recurring { context.insert(item.makeRecord()) }
            for item in planned { context.insert(item.makeRecord()) }
            for item in goals { context.insert(item.makeRecord()) }
            for item in calculations { context.insert(item.makeRecord()) }
            preferences.apply(to: settings)
            try saveRecoveredFinance(context)
        }
    }

    private func clearFinanceRecords<Record: PersistentModel>(_ type: Record.Type) throws {
        for record in try context.fetch(FetchDescriptor<Record>()) { context.delete(record) }
    }

    /// The settings page writes and reopens the safety copy before starting the replacement.
    func restoreSavingSafetyCopy(_ inspection: Inspection, verifiedCopy: (Header) -> Void = { _ in }) throws {
        let data: Data
        do { data = try saveSafetyCopy() }
        catch let error as BackupError where error != .writeFailed { throw error }
        catch { throw BackupError.safetyCopyFailed }
        guard let previous = try? inspectFile(data) else { throw BackupError.safetyCopyFailed }
        verifiedCopy(previous.header)
        try replace(inspection, previous: previous.entities)
    }

    /// A separately supplied copy must still cover the current state. Never discover an incomplete
    /// or unreadable copy after the first destructive save. Without one, keep the snapshot in memory.
    func restore(_ inspection: Inspection, recoveringFrom safetyCopy: Data? = nil) throws {
        try Self.validateLearningMetadata(inspection.entities)
        let current = try collectBackup(includePrivate: true, encrypted: settings.backupEncryptionEnabled, includeFinance: true)
        if let safetyCopy {
            var comparable = current.entities
            comparable.playbooks = try comparable.playbooks?.map { try $0.canonicalized() }
            guard let copy = try? inspectFile(safetyCopy),
                  copy.header.includesPrivateNotes, copy.header.includesFinance == current.includesFinance,
                  copy.entities == comparable, copy.readingLibrary == current.readingLibrary else {
                throw BackupError.safetyCopyFailed
            }
        }
        try replace(inspection, previous: current.entities)
    }

    private func replace(_ inspection: Inspection, previous: BackupEntities) throws {
        if let metadata = inspection.readingLibrary {
            guard let books else { throw BackupError.readingLibraryUnavailable }
            do { try books.checkRestore(metadata) }
            catch is ReadingLibraryBackup.Failure { throw BackupError.damaged }
            catch { throw BackupError.readingLibraryUnavailable }
        }
        let currentDecisions: DecisionStorage?
        if let archive = inspection.entities.decisions {
            try Self.validateDecisions(archive)
            guard archive.records.isEmpty || canProtectNotes() else { throw BackupError.decisionProtectionRequired }
            do { currentDecisions = try DecisionStorage(context: context, settings: settings) }
            catch { throw BackupError.recordsUnavailable }
        } else {
            currentDecisions = nil
        }
        var undoDecisions: DecisionStorage?
        if let incoming = inspection.entities.focusProfiles {
            guard !focusProfiles.unreadable else { throw BackupError.focusProfilesUnavailable }
            do { try incoming.validateImport() } catch { throw BackupError.damaged }
        }
        var undoProfiles: (@MainActor () throws -> Void)?
        let replacesFinance = inspection.header.includesFinance == true
        let previousPlaybooks: [PlaybookBackup]?
        if let incoming = inspection.entities.playbooks {
            do { try PlaybookBackup.validate(incoming) }
            catch { throw BackupError.damaged }
            let previous = try collectPlaybooks()
            previousPlaybooks = incoming.isEmpty && previous.isEmpty ? nil : previous
        } else {
            previousPlaybooks = nil
        }
        let previousFinance: (@MainActor () throws -> Void)?
        do { previousFinance = try replacesFinance ? financeRecovery() : nil }
        catch { throw BackupError.recordsUnavailable }
        // The safety copy may be plaintext. Keep a separate in-memory undo until alarm replacement succeeds.
        let currentRecall: RecallStorage?
        if let archive = inspection.entities.recall {
            try Self.validateRecall(archive)
            do { currentRecall = try RecallStorage(context) }
            catch { throw BackupError.recordsUnavailable }
        } else {
            currentRecall = nil
        }
        var undoRecall: RecallArchive?
        // The portable focus history cannot reconstruct local draft links. Keep the same
        // records in place through both replacement and recovery, even with a plain safety copy.
        let pendingReadingIDs = books?.pendingReadingIDs
        var bookRestore: BookLibrary.MetadataRestore?
        // A device without a backup password can still open an encrypted archive.
        // Keep the protected state in memory even if its safety copy must be plain.
        let previousExperiments: [ExperimentBackup]?
        if let incoming = inspection.entities.experiments {
            let previous = try collectExperiments()
            do {
                _ = try ExperimentBackup.validated(incoming)
                try ExperimentBackup.checkIdentities(incoming, against: previous)
            } catch { throw BackupError.damaged }
            previousExperiments = previous
        } else {
            previousExperiments = nil
        }
        // Preserve protected data in memory when the device only writes plain safety copies.
        let previousCounters = try context.backupRecords(CounterRecord.self).map(CounterRow.init)
        let previousGoals: [StudyGoalBackup]?
        if let incoming = inspection.entities.studyGoals {
            do { try StudyGoalBackup.validate(incoming) }
            catch { throw BackupError.damaged }
            previousGoals = try StudyGoalBackup.collect(in: context)
        } else {
            previousGoals = nil
        }
        let previousSleep: [SleepNightBackup]?
        if let incoming = inspection.entities.sleepNights {
            do { try SleepNightBackup.validate(incoming) }
            catch { throw BackupError.damaged }
            previousSleep = try collectSleepHistory()
        } else {
            previousSleep = nil
        }
        // A rollback of staged replacements must not discard pending edits from the shared context.
        if context.hasChanges {
            do { try context.save() }
            catch { throw BackupError.restoreNotStarted }
        }
        let previousNoteLock = settings.noteLockEnabled
        let previousAnswerLanguage = settings.voiceAnswerLanguage
        let previousShoppingLanguage = settings.shoppingItemsLanguage
        var savedDeletions = false
        do {
            try inspection.entities.restore(into: context, settings: settings, replacePrivate: inspection.header.includesPrivateNotes,
                                            replaceFinance: inspection.header.includesFinance == true, attachments: attachments,
                                            pendingReadingIDs: pendingReadingIDs, didSaveDeletions: { savedDeletions = true })
            // Locked notes on a device without the protection would be open until the switch is found: the safe state is on.
            if inspection.entities.notes.contains(where: { $0.isLocked == true }), canProtectNotes() {
                settings.noteLockEnabled = true
                do {
                    try context.save()
                } catch {
                    logger.error("Saving the note lock switch after a restore failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            if let metadata = inspection.readingLibrary {
                bookRestore = try books?.stageMetadataRestore(metadata)
            }
            if let currentRecall, let archive = inspection.entities.recall {
                do { try currentRecall.save(archive) }
                catch { throw BackupError.restoreFailed }
                undoRecall = currentRecall.archive
            }
            if let currentDecisions, let archive = inspection.entities.decisions {
                do {
                    try currentDecisions.replace(with: archive.records, in: context)
                    settings.decisionsModuleEnabled = archive.decisionsModuleEnabled
                    if !archive.decisionsModuleEnabled { settings.decisionReviewNotifications = false }
                    if !archive.records.isEmpty { settings.decisionLockEnabled = true }
                    try context.save()
                } catch { throw BackupError.restoreFailed }
                undoDecisions = currentDecisions
                decisionsChanged()
            }
            if let incoming = inspection.entities.focusProfiles {
                undoProfiles = try focusProfiles.replaceCatalog(incoming)
            }
            // Commit alarms last. On failure their previous state is still live, so recovery
            // must only roll back the database and attachments, never replace the tickets again.
            if let plans = inspection.entities.wakePlans {
                do {
                    try wakePlansRestorer(plans)
                } catch {
                    throw BackupError.wakePlansRestoreFailed
                }
            }
            if let bookRestore {
                bookRestore.commit()
                books?.requestSync()
            }
            afterRestore()
        } catch {
            logger.error("Restore failed: \(error.localizedDescription, privacy: .public)")
            context.rollback()
            // Replaying the copy would delete intact rows and require rewriting their attachment files.
            guard savedDeletions else { throw BackupError.restoreNotStarted }
            var recoveryError: Error?
            if let undoDecisions {
                do { try undoDecisions.recover(in: context, settings: settings) }
                catch {
                    context.rollback()
                    recoveryError = error
                }
            }
            do { try undoProfiles?() }
            catch { recoveryError = error }
            if let undoRecall {
                do { try RecallStorage(context).save(undoRecall) }
                catch { recoveryError = error }
            }
            do { try bookRestore?.rollback() }
            catch { recoveryError = error }
            do {
                // Recover protected rows independently, even if an attachment cannot be written.
                var recovery = previous
                recovery.sleepNights = nil
                recovery.experiments = nil
                recovery.playbooks = nil
                recovery.counters = previousCounters
                recovery.studyGoals = nil
                try recovery.restore(into: context, settings: settings, replacePrivate: true,
                                     replaceFinance: false, attachments: attachments, pendingReadingIDs: pendingReadingIDs)
                // The device lock is absent from both kinds of safety copy. Only relax it
                // after the original notes have replaced every imported locked note.
                settings.noteLockEnabled = previousNoteLock
                // Recovery is not a new import. Undo language migration and device-local resets.
                settings.voiceAnswerLanguage = previousAnswerLanguage
                settings.shoppingItemsLanguage = previousShoppingLanguage
                try context.save()
            } catch {
                context.rollback()
                logger.error("Recovery from the safety copy failed: \(error.localizedDescription, privacy: .public)")
                recoveryError = error
            }
            do { try previousFinance?() }
            catch {
                context.rollback()
                recoveryError = error
            }
            if let previousExperiments {
                do {
                    try ExperimentBackup.replace(previousExperiments, in: context)
                    try context.save()
                } catch {
                    context.rollback()
                    recoveryError = error
                }
            }
            // The archive password can be supplied just for this import. A plain or damaged
            // safety copy cannot recover templates, so undo them independently from memory.
            if let previousPlaybooks {
                do {
                    try PlaybookBackup.replace(previousPlaybooks, in: context)
                    try context.save()
                } catch {
                    context.rollback()
                    recoveryError = error
                }
            }
            if let previousGoals {
                do {
                    try StudyGoalBackup.replace(previousGoals, in: context)
                    try context.save()
                } catch {
                    context.rollback()
                    recoveryError = error
                }
            }
            if let previousSleep {
                do {
                    try SleepNightBackup.replace(previousSleep, in: context)
                    try context.save()
                } catch {
                    context.rollback()
                    recoveryError = error
                }
            }
            afterRestore()
            if recoveryError != nil { throw BackupError.recoveryFailed }
            if error as? BackupError == .wakePlansRestoreFailed { throw BackupError.wakePlansRestoreFailed }
            throw BackupError.restoreFailed
        }
    }

    /// The whole current state for a safety copy: journal and Bible Study included, encrypted while encryption is on. The finance data
    /// are in it only when it is encrypted (A8); the switch of the finance backup does not leave them out, because the copy is what
    /// brings the state back after a failed restore. Throws `.keyMissing` when encryption is on but the key is gone: a copy is never
    /// written in plain text then.
    func makeSafetyCopyData() throws -> Data {
        let key = try writingKey()
        return try encode(collectBackup(includePrivate: true, encrypted: key != nil, includeFinance: true), key: key)
    }

    /// A copy of the current state in `directory`, made before a restore replaces anything.
    @discardableResult
    func writeSafetyCopy(into directory: URL) throws -> URL {
        let data = try makeSafetyCopyData()
        let store = SafetyCopyStore(localDirectory: directory, hiddenDirectory: nil, now: now, calendar: calendar)
        return directory.appendingPathComponent(try writeVerifiedCopy(data, to: store).id)
    }

    /// Writes the safety copy of the current state into the hidden folder of the backup folder (or, without one, the app documents)
    /// and returns its content, so a failed restore can put the previous state back.
    func saveSafetyCopy() throws -> Data {
        let data = try makeSafetyCopyData()
        _ = try withSafetyCopies { try writeVerifiedCopy(data, to: $0) }
        return data
    }

    /// Check the final file while its security scope is open, including after fallback and retention.
    private func writeVerifiedCopy(_ data: Data, to store: SafetyCopyStore) throws -> SafetyCopy {
        let copy = try store.write(data)
        guard try store.data(of: copy) == data else { throw BackupError.safetyCopyFailed }
        return copy
    }

    func safetyCopies() -> [SafetyCopy] {
        withSafetyCopies { store in
            store.prune()
            return store.list()
        }
    }

    func safetyCopyData(_ copy: SafetyCopy) throws -> Data {
        try withSafetyCopies { try $0.data(of: copy) }
    }

    func deleteSafetyCopy(_ copy: SafetyCopy) throws {
        // Adoption also prunes unrelated copies and may move the selected file before deletion.
        try withSafetyCopies(adoptCopies: false) { try $0.delete(copy) }
    }

    /// Whether safety copies go into the backup folder right now (otherwise they stay on this iPhone).
    var safetyCopiesAreInBackupFolder: Bool {
        withSafetyCopies { $0.storesInBackupFolder }
    }

    /// Runs `body` with a store for the safety copies. The hidden folder is `.Sicherheitskopien` in the backup folder; its security
    /// scope is open while `body` runs. Copies of the old visible folder move over as soon as the backup folder is reachable.
    private func withSafetyCopies<T>(adoptCopies: Bool = true, _ body: (SafetyCopyStore) throws -> T) rethrows -> T {
        var folder: URL?
        var scopedURL: URL?
        if let bookmark = settings.backupFolderBookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) {
                // The scope is stopped on this URL even when the folder turns out to be gone.
                if url.startAccessingSecurityScopedResource() { scopedURL = url }
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue { folder = url }
            }
        }
        defer { scopedURL?.stopAccessingSecurityScopedResource() }
        let store = SafetyCopyStore(localDirectory: localSafetyCopyDirectory,
                                    hiddenDirectory: folder?.appendingPathComponent(SafetyCopyStore.hiddenFolderName, isDirectory: true),
                                    now: now, calendar: calendar)
        guard adoptCopies else { return try body(store) }
        if localSafetyCopyDirectory.standardizedFileURL == Self.safetyCopyDirectory.standardizedFileURL {
            store.adoptLegacyCopies(from: Self.legacySafetyCopyDirectory)
        }
        store.adoptLegacyCopies(from: localSafetyCopyDirectory)
        return try body(store)
    }

    /// The internal folder for safety copies in Application Support, outside the user-visible Documents folder.
    static var safetyCopyDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sicherheitskopien", isDirectory: true)
    }

    /// Previous location in the shared Documents folder; existing copies are migrated automatically.
    static var legacySafetyCopyDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sicherungen", isDirectory: true)
    }

    // MARK: Automatic backup

    /// Remembers the folder the user picked, as a bookmark that survives restarts.
    func chooseFolder(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw BackupError.folderUnavailable
        }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let previousBookmark = settings.backupFolderBookmark
        let previousDate = settings.lastAutoBackupAt
        let previousError = settings.lastBackupError
        if previousDate != nil, !isCurrentFolder(url) { settings.lastAutoBackupAt = nil }
        settings.backupFolderBookmark = data
        settings.lastBackupError = nil
        do {
            try context.save()
        } catch {
            // Restore only the backup settings. The context may also hold unrelated edits.
            settings.backupFolderBookmark = previousBookmark
            settings.lastAutoBackupAt = previousDate
            settings.lastBackupError = previousError
            throw error
        }
        cachedFolderBookmark = data
        cachedFolderName = url.lastPathComponent
    }

    /// A renewed bookmark can have different bytes, and distinct folders can share a display name.
    private func isCurrentFolder(_ url: URL) -> Bool {
        var stale = false
        guard let bookmark = settings.backupFolderBookmark,
              let current = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            return false
        }
        let scoped = current.startAccessingSecurityScopedResource()
        defer { if scoped { current.stopAccessingSecurityScopedResource() } }
        return current.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path
    }

    var folderName: String? {
        guard let bookmark = settings.backupFolderBookmark else {
            cachedFolderBookmark = nil
            cachedFolderName = nil
            return nil
        }
        if bookmark == cachedFolderBookmark { return cachedFolderName }
        var stale = false
        let resolved = (try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale))?.lastPathComponent
        cachedFolderBookmark = bookmark
        cachedFolderName = resolved
        return resolved
    }

    /// Own backup files in the chosen folder (only names that follow the pattern of `BackupRules.isOwnFile`): their number and
    /// total size. `nil` without a folder or when the folder cannot be read.
    func folderSummary() -> (count: Int, bytes: Int)? {
        guard let bookmark = settings.backupFolderBookmark else { return nil }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        return try? AutomaticBackupStore(folder: folder).summary()
    }

    /// The status of the automatic backup for the card on the backup page.
    var status: BackupStatus {
        BackupStatus.status(autoEnabled: settings.autoBackupEnabled, hasFolder: settings.backupFolderBookmark != nil,
                            lastBackup: settings.lastAutoBackupAt, lastError: settings.lastBackupError, now: now())
    }

    func clearFolder() {
        settings.backupFolderBookmark = nil
        settings.lastAutoBackupAt = nil
        cachedFolderBookmark = nil
        cachedFolderName = nil
        settings.lastBackupError = nil
        try? context.save()
    }

    /// Writes a backup into the chosen folder when the switch is on and the last one is a day old, then removes the files beyond
    /// the current backup and the six newest other regular backup files. Errors land in `settings.lastBackupError` and block nothing.
    @discardableResult
    func runAutomaticBackupIfDue() -> Outcome {
        guard settings.autoBackupEnabled else { return .disabled }
        guard BackupRules.isDue(lastBackup: settings.lastAutoBackupAt, now: now()) else { return .notDue }
        return runAutomaticBackup()
    }

    @discardableResult
    func runAutomaticBackup() -> Outcome {
        do {
            let name = try writeToChosenFolder()
            settings.lastAutoBackupAt = now()
            settings.lastBackupError = nil
            try? context.save()
            return .written(name)
        } catch let error as BackupError {
            settings.lastBackupError = Self.message(for: error)
            try? context.save()
            return .failed(error)
        } catch {
            settings.lastBackupError = Self.message(for: .writeFailed)
            try? context.save()
            return .failed(.writeFailed)
        }
    }

    private func writeToChosenFolder() throws -> String {
        guard let bookmark = settings.backupFolderBookmark else { throw BackupError.noFolder }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            throw BackupError.folderUnavailable
        }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let (data, name) = try makeBackupFile()
        do {
            try AutomaticBackupStore(folder: folder).write(data, named: name)
        } catch {
            throw BackupError.writeFailed
        }
        if stale, let fresh = try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            settings.backupFolderBookmark = fresh
        }
        return name
    }

    // MARK: Texts

    static func message(for error: BackupError) -> String {
        switch error {
        case .notABackup: String(localized: "Das ist keine Tagwerk-Sicherung.")
        case .newerVersion: String(localized: "Diese Sicherung stammt aus einer neueren Version von Tagwerk. Aktualisiere die App und versuche es noch einmal.")
        case .unreadable: String(localized: "Die Sicherung lässt sich nicht lesen.")
        case .damaged: String(localized: "Die Sicherung ist beschädigt. Wähle eine andere Datei. Es wurde nichts geändert.")
        case .noFolder: String(localized: "Wähle zuerst einen Ordner für die automatische Sicherung.")
        case .folderUnavailable: String(localized: "Der gewählte Ordner ist nicht mehr erreichbar. Wähle ihn neu.")
        case .writeFailed: String(localized: "Die Sicherung ließ sich nicht schreiben. Prüfe den Ordner und den freien Speicher.")
        case .recordsUnavailable:
            String(localized: "Tagwerk konnte nicht alle Daten lesen. Versuche die Sicherung erneut. Es wurde nichts ersetzt.")
        case .attachmentUnavailable:
            String(localized: "Ein Notizanhang lässt sich nicht vollständig lesen. Prüfe die Anhänge in den Notizen. Es wurde nichts ersetzt.")
        case .safetyCopyFailed:
            String(localized: "Die Sicherheitskopie konnte nicht erstellt oder geprüft werden. Es wurde nichts ersetzt.")
        case .restoreNotStarted:
            String(localized: "Die Wiederherstellung konnte nicht gestartet werden. Es wurde nichts ersetzt.")
        case .wakePlansUnavailable:
            String(localized: "Die Wecker konnten nicht gelesen werden. Es wurde nichts ersetzt.")
        case .readingLibraryUnavailable:
            String(localized: "Die Buchbibliothek ist nicht bereit. Prüfe den Abgleich und offene Konflikte unter Bücher. Es wurde nichts ersetzt.")
        case .focusProfilesUnavailable: String(localized: "Die Fokusprofile konnten nicht geladen werden.")
        case .experimentsUnavailable: String(localized: "Die Experimente konnten nicht geladen werden.")
        case .playbooksUnavailable: String(localized: "Die Playbooks konnten nicht vollständig gelesen werden.")
        case .decisionProtectionRequired:
            String(localized: "Richte einen Gerätecode ein, um Entscheidungen geschützt wiederherzustellen. Es wurde nichts ersetzt.")
        case .sleepHistoryUnavailable: String(localized: "Der Schlafverlauf konnte nicht geladen oder gespeichert werden.")
        case .wakePlansRestoreFailed: String(localized: "Die Wiederherstellung ist fehlgeschlagen. Die bisherigen Wecker bleiben unverändert.")
        case .passwordRequired: String(localized: "Diese Sicherung ist mit einem Passwort verschlüsselt.")
        case .wrongPassword: String(localized: "Das Passwort stimmt nicht. Es wurde nichts geändert.")
        case .keyMissing: String(localized: "Passwort erneut eingeben: Der Schlüssel fehlt auf diesem iPhone. Öffne „Mit Passwort verschlüsseln“.")
        case .recoveryFailed: String(localized: "Die Wiederherstellung ist fehlgeschlagen. Der vorherige Stand konnte nicht vollständig zurückgeholt werden. Prüfe den Datenbestand vor dem nächsten Import.")
        case .restoreFailed: String(localized: "Die Sicherung ließ sich nicht wiederherstellen. Der vorherige Stand wurde zurückgeholt; eine Kopie steht unter „Sicherheitskopien“ in der Datensicherung.")
        }
    }
}
