import CryptoKit
import Foundation

/// One value per natural record key or preference. Attachment bytes travel separately.
typealias CloudRows = [String: Data]

enum CloudFailure: Error, Equatable {
    case unavailable, accountChanged, missingSnapshot, invalidData, newerVersion, conflict, changed, protectionRequired, overlappingExperiments
}

struct CloudSnapshot: Codable, Equatable {
    var version = 1
    var rows: CloudRows
    var files: [String: UUID] = [:]
    /// Remains present after the last deletion, unlike a snapshot from before playbook support.
    var playbooksVersion: Int?
    /// Persists even after the last profile is removed. Absence means the writer did not track profiles.
    var focusProfilesVersion: Int?
    /// Retain the reader floor even when the last learning item has been deleted.
    var learningVersion: Int?
    var learningAssets: LearningCloud.Manifest?

    var assetIDs: Set<UUID> {
        Set(files.values).union(learningAssets?.assets.map(\.id) ?? [])
    }

    static let learningSnapshotVersion = 7

    private struct RowHeader: Decodable {
        let version: Int?
        let learningData: Data?
    }

    static func usesLearning(_ rows: CloudRows) -> Bool {
        let decoder = JSONDecoder()
        let models = Set([RecallCardBackup.modelName, RecallDeckBackup.modelName, StudyGoalBackup.modelName])
        let notes = Set([NoteBackup.modelName, NoteFolderBackup.modelName])
        for (key, data) in rows {
            let name = String(key.prefix { $0 != "/" })
            guard models.contains(name) || notes.contains(name) else { continue }
            guard let header = try? decoder.decode(RowHeader.self, from: data) else { continue }
            if (header.version ?? 1) > 1 || header.learningData != nil { return true }
        }
        return false
    }

    func validateLearningVersion() throws {
        if version == Self.learningSnapshotVersion {
            if let learningAssets {
                guard learningVersion == LearningCloud.marker else { throw CloudFailure.newerVersion }
                try learningAssets.validate(in: self)
            } else {
                guard learningVersion == 1 else { throw CloudFailure.newerVersion }
            }
        } else {
            guard version < Self.learningSnapshotVersion, learningVersion == nil, learningAssets == nil, !Self.usesLearning(rows)
            else { throw CloudFailure.newerVersion }
        }
    }

    static func digest(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    static let combinedVersion = 5

    /// A downgraded app can inherit hashes for newer tables. If it can read their snapshot,
    /// its three-way merge can mistake missing adapters for local deletions.
    static func requiredVersion(for rows: CloudRows, tracksProfiles: Bool = false) -> Int {
        if rows.keys.contains(where: { $0.hasPrefix(CounterCloud.prefix) }) { return CounterCloud.version }
        let protectedTables = [SleepNightBackup.modelName, ExperimentBackup.modelName,
                               PlaybookBackup.modelName, StudyGoalBackup.modelName]
        var hasProfiles = tracksProfiles
        var version = 1
        for key in rows.keys {
            let name = key.prefix { $0 != "/" }
            if name == DecisionBackup.modelName { return combinedVersion }
            if FocusProfileCloud.isProfile(key) {
                hasProfiles = true
            } else if protectedTables.contains(where: { $0 == name }) {
                version = max(version, 3)
            } else if name == RecallDeckBackup.modelName || name == RecallCardBackup.modelName {
                version = max(version, 2)
            }
        }
        // The first v4 profile reader does not understand all v3 tables. An empty
        // profile catalog still needs its deletion marker and the same protection.
        guard hasProfiles else { return version }
        return version == 3 ? combinedVersion : FocusProfileCloud.snapshotVersion
    }

    /// Keep a tracked empty catalog distinct from an older writer that knew nothing about it.
    static func forSync(rows: CloudRows, tracksPlaybooks: Bool, tracksProfiles: Bool, tracksLearning: Bool = false) -> Self {
        let hasCatalog = tracksProfiles || rows.keys.contains(where: FocusProfileCloud.isProfile)
        let learning = tracksLearning || usesLearning(rows)
        let version = learning ? learningSnapshotVersion : requiredVersion(for: rows, tracksProfiles: hasCatalog)
        return Self(version: version, rows: rows, playbooksVersion: tracksPlaybooks ? 1 : nil,
                    focusProfilesVersion: hasCatalog ? FocusProfileCloud.catalogVersion : nil,
                    learningVersion: learning ? 1 : nil)
    }

    static func decode(_ data: Data) throws -> Self {
        let snapshot = try PropertyListDecoder().decode(Self.self, from: data)
        let decisions = snapshot.rows.keys.contains { $0.hasPrefix(DecisionBackup.modelName + "/") }
        // Previous writers could store sleep, experiments, playbooks and goals in v1/v2.
        // Accept interim decision snapshots, but always republish them as v5. Earlier
        // readers may recognize a different table in the same v3/v4 payload and drop decisions.
        let counters = snapshot.rows.keys.contains { $0.hasPrefix(CounterCloud.prefix) }
        try snapshot.validateLearningVersion()
        guard snapshot.version == learningSnapshotVersion || counters == (snapshot.version == CounterCloud.version)
        else { throw CloudFailure.newerVersion }
        switch snapshot.version {
        case CounterCloud.version, learningSnapshotVersion: break
        case 1 where !decisions: break
        case 2 where !decisions && snapshot.rows.keys.contains(where: { $0.hasPrefix(RecallDeckBackup.modelName + "/") }): break
        case 3 where decisions || requiredVersion(for: snapshot.rows) == 3: break
        case FocusProfileCloud.snapshotVersion: break
        case combinedVersion:
            guard requiredVersion(for: snapshot.rows, tracksProfiles: snapshot.focusProfilesVersion != nil) == combinedVersion
            else { throw CloudFailure.newerVersion }
        default: throw CloudFailure.newerVersion
        }
        try FocusProfileCloud.validateVersion(of: snapshot)
        guard !snapshot.rows.isEmpty, Set(snapshot.files.keys) == Set(snapshot.rows.keys.filter(isFile)),
              Set(snapshot.files.values).count == snapshot.files.count else { throw CloudFailure.invalidData }
        return snapshot
    }

    static func isFile(_ key: String) -> Bool { key.hasPrefix("NoteAttachmentRecord/") || key.hasPrefix("BookFile/") }
}

enum CloudChoice { case local, remote }

/// Human-readable description of a single entry that changed differently on this device and in iCloud.
struct CloudConflictItem: Identifiable, Equatable, Sendable {
    enum ChangeKind: Equatable, Sendable {
        case modified
        case deleted
    }

