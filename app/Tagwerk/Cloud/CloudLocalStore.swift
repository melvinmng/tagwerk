import Foundation
import SwiftData

/// Builds a consistent view of the local store. A failed fetch must never look like a deletion.
/// Incoming changes are applied in one save, leaving unrelated models and their identities alone.
@MainActor
final class CloudLocalStore {
    private let context: ModelContext
    private let settings: AppSettings
    private let attachments: NoteAttachmentStore
    private let preferences = CloudPreferences()
    private let canProtect: () -> Bool
    private let encoder = JSONEncoder()
    private var tables: [String: (CloudRows) throws -> Void] = [:]
    private var rows: CloudRows = [:]
    private var fileRecords: [String: NoteAttachmentRecord] = [:]
    private var fileVersions: [URL: (date: Date, size: Int, digest: Data)] = [:]

    init(context: ModelContext, settings: AppSettings, attachments: NoteAttachmentStore, canProtect: @escaping () -> Bool) {
        self.context = context
        self.settings = settings
        self.attachments = attachments
        self.canProtect = canProtect
        encoder.outputFormatting = .sortedKeys
    }

    var modelNames: Set<String> { Set(tables.keys).union(["NoteAttachmentRecord", "AppSettings"]) }

    func defaults() throws -> CloudRows {
        let initial = AppSettings()
        initial.migrateVoiceAnswerLanguageIfNeeded()
        return try preferences.read(initial)
    }

    func read() throws -> CloudRows {
        if context.hasChanges { try context.save() }
        tables.removeAll()
        rows = try preferences.read(settings)
        if settings.noteLockEnabled && settings.noteLockPrivateFolders { rows["protection/privateFolders"] = Data([1]) }
        try table(LocalTaskBackup.self) { $0.id.uuidString }
        try table(LocalOccurrenceCompletionBackup.self) { "\($0.taskID)/\($0.revision)" }
        try table(DayAssignmentBackup.self) { $0.taskKey }
        try table(DayOverrideBackup.self) { $0.dayKey }
        try table(ReminderEstimateBackup.self) { $0.reminderID }
        try table(EventTaskLinkBackup.self) { $0.eventKey }
        try table(RecurringEffortValueBackup.self) { "\($0.reminderID)/\($0.fromYear)-\($0.fromMonth)-\($0.fromDay)" }
        try table(RecurringEffortOverrideBackup.self) { $0.key }
        try table(RecurringOccurrenceDoneBackup.self) { $0.key }
        try table(DayLunchBackup.self) { $0.dayKey }
        try table(EventAvailabilityMarkBackup.self) { $0.key }
        try table(EventMergeDecisionBackup.self) { $0.key }
        try table(EventTravelOverrideBackup.self) { $0.key }
        try table(ReminderOverrideBackup.self) { $0.key }
        try table(EventDeadlineMarkBackup.self) { $0.eventKey }
        try table(DeadlineEventLinkBackup.self) { $0.key }
        try table(DeadlineSuggestionDismissalBackup.self) { $0.eventKey }
        try table(ShoppingCategoryBackup.self) { $0.builtinKey.map { "builtin/" + $0 } ?? $0.id.uuidString }
        try table(ShoppingAssignmentBackup.self) { $0.nameKey }
        try table(NoteBackup.self) { $0.id.uuidString }
        try table(NoteFolderBackup.self) { $0.roleRaw.map { "role/" + $0 } ?? $0.id.uuidString }
        try table(BibleStudySessionBackup.self) { $0.id.uuidString }
        try table(BibleReadingPlanBackup.self) { $0.id.uuidString }
        try table(FriendBackup.self) { $0.id.uuidString }
        try table(FriendContactBackup.self) { $0.id.uuidString }
        try table(WaitingMarkBackup.self) { $0.taskKey }
        try table(FinanceAccountBackup.self) { $0.id.uuidString }
        try table(FinanceBalanceBackup.self) { $0.id.uuidString }
        try table(FinanceRecurringBackup.self) { $0.id.uuidString }
        try table(FinancePlannedItemBackup.self) { $0.id.uuidString }
        try table(FinanceGoalBackup.self) { $0.id.uuidString }
        try table(FinanceCalculationBackup.self) { $0.id.uuidString }
        try table(HabitBackup.self) { $0.id.uuidString }
        try table(HabitCheckBackup.self) { "\($0.habitID)/\($0.year)-\($0.month)-\($0.day)" }
        try table(RoutineDayBackup.self) { $0.dayKey }
        try table(EveningChecklistItemBackup.self) { $0.id.uuidString }
        try table(FocusMarkBackup.self) { "\($0.taskKey)/\($0.year)-\($0.month)-\($0.day)" }
        try table(FocusSessionBackup.self, include: { $0.outcomeRaw != nil }) { $0.id.uuidString }
        try table(EffortSampleBackup.self) { $0.id.uuidString }
        try table(WeekReflectionBackup.self) { $0.weekKey }
        try table(TaskActivityBackup.self) { $0.id.uuidString }
        try table(TaskLoadBackup.self) { $0.taskKey }
        try readFiles()
        return rows
    }

