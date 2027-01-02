import Foundation
import SwiftData
import TagwerkCore
import UniformTypeIdentifiers

/// Builds a consistent view of the local store. A failed fetch must never look like a deletion.
/// Incoming changes are applied in one save, leaving unrelated models and their identities alone.
@MainActor
final class CloudLocalStore {
    private struct TableAdapter {
        let modelName: String
        let read: () throws -> CloudRows
        let apply: (_ previous: CloudRows, _ incoming: CloudRows) throws -> Void
    }

    private let context: ModelContext
    private let settings: AppSettings
    private let attachments: NoteAttachmentStore
    let focusProfiles: FocusProfileStore
    private var lastProfiles: FocusProfileCatalog?
    private let preferences = CloudPreferences()
    private let canProtect: () -> Bool
    private let decisionsChanged: () -> Void
    private let requireSleepHistory: () throws -> Void
    private let encoder = JSONEncoder()
    private var adapters: [String: TableAdapter] = [:]
    private var cachedTableRows: [String: CloudRows] = [:]
    private var cachedPreferenceRows: CloudRows = [:]
    private var cachedFileRows: CloudRows = [:]
    private var rows: CloudRows = [:]
    private var fileRecords: [String: NoteAttachmentRecord] = [:]
    private var fileVersions: [URL: (date: Date, size: Int, digest: Data)] = [:]

    /// When change tracking is enabled (via `CloudSync.observe`), only dirty tables are re-fetched on `read()`.
    // Only valid during our own synchronous save when didSave omits identifiers.
    private(set) var savingEntityNames: Set<String>?
    private var tracksChanges = false
    private var dirtyAll = true
    private var dirtyPreferences = true
    private var dirtyFiles = true
    private var dirtyTables: Set<String> = []

    /// Diagnostic counters for tests verifying incremental reads.
    private(set) var tableFetchCount = 0

    init(context: ModelContext, settings: AppSettings, attachments: NoteAttachmentStore,
         decisionsChanged: @escaping () -> Void = {},
         focusProfiles: FocusProfileStore = FocusProfileStore(),
         requireSleepHistory: @escaping () throws -> Void = {}, canProtect: @escaping () -> Bool) {
        self.context = context
        self.settings = settings
        self.attachments = attachments
        self.canProtect = canProtect
        self.decisionsChanged = decisionsChanged
        self.focusProfiles = focusProfiles
        self.requireSleepHistory = requireSleepHistory
        encoder.outputFormatting = .sortedKeys
        registerTables()
    }

    /// SwiftData entities only. The profile catalog has its own atomic file.
    var modelNames: Set<String> { Set(adapters.keys).union(["NoteAttachmentRecord", "AppSettings", ExperimentBackup.dayModelName]) }

    var hasPendingLocalChanges: Bool {
        !tracksChanges || dirtyAll || dirtyPreferences || dirtyFiles || !dirtyTables.isEmpty || context.hasChanges
            || focusProfiles.unreadable || (try? focusProfiles.portableCatalog()) != lastProfiles
    }

    func enableChangeTracking() {
        tracksChanges = true
    }

    func markAllDirty() {
        dirtyAll = true
        dirtyPreferences = true
        dirtyFiles = true
        dirtyTables.removeAll()
    }

    /// Marks only the synced tables that match `entityNames`. Returns `true` when at least one synced entity was affected.
    @discardableResult
    func markDirty(entityNames: Set<String>) -> Bool {
        var affected = false
        for name in entityNames {
            if name == "AppSettings" {
                dirtyPreferences = true
                affected = true
            } else if name == "NoteAttachmentRecord" {
                dirtyFiles = true
                affected = true
            } else if name == ExperimentBackup.dayModelName {
                dirtyTables.insert(ExperimentBackup.modelName)
                affected = true
            } else if adapters[name] != nil {
                dirtyTables.insert(name)
                affected = true
            }
        }
        return affected
    }

    func defaults() throws -> CloudRows {
        let initial = AppSettings()
        initial.migrateVoiceAnswerLanguageIfNeeded()
        return try preferences.read(initial)
    }

    var requiredPreferenceKeys: Set<String> {
        preferences.requiredKeys
    }

