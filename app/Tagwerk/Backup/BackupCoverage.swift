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
        // Temporary: the six finance models get their backup types with the commit that adds the finance backup.
        "FinanceAccountRecord": "Not yet part of the backup (added with the finance backup commit).",
        "FinanceBalanceRecord": "Not yet part of the backup (added with the finance backup commit).",
        "FinanceRecurringRecord": "Not yet part of the backup (added with the finance backup commit).",
        "FinancePlannedItemRecord": "Not yet part of the backup (added with the finance backup commit).",
        "FinanceGoalRecord": "Not yet part of the backup (added with the finance backup commit).",
        "FinanceCalculationRecord": "Not yet part of the backup (added with the finance backup commit).",
        "CalendarAlarmRecord": "Which calendar events got the default alarms and what they carried before; keyed by calendar identifiers of this device, so it means nothing on another one.",
    ]
}