    let key: String
    let category: String
    let title: String
    let localState: ChangeKind
    let remoteState: ChangeKind

    var id: String { key }
}

/// Keep only fingerprints alongside the display labels. A missing digest represents a deletion.
struct CloudConflictReview: Identifiable {
    fileprivate struct Versions: Equatable {
        let local: Data?
        let remote: Data?
    }

    let id = UUID()
    let items: [CloudConflictItem]
    fileprivate let versions: [String: Versions]

    func matches(_ other: CloudConflictReview) -> Bool {
        versions == other.versions
    }
}

struct CloudResolution {
    let review: CloudConflictReview
    let choice: CloudChoice
}

/// Missing keys are deletions only relative to the last successful sync of this installation.
/// A fresh device has no such history. Only its initial preferences have a known baseline.
enum CloudMerge {
    case merged(CloudRows)
    case needsReview(CloudConflictReview)

    static func merge(local: CloudRows, remote: CloudRows, baseline: CloudRows?, defaults: CloudRows,
                      resolution: CloudResolution? = nil, linkedConflicts: Set<String> = []) -> CloudMerge {
        let base = baseline ?? defaults.mapValues(CloudSnapshot.digest)
        var merged = remote
        var conflicts: [String: CloudConflictReview.Versions] = [:]
        for key in Set(local.keys).union(remote.keys) where local[key] != remote[key] {
            let here = local[key].map(CloudSnapshot.digest)
            let there = remote[key].map(CloudSnapshot.digest)
            if !linkedConflicts.contains(key), here == base[key] { continue }
            if !linkedConflicts.contains(key), there == base[key] {
                merged[key] = local[key]
            } else {
                conflicts[key] = .init(local: here, remote: there)
            }
        }
        guard !conflicts.isEmpty else { return .merged(merged) }
        guard let resolution, resolution.review.versions == conflicts else {
            let items = CloudConflictDescriber.describe(keys: conflicts.keys.sorted(), local: local, remote: remote)
            return .needsReview(CloudConflictReview(items: items, versions: conflicts))
        }
        if resolution.choice == .local {
            for key in conflicts.keys { merged[key] = local[key] }
        }
        return .merged(merged)
    }
}

/// Extracts safe, user-facing labels for conflicting iCloud rows without exposing locked notes or financial figures.
enum CloudConflictDescriber {
    static func describe(keys: [String], local: CloudRows, remote: CloudRows) -> [CloudConflictItem] {
        keys.map { key in
            let localData = local[key]
            let remoteData = remote[key]
            let prefix = String(key.prefix { $0 != "/" })
            let suffix = key.dropFirst(prefix.count + (key.contains("/") ? 1 : 0))
            let category = categoryName(for: prefix)
            let title = extractTitle(prefix: prefix, suffix: String(suffix), localData: localData, remoteData: remoteData)
            return CloudConflictItem(
                key: key,
                category: category,
                title: title,
                localState: localData == nil ? .deleted : .modified,
                remoteState: remoteData == nil ? .deleted : .modified
            )
        }
    }