    func read(forceFullRefresh: Bool = false) throws -> CloudRows {
        do { try requireSleepHistory() } catch { throw CloudFailure.invalidData }
        let profiles: FocusProfileCatalog?
        do { profiles = try focusProfiles.portableCatalog() }
        catch { throw CloudFailure.invalidData }
        if context.hasChanges {
            let pending = pendingEntityNames()
            if pending.isEmpty {
                markAllDirty()
            } else {
                markDirty(entityNames: pending)
                savingEntityNames = pending
            }
            defer { savingEntityNames = nil }
            try context.save()
        }

        let full = forceFullRefresh || !tracksChanges || dirtyAll || cachedTableRows.count < adapters.count
        if full || dirtyPreferences {
            var prefs = try preferences.read(settings)
            if settings.noteLockEnabled && settings.noteLockPrivateFolders {
                prefs["protection/privateFolders"] = Data([1])
            }
            cachedPreferenceRows = prefs
            dirtyPreferences = false
        }

        let tablesToRead: [String] = full ? Array(adapters.keys) : Array(dirtyTables)
        for name in tablesToRead {
            guard let adapter = adapters[name] else { continue }
            cachedTableRows[name] = try adapter.read()
            tableFetchCount += 1
        }
        dirtyTables.removeAll()

        if full || dirtyFiles {
            cachedFileRows = try readFiles()
            dirtyFiles = false
        }
        dirtyAll = false

        var combined = cachedPreferenceRows
        for tableRows in cachedTableRows.values {
            combined.merge(tableRows) { _, value in value }
        }
        combined.merge(cachedFileRows) { _, value in value }
        if let profiles {
            combined.merge(try FocusProfileCloud.rows(for: profiles)) { _, value in value }
        }
        lastProfiles = profiles
        rows = combined
        return combined
    }

    private func pendingEntityNames() -> Set<String> {
        var names: Set<String> = []
        for model in context.insertedModelsArray { names.insert(String(describing: type(of: model))) }
        for model in context.changedModelsArray { names.insert(String(describing: type(of: model))) }
        for model in context.deletedModelsArray { names.insert(String(describing: type(of: model))) }
        return names
    }

    private func registerTables() {
        register(LocalTaskBackup.self) { $0.id.uuidString }
        register(LocalOccurrenceCompletionBackup.self) { "\($0.taskID)/\($0.revision)" }
        register(DayAssignmentBackup.self) { $0.taskKey }
        register(DayOverrideBackup.self) { $0.dayKey }
        register(ReminderEstimateBackup.self) { $0.reminderID }
        register(EventTaskLinkBackup.self) { $0.eventKey }
        register(RecurringEffortValueBackup.self) { "\($0.reminderID)/\($0.fromYear)-\($0.fromMonth)-\($0.fromDay)" }
        register(RecurringEffortOverrideBackup.self) { $0.key }
        register(RecurringOccurrenceDoneBackup.self) { $0.key }
        register(DayLunchBackup.self) { $0.dayKey }
        register(EventAvailabilityMarkBackup.self) { $0.key }
        register(EventMergeDecisionBackup.self) { $0.key }
        register(EventTravelOverrideBackup.self) { $0.key }
        register(ReminderOverrideBackup.self) { $0.key }
        register(EventDeadlineMarkBackup.self) { $0.eventKey }
        register(DeadlineEventLinkBackup.self) { $0.key }
        register(DeadlineSuggestionDismissalBackup.self) { $0.eventKey }
        register(ShoppingCategoryBackup.self) { $0.builtinKey.map { "builtin/" + $0 } ?? $0.id.uuidString }
        register(ShoppingAssignmentBackup.self) { $0.nameKey }
        register(NoteBackup.self) { $0.id.uuidString }
        register(NoteFolderBackup.self) { $0.roleRaw.map { "role/" + $0 } ?? $0.id.uuidString }
        register(BibleStudySessionBackup.self) { $0.id.uuidString }
        register(BibleReadingPlanBackup.self) { $0.id.uuidString }
        register(FriendBackup.self) { $0.id.uuidString }
        register(FriendContactBackup.self) { $0.id.uuidString }
        register(WaitingMarkBackup.self) { $0.taskKey }
        register(FinanceAccountBackup.self) { $0.id.uuidString }
        register(FinanceBalanceBackup.self) { $0.id.uuidString }
        register(FinanceRecurringBackup.self) { $0.id.uuidString }
        register(FinancePlannedItemBackup.self) { $0.id.uuidString }
        register(FinanceGoalBackup.self) { $0.id.uuidString }
        register(FinanceCalculationBackup.self) { $0.id.uuidString }
        register(CounterRow.self) { $0.id.uuidString }
        register(HabitBackup.self) { $0.id.uuidString }
        register(HabitCheckBackup.self) { "\($0.habitID)/\($0.year)-\($0.month)-\($0.day)" }
        register(RoutineDayBackup.self) { $0.dayKey }
        register(EveningChecklistItemBackup.self) { $0.id.uuidString }
        register(FocusMarkBackup.self) { "\($0.taskKey)/\($0.year)-\($0.month)-\($0.day)" }
        register(FocusSessionBackup.self, include: { $0.outcomeRaw != nil }) { $0.id.uuidString }
        register(EffortSampleBackup.self) { $0.id.uuidString }
        register(WeekReflectionBackup.self) { $0.weekKey }
        register(TaskActivityBackup.self) { $0.id.uuidString }
        register(TaskLoadBackup.self) { $0.taskKey }
        register(RecallDeckBackup.self) { $0.id.uuidString }
        register(RecallCardBackup.self) { $0.id.uuidString }
        registerDecisions()
        registerSleepHistory()
        registerStudyGoals()
        registerPlaybooks()
        registerExperiments()
    }

