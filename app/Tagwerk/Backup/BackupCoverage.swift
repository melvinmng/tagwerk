import Foundation

/// Every model of the schema is either in the backup (it has a `BackupEntity` value) or named here with the reason it is not. The
/// completeness test compares both lists with `ModelContainerFactory.schema`, so a new model cannot be forgotten.
enum BackupCoverage {
    /// The reading library is a separate protected property list outside SwiftData.
    static func readingPlans(encrypted: Bool) -> String {
        encrypted
            ? String(localized: "Bücher mit Kapiteln, Leseplänen und Verlauf")
            : String(localized: "Lesepläne und Verlauf sind nur mit Backup-Passwort gesichert.")
    }

    /// Coverage is independent of the number of cards and whether the module is unlocked.
    static func decisions(encrypted: Bool) -> String {
        encrypted
            ? String(localized: "Entscheidungen mit Prüfungen und Moduleinstellung")
            : String(localized: "Entscheidungen, Prüfungen und Moduleinstellung werden nur mit Backup-Passwort gesichert.")
    }

    /// Models left out on purpose, with the reason.
    static let excluded: [String: String] = [
        "CachedGitHubIssue": "Cache of GitHub issues; loaded again after the next sync.",
        "CachedGitHubCatalog": "Cache of the GitHub projects and repositories; loaded again after the next sync.",
        "CachedProjectProgress": "Cache of the project progress of GitHub projects and repositories; loaded again after the next sync.",
        "GitHubSyncState": "Time of the last GitHub sync; belongs to the cache.",
        "PersonalIssuePlanRecord": "Personal start and due dates are tied to the verified GitHub account on this device and must not transfer to another installation.",
        "PlanSuggestionRecord": "Open suggestions of the AI planning; short-lived and re-created on request.",
        "PendingHealthDeletion": "Open deletions in Health; tied to this device's Health store.",
        "ChatThreadRecord": "The chat history with the assistant; not part of the backup by design (open question in the plan).",
        "FriendSuggestionDismissal": "Calendar suggestions the user declined; keyed by calendar event identifiers of this device, so they mean nothing on another one.",
        "ExperimentRecord": "Private questions, comparisons and conclusions stay on this device.",
        "ExperimentDayRecord": "Assignments and personal observations are local to the corresponding experiment.",
        "AppliedDayPlanRecord": "The blocks the day planner wrote for today, kept for \"Rückgängig\"; keyed by calendar event identifiers of this device and ends with the day, so it means nothing on another device.",
        "CalendarAlarmRecord": "Which calendar events got the default alarms and what they carried before; keyed by calendar identifiers of this device, so it means nothing on another one.",
    ]
}
