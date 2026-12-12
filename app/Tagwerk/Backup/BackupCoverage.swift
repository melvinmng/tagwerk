import Foundation

/// Every model of the schema is either in the backup (it has a `BackupEntity` value) or named here with the reason it is not. The
/// completeness test compares both lists with `ModelContainerFactory.schema`, so a new model cannot be forgotten.
enum BackupCoverage {
    /// Models left out on purpose, with the reason.
    static let excluded: [String: String] = [
        "CachedGitHubIssue": "Cache of GitHub issues; loaded again after the next sync.",
        "CachedGitHubCatalog": "Cache of the GitHub projects and repositories; loaded again after the next sync.",
        "CachedProjectProgress": "Cache of the project progress of GitHub projects and repositories; loaded again after the next sync.",
        "GitHubSyncState": "Time of the last GitHub sync; belongs to the cache.",
        "PlanSuggestionRecord": "Open suggestions of the AI planning; short-lived and re-created on request.",
        "PendingHealthDeletion": "Open deletions in Health; tied to this device's Health store.",
        "ChatThreadRecord": "The chat history with the assistant; not part of the backup by design (open question in the plan).",
        "FriendSuggestionDismissal": "Calendar suggestions the user declined; keyed by calendar event identifiers of this device, so they mean nothing on another one.",
        "CalendarAlarmRecord": "Which calendar events got the default alarms and what they carried before; keyed by calendar identifiers of this device, so it means nothing on another one.",
    ]

    /// Where the finance data stand in the list "Was wird gesichert?". Shown only while the area is on or holds data, so a user who
    /// never switched it on sees nothing new.
    enum FinanceState: Equatable {
        case hidden
        /// In an encrypted backup.
        case backedUp
        /// Not in any file written now: the backup is not encrypted or the finance switch for it is off.
        case notBackedUp
    }

    static func financeState(moduleEnabled: Bool, hasData: Bool, encryptionEnabled: Bool, inBackup: Bool) -> FinanceState {
        guard moduleEnabled || hasData else { return .hidden }
        return encryptionEnabled && inBackup ? .backedUp : .notBackedUp
    }
}