    private func registerExperiments() {
        let name = ExperimentBackup.modelName
        let read: () throws -> CloudRows = { [context, encoder] in
            do {
                var rows: CloudRows = [:]
                for value in try ExperimentBackup.collect(in: context) {
                    rows[name + "/" + value.id.uuidString] = try encoder.encode(value)
                }
                return rows
            } catch { throw CloudFailure.invalidData }
        }
        adapters[name] = TableAdapter(modelName: name, read: read, apply: { [context] previous, incoming in
            guard previous != incoming else { return }
            // The experiment writer saves in a separate context, including during downloads.
            guard try read() == previous else { throw CloudFailure.changed }
            let values = try Self.experiments(from: incoming)
            do { try ExperimentBackup.replace(values, in: context) }
            catch { throw CloudFailure.invalidData }
        })
    }

    /// Reject mismatched keys and detached day rows before publishing a merged snapshot.
    static func experiments(from rows: CloudRows) throws -> [ExperimentBackup] {
        let prefix = ExperimentBackup.modelName + "/"
        let days = ExperimentBackup.dayModelName
        guard rows[ExperimentBackup.modelName] == nil, rows[days] == nil else { throw CloudFailure.invalidData }
        do {
            let values = try rows.compactMap { key, data -> ExperimentBackup? in
                guard !key.hasPrefix(days + "/") else { throw CloudFailure.invalidData }
                guard key.hasPrefix(prefix) else { return nil }
                let value = try JSONDecoder().decode(ExperimentBackup.self, from: data)
                guard prefix + value.id.uuidString == key else { throw CloudFailure.invalidData }
                return value
            }
            _ = try ExperimentBackup.validated(values)
            return values
        } catch ExperimentBackup.Failure.overlappingPlans {
            throw CloudFailure.overlappingExperiments
        } catch { throw CloudFailure.invalidData }
    }

    private func registerPlaybooks() {
        let name = PlaybookBackup.modelName
        let read: () throws -> CloudRows = { [context, encoder] in
            var rows: CloudRows = [:]
            do {
                for value in try PlaybookBackup.collect(in: context) {
                    rows[name + "/" + value.id.uuidString] = try encoder.encode(value)
                }
            } catch { throw CloudFailure.invalidData }
            return rows
        }
        adapters[name] = TableAdapter(modelName: name, read: read, apply: { [context] previous, incoming in
            guard previous != incoming else { return }
            // A draft may have been committed in a separate context during a download.
            guard try read() == previous else { throw CloudFailure.changed }
            try PlaybookBackup.replace(Self.playbooks(from: incoming), in: context) { id in
                let key = name + "/" + id.uuidString
                return previous[key] != incoming[key]
            }
        })
    }