    private func table<Value: BackupEntity>(_ type: Value.Type, include: @escaping (Value) -> Bool = { _ in true },
                                             key: @escaping (Value) -> String) throws {
        let prefix = Value.modelName + "/"
        var existing: [String: Value.Record] = [:]
        var values: CloudRows = [:]
        for record in try context.fetch(FetchDescriptor<Value.Record>()) {
            let value = Value(record)
            guard include(value) else { continue }
            let name = prefix + key(value)
            guard existing[name] == nil else { throw CloudFailure.invalidData }
            existing[name] = record
            values[name] = try encoder.encode(value)
        }
        rows.merge(values) { _, value in value }
        tables[Value.modelName] = { [context, rows = values] incoming in
            for (name, record) in existing where incoming[name] != rows[name] {
                context.delete(record)
            }
            for (name, data) in incoming where data != rows[name] {
                let value = try JSONDecoder().decode(Value.self, from: data)
                guard include(value), prefix + key(value) == name else { throw CloudFailure.invalidData }
                context.insert(value.makeRecord())
            }
        }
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

    private func readFiles() throws {
        fileRecords.removeAll()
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
            rows[key] = try encoder.encode(NoteAttachmentBackup(record, data: hash))
        }
    }

    func file(for key: String) throws -> URL {
        guard let record = fileRecords[key] else { throw CloudFailure.invalidData }
        return attachments.fileURL(for: record)
    }

    func apply(_ merged: CloudRows, downloads: [String: URL]) throws {
        guard rows != merged else { return }
        let groups = Dictionary(grouping: merged.keys) { String($0.prefix { $0 != "/" }) }
        guard Set(groups.keys).subtracting(["settings", "NoteAttachmentRecord", "protection"]).isSubset(of: tables.keys) else {
            throw CloudFailure.newerVersion
        }
        var undo: [URL: Data] = [:]
        var created = Set<URL>()
        var obsolete = Set<URL>()
        do {
            try preferences.apply(merged, to: settings)
            for (name, apply) in tables {
                let keys = groups[name] ?? []
                try apply(Dictionary(uniqueKeysWithValues: keys.map { ($0, merged[$0]!) }))
            }
            // Never disable local protection because of a change made on another device.
            let protectFolders = merged["protection/privateFolders"] != nil
            let lockedNotes = try context.fetch(FetchDescriptor<NoteRecord>()).contains { $0.isLocked }
            let incomingFinance = merged.keys.contains { $0.hasPrefix("Finance") && merged[$0] != rows[$0] }
            if (protectFolders || lockedNotes || (incomingFinance && settings.financeLockEnabled)) && !canProtect() {
                throw CloudFailure.protectionRequired
            }
            if lockedNotes || protectFolders { settings.noteLockEnabled = true }
            if protectFolders { settings.noteLockPrivateFolders = true }
            for (key, record) in fileRecords where rows[key] != merged[key] {
                obsolete.insert(attachments.fileURL(for: record))
                context.delete(record)
            }
            for (key, url) in downloads {
                guard let metadata = merged[key] else { throw CloudFailure.invalidData }
                var value = try JSONDecoder().decode(NoteAttachmentBackup.self, from: metadata)
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard CloudSnapshot.digest(data) == value.data, "NoteAttachmentRecord/" + value.id.uuidString == key else {
                    throw CloudFailure.invalidData
                }
                value.data = data
                let record = value.makeRecord()
                let destination = attachments.fileURL(for: record)
                if FileManager.default.fileExists(atPath: destination.path) {
                    undo[destination] = try Data(contentsOf: destination, options: .alwaysMapped)
                } else {
                    created.insert(destination)
                }
                try attachments.write(data, for: record)
                obsolete.remove(destination)
                context.insert(record)
            }
            try context.save()
        } catch {
            context.rollback()
            attachments.removeFiles(at: Array(created))
            for (url, data) in undo { try data.write(to: url, options: [.atomic, .completeFileProtection]) }
            throw error
        }
        attachments.removeFiles(at: Array(obsolete))
        attachments.cloudFilesDidChange()
    }
}