    private static func categoryName(for prefix: String) -> String {
        switch prefix {
        case "LocalTask", "LocalOccurrenceCompletion": String(localized: "Aufgabe")
        case "NoteRecord": String(localized: "Notiz")
        case DecisionBackup.modelName: String(localized: "Entscheidungen")
        case RecallDeckBackup.modelName: String(localized: "Lernstapel")
        case RecallCardBackup.modelName: String(localized: "Lernkarten")
        case "NoteFolderRecord": String(localized: "Notizordner")
        case "NoteAttachmentRecord": String(localized: "Anhang")
        case "HabitRecord", "HabitCheckRecord": String(localized: "Gewohnheit")
        case "ExperimentRecord", "ExperimentDayRecord": String(localized: "Experiment")
        case CounterRow.modelName: String(localized: "Zähler")
        case "StudyGoalRecord": String(localized: "Lernziel")
        case "SleepNightRecord": String(localized: "Schlafverlauf")
        case "PlaybookRecord": String(localized: "Playbook")
        case "RoutineDayRecord", "EveningChecklistItemRecord": String(localized: "Routine")
        case "FriendRecord", "FriendContactRecord": String(localized: "Freunde")
        case "WaitingMark": String(localized: "Warte-Vermerk")
        case "FinanceAccountRecord", "FinanceBalanceRecord", "FinanceRecurringRecord",
             "FinancePlannedItemRecord", "FinanceGoalRecord", "FinanceCalculationRecord":
            String(localized: "Finanzen")
        case "ShoppingCategory", "ShoppingAssignment": String(localized: "Einkaufsliste")
        case "BibleStudySessionRecord", "BibleReadingPlanRecord": String(localized: "Bible Study")
        case FocusProfileCloud.modelName: String(localized: "Fokusprofil")
        case "FocusSessionRecord", "FocusMarkRecord", "EffortSampleRecord": String(localized: "Fokus")
        case "WeekReflectionRecord": String(localized: "Wochenrückblick")
        case "DayAssignment", "DayOverrideRecord", "DayLunchRecord", "EventTaskLink",
             "EventAvailabilityMark", "EventMergeDecision", "EventTravelOverride",
             "EventDeadlineMark", "DeadlineEventLink", "DeadlineSuggestionDismissal",
             "ReminderEstimateRecord", "ReminderOverrideRecord", "RecurringEffortValue",
             "RecurringEffortOverride", "RecurringOccurrenceDone", "TaskLoadRecord":
            String(localized: "Planung")
        case "TaskActivityRecord": String(localized: "Projektverlauf")
        case "settings", "protection": String(localized: "Einstellung")
        default: String(localized: "Eintrag")
        }
    }

    private static func extractTitle(prefix: String, suffix: String, localData: Data?, remoteData: Data?) -> String {
        if prefix == DecisionBackup.modelName { return categoryName(for: prefix) }
        if prefix == "settings" || prefix == "protection" {
            return settingTitle(for: suffix)
        }
        // A row alone cannot establish folder protection or whether finance access is unlocked.
        if prefix == "NoteRecord", isLocked(localData) || isLocked(remoteData) {
            return String(localized: "Gesperrte Notiz")
        }
        if prefix.hasPrefix("Finance") { return String(localized: "Finanzeintrag") }
        if prefix == FocusProfileCloud.modelName { return categoryName(for: prefix) }
        if prefix == CounterRow.modelName || prefix == "StudyGoalRecord" || prefix == "SleepNightRecord" || prefix == "PlaybookRecord" || prefix.hasPrefix("Note") || prefix.hasPrefix("Experiment") || prefix.hasPrefix("Recall") {
            return categoryName(for: prefix)
        }
        if let label = firstString(in: [localData, remoteData], keys: ["title", "name", "filename", "book", "person", "dayKey", "weekKey"]) {
            return String(label.prefix(60))
        }
        return categoryName(for: prefix)
    }

    private static func isLocked(_ data: Data?) -> Bool {
        guard let data, let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return (dict["isLocked"] as? Bool) == true
    }

    private static func firstString(in blobs: [Data?], keys: [String]) -> String? {
        for data in blobs {
            guard let data, let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            for key in keys {
                if let value = dict[key] as? String {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
        }
        return nil
    }

    private static func settingTitle(for key: String) -> String {
        switch key {
        case "decisionsModuleEnabled": String(localized: "Entscheidungen")
        case "privateFolders": String(localized: "Schutz privater Ordner")
        default: key
        }
    }
}