    /// Reject mismatched keys and unrecognized fields before republishing any remote bytes.
    static func playbooks(from rows: CloudRows) throws -> [PlaybookBackup] {
        let prefix = PlaybookBackup.modelName + "/"
        guard rows[PlaybookBackup.modelName] == nil else { throw CloudFailure.invalidData }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let decoder = JSONDecoder()
        return try rows.compactMap { key, data in
            guard key.hasPrefix(prefix) else { return nil }
            guard let value = try? decoder.decode(PlaybookBackup.self, from: data),
                  prefix + value.id.uuidString == key,
                  try encoder.encode(value) == data else { throw CloudFailure.invalidData }
            return value
        }
    }

    private func registerStudyGoals() {
        let name = StudyGoalBackup.modelName
        let read: () throws -> CloudRows = { [context] in
            do {
                let goals = try StudyGoalBackup.collect(in: context)
                return Dictionary(uniqueKeysWithValues: goals.map { ($0.cloudKey, $0.payload) })
            } catch StudyGoalArchive.Failure.unsupportedVersion {
                throw CloudFailure.newerVersion
            } catch { throw CloudFailure.invalidData }
        }
        adapters[name] = TableAdapter(modelName: name, read: read, apply: { [context] previous, incoming in
            guard previous != incoming else { return }
            // A review can be saved before the deferred didSave observer marks the table dirty.
            guard try read() == previous else { throw CloudFailure.changed }
            try StudyGoalBackup.replace(Self.studyGoals(from: incoming), in: context)
        })
    }

    @discardableResult
    static func studyGoals(from rows: CloudRows) throws -> [StudyGoalBackup] {
        do { return try StudyGoalBackup.decodeRows(rows) }
        catch StudyGoalArchive.Failure.unsupportedVersion { throw CloudFailure.newerVersion }
        catch { throw CloudFailure.invalidData }
    }

    private func registerDecisions() {
        let name = DecisionBackup.modelName
        adapters[name] = TableAdapter(modelName: name, read: { [context, settings] in
            do {
                let current = try DecisionStorage(context: context, settings: settings)
                return try DecisionCloud.rows(for: current.archive.records)
            } catch DecisionStoreError.unsupportedVersion {
                throw CloudFailure.newerVersion
            } catch { throw CloudFailure.invalidData }
        }, apply: { [context, settings] previous, incoming in
            guard previous != incoming else { return }
            let current = try DecisionStorage(context: context, settings: settings)
            guard try DecisionCloud.rows(for: current.archive.records) == previous else { throw CloudFailure.changed }
            try current.replace(with: DecisionCloud.records(in: incoming), in: context)
        })
    }

    /// Check before a conditional publish as well as at the final local commit.
    func requiresDecisionProtection(for merged: CloudRows) throws -> Bool {
        let incoming = merged.contains { key, data in key.hasPrefix(DecisionCloud.prefix) && rows[key] != data }
        if incoming && !canProtect() { throw CloudFailure.protectionRequired }
        return incoming
    }

    private func registerSleepHistory() {
        let name = SleepNightBackup.modelName
        let read: () throws -> CloudRows = { [context, encoder] in
            var rows: CloudRows = [:]
            for value in try SleepNightBackup.collect(in: context) {
                rows[name + "/" + value.night.id.uuidString] = try encoder.encode(value)
            }
            return rows
        }
        adapters[name] = TableAdapter(modelName: name, read: read, apply: { [context] previous, incoming in
            guard previous != incoming else { return }
            // A timer can end while the sync awaits a download, before its save
            // notification invalidates the incremental cache.
            guard try read() == previous else { throw CloudFailure.changed }
            do {
                let values = try Self.sleepNights(from: incoming)
                try SleepNightBackup.replace(values, in: context)
            } catch { throw CloudFailure.invalidData }
        })
    }

    /// Check imported rows before a merge can republish them alongside unrelated local changes.
    static func sleepNights(from rows: CloudRows) throws -> [SleepNightBackup] {
        let prefix = SleepNightBackup.modelName + "/"
        guard rows[SleepNightBackup.modelName] == nil else { throw CloudFailure.invalidData }
        let values = try rows.compactMap { key, data -> SleepNightBackup? in
            guard key.hasPrefix(prefix) else { return nil }
            let value = try JSONDecoder().decode(SleepNightBackup.self, from: data)
            guard prefix + value.night.id.uuidString == key else { throw CloudFailure.invalidData }
            return value
        }
        do { try SleepNightBackup.validate(values) } catch { throw CloudFailure.invalidData }
        return values
    }

    private func register<Value: BackupEntity>(_ type: Value.Type, include: @escaping (Value) -> Bool = { _ in true },
                                               key: @escaping (Value) -> String) {
        let prefix = Value.modelName + "/"
        adapters[Value.modelName] = TableAdapter(
            modelName: Value.modelName,
            read: { [context, encoder] in
                var seen: Set<String> = []
                var values: CloudRows = [:]
                for record in try context.fetch(FetchDescriptor<Value.Record>()) {
                    let value = Value(record)
                    guard include(value) else { continue }
                    let name = prefix + key(value)
                    guard seen.insert(name).inserted else { throw CloudFailure.invalidData }
                    values[name] = try encoder.encode(value)
                }
                return values
            },
            apply: { [context] previous, incoming in
                guard previous != incoming else { return }
                var existing: [String: Value.Record] = [:]
                for record in try context.fetch(FetchDescriptor<Value.Record>()) {
                    let value = Value(record)
                    guard include(value) else { continue }
                    let name = prefix + key(value)
                    existing[name] = record
                }
                for (name, record) in existing where incoming[name] != previous[name] {
                    context.delete(record)
                }
                for (name, data) in incoming where data != previous[name] {
                    let value = try JSONDecoder().decode(Value.self, from: data)
                    guard include(value), prefix + key(value) == name else { throw CloudFailure.invalidData }
                    context.insert(value.makeRecord())
                }
            }
        )
    }

    /// The app seeds system folders and built-in categories with new UUIDs. Adopt the existing
    /// cloud identities on first contact and redirect local children to the corresponding parent.
    func aligned(with remote: CloudRows) throws -> CloudRows {
        var local = rows
        var aliases: [UUID: UUID] = [:]
        let decoder = JSONDecoder()
        for (key, data) in rows {
            guard let other = remote[key], data != other else { continue }
            if key.hasPrefix("NoteFolderRecord/role/") {
                let folder = try decoder.decode(NoteFolderBackup.self, from: data)
                let cloud = try decoder.decode(NoteFolderBackup.self, from: other)
                aliases[folder.id] = cloud.id
                local[key] = other
            } else if key.hasPrefix("ShoppingCategory/builtin/") {
                let category = try decoder.decode(ShoppingCategoryBackup.self, from: data)
                let cloud = try decoder.decode(ShoppingCategoryBackup.self, from: other)
                aliases[category.id] = cloud.id
                local[key] = other
            }
        }
        guard !aliases.isEmpty else { return local }
        for (key, data) in local {
            if key.hasPrefix("NoteRecord/") {
                var value = try decoder.decode(NoteBackup.self, from: data)
                if let id = value.folderID, let new = aliases[id] { value.folderID = new; local[key] = try encoder.encode(value) }
            } else if key.hasPrefix("NoteFolderRecord/") {
                var value = try decoder.decode(NoteFolderBackup.self, from: data)
                if let id = value.parentID, let new = aliases[id] { value.parentID = new; local[key] = try encoder.encode(value) }
            } else if key.hasPrefix("ShoppingAssignment/") {
                var value = try decoder.decode(ShoppingAssignmentBackup.self, from: data)
                if let id = value.categoryID, let new = aliases[id] { value.categoryID = new; local[key] = try encoder.encode(value) }
            }
        }
        return local
    }

    private func readFiles() throws -> CloudRows {
        fileRecords.removeAll()
        var result: CloudRows = [:]
        for record in try context.fetch(FetchDescriptor<NoteAttachmentRecord>()) {
            let key = "NoteAttachmentRecord/" + record.id.uuidString
            guard fileRecords[key] == nil else { throw CloudFailure.invalidData }
            fileRecords[key] = record
            let url = attachments.fileURL(for: record)
            let info = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            guard let date = info.contentModificationDate, info.fileSize == record.byteCount else { throw CloudFailure.invalidData }
            let hash: Data
            if let cached = fileVersions[url], cached.date == date, cached.size == record.byteCount {
                hash = cached.digest
            } else {
                hash = CloudSnapshot.digest(try Data(contentsOf: url, options: .mappedIfSafe))
                fileVersions[url] = (date, record.byteCount, hash)
            }
            result[key] = try encoder.encode(NoteAttachmentBackup(record, data: hash))
        }
        return result
    }

    func file(for key: String) throws -> URL {
        guard let record = fileRecords[key] else { throw CloudFailure.invalidData }
        return attachments.fileURL(for: record)
    }

    /// Keep a detached history hidden when its source is deleted. A surviving image can never
    /// be reassigned to another note or substituted underneath an existing mask.
    static func validateLearning(in rows: CloudRows) throws {
        let library = try RecallCloud.library(in: rows)
        let decoder = JSONDecoder()
        let imageOwners = Set(library.cards.compactMap { $0.learning?.occlusion == nil ? nil : $0.source?.id })
        var linkedImages: [UUID: Set<UUID>] = [:]
        var files: [UUID: NoteAttachmentBackup] = [:]
        for (key, data) in rows {
            if key.hasPrefix(NoteAttachmentBackup.modelName + "/") {
                let file = try decoder.decode(NoteAttachmentBackup.self, from: data)
                guard key == NoteAttachmentBackup.modelName + "/" + file.id.uuidString, file.data.count == 32
                else { throw CloudFailure.invalidData }
                files[file.id] = file
            } else if key.hasPrefix(NoteBackup.modelName + "/") {
                let note = try decoder.decode(NoteBackup.self, from: data)
                guard key == NoteBackup.modelName + "/" + note.id.uuidString else { throw CloudFailure.invalidData }
                if imageOwners.contains(note.id) { linkedImages[note.id] = MarkdownText.attachmentIDs(in: note.text) }
                if let metadata = note.learningData {
                    let document = try decoder.decode(LearningDocument.self, from: metadata)
                    guard document.version == 1 else { throw CloudFailure.newerVersion }
                    guard document.digest.count == 32, Set(document.lines.map(\.id)).count == document.lines.count
                    else { throw CloudFailure.invalidData }
                }
            } else if key.hasPrefix(NoteFolderBackup.modelName + "/") {
                let folder = try decoder.decode(NoteFolderBackup.self, from: data)
                let suffix = folder.roleRaw.map { "role/" + $0 } ?? folder.id.uuidString
                guard key == NoteFolderBackup.modelName + "/" + suffix else { throw CloudFailure.invalidData }
                if let metadata = folder.learningData {
                    guard try decoder.decode(LearningFolder.self, from: metadata).version == 1
                    else { throw CloudFailure.newerVersion }
                }
            }
        }
        for card in library.cards {
            guard let media = card.learning?.occlusion else { continue }
            guard let owner = card.source?.id else { throw CloudFailure.invalidData }
            guard let file = files[media.attachmentID] else {
                // Removing a link and its bytes is valid. A surviving reference must resolve.
                if linkedImages[owner]?.contains(media.attachmentID) == true { throw CloudFailure.invalidData }
                continue
            }
            guard linkedImages[owner] != nil, file.noteID == owner, file.data == media.digest,
                  file.companionOfID == nil,
                  (file.roleRaw ?? "").isEmpty || file.roleRaw == NoteAttachmentStore.Role.drawing.rawValue,
                  UTType(file.typeIdentifier)?.conforms(to: .image) == true else { throw CloudFailure.invalidData }
        }
    }

    /// Check downloads before conditional publication, and again at the local transaction boundary.
    static func checkedAttachment(_ key: String, metadata: Data, at url: URL) throws -> NoteAttachmentBackup {
        var value = try JSONDecoder().decode(NoteAttachmentBackup.self, from: metadata)
        guard key == NoteAttachmentBackup.modelName + "/" + value.id.uuidString,
              let count = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              count <= NoteAttachmentStore.maximumFileBytes else { throw CloudFailure.invalidData }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        guard bytes.count == count, CloudSnapshot.digest(bytes) == value.data else { throw CloudFailure.invalidData }
        value.data = bytes
        return value
    }

    /// SwiftData would upsert an imported history record over an open session with the same UUID.
    func checkFocusHistory(in incoming: CloudRows) throws {
        let prefix = FocusSessionBackup.modelName + "/"
        let changes = incoming.filter { $0.key.hasPrefix(prefix) && rows[$0.key] != $0.value }
        guard !changes.isEmpty else { return }
        let open = try context.fetch(FetchDescriptor<FocusSessionRecord>(predicate: #Predicate { $0.outcomeRaw == nil }))
        let reserved = Set(open.map(\.id))
        for (key, data) in changes {
            let session = try JSONDecoder().decode(FocusSessionBackup.self, from: data)
            guard session.outcomeRaw != nil, key == prefix + session.id.uuidString, !reserved.contains(session.id),
                  try encoder.encode(session) == data else { throw CloudFailure.invalidData }
        }
    }

    func apply(_ merged: CloudRows, downloads: [String: URL]) throws {
        guard rows != merged else { return }
        guard try focusProfiles.portableCatalog() == lastProfiles else { throw CloudFailure.changed }
        let previousProfiles = lastProfiles ?? FocusProfileCatalog()
        let profiles = try FocusProfileCloud.catalog(in: merged, keepingOrderOf: previousProfiles)
        try checkFocusHistory(in: merged)
        try Self.validateLearning(in: merged)
        let required = merged.keys.filter { CloudSnapshot.isFile($0) && merged[$0] != rows[$0] }
        guard Set(required) == Set(downloads.keys) else { throw CloudFailure.invalidData }
        let protectDecisions = try requiresDecisionProtection(for: merged)
        let changedDecisions = rows[DecisionCloud.preference] != merged[DecisionCloud.preference]
            || protectDecisions || rows.keys.contains { $0.hasPrefix(DecisionCloud.prefix) && merged[$0] == nil }
        let groups = Dictionary(grouping: merged.keys) { String($0.prefix { $0 != "/" }) }
        let separateGroups: Set<String> = ["settings", "NoteAttachmentRecord", "protection", FocusProfileCloud.modelName]
        guard Set(groups.keys).subtracting(separateGroups).isSubset(of: adapters.keys) else {
            throw CloudFailure.newerVersion
        }
        var undoProfiles: (@MainActor () throws -> Void)?
        var undo: [URL: Data] = [:]
        var created = Set<URL>()
        var obsolete = Set<URL>()
        do {
            try preferences.apply(merged, to: settings)
            for (name, adapter) in adapters {
                let keys = groups[name] ?? []
                let incoming = Dictionary(uniqueKeysWithValues: keys.map { ($0, merged[$0]!) })
                try adapter.apply(cachedTableRows[name] ?? [:], incoming)
            }
            // Never disable local protection because of a change made on another device.
            let protectFolders = merged["protection/privateFolders"] != nil
            let lockedNotes = try context.fetch(FetchDescriptor<NoteRecord>()).contains { $0.isLocked }
            let incomingFinance = merged.keys.contains { $0.hasPrefix("Finance") && merged[$0] != rows[$0] }
            if (protectFolders || lockedNotes || (incomingFinance && settings.financeLockEnabled)) && !canProtect() {
                throw CloudFailure.protectionRequired
            }
            if lockedNotes || protectFolders { settings.noteLockEnabled = true }
            if protectDecisions { settings.decisionLockEnabled = true }
            if protectFolders { settings.noteLockPrivateFolders = true }
            for (key, record) in fileRecords where rows[key] != merged[key] {
                obsolete.insert(attachments.fileURL(for: record))
                context.delete(record)
            }
            for (key, url) in downloads {
                guard let metadata = merged[key] else { throw CloudFailure.invalidData }
                let value = try Self.checkedAttachment(key, metadata: metadata, at: url)
                let record = value.makeRecord()
                let destination = attachments.fileURL(for: record)
                if FileManager.default.fileExists(atPath: destination.path) {
                    undo[destination] = try Data(contentsOf: destination, options: .alwaysMapped)
                } else {
                    created.insert(destination)
                }
                try attachments.write(value.data, for: record)
                obsolete.remove(destination)
                context.insert(record)
            }
            if profiles != previousProfiles {
                undoProfiles = try focusProfiles.replaceCatalog(profiles)
            }
            try context.save()
        } catch {
            context.rollback()
            markAllDirty()
            attachments.removeFiles(at: Array(created))
            var recoveryFailure: Error?
            do { try undoProfiles?() } catch { recoveryFailure = error }
            for (url, data) in undo {
                do { try data.write(to: url, options: [.atomic, .completeFileProtection]) }
                catch { recoveryFailure = error }
            }
            if let recoveryFailure { throw recoveryFailure }
            throw error
        }
        if changedDecisions { decisionsChanged() }
        attachments.removeFiles(at: Array(obsolete))
        attachments.cloudFilesDidChange()
        markAllDirty()
    }
}
