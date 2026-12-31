import Foundation
import GitHubKit
import RemindersKit
import TagwerkCore

/// The Tasks entry and its destination share the same selection and membership
/// rules. Reading this snapshot never starts a provider load.
@MainActor
struct TaskInboxSnapshot {
    let environment: AppEnvironment
    private var list: TaskListModel { environment.taskList }
    private var remote: Bool { environment.modules.isEnabled(.remote) }
    private var github: (any InboxDirectory)? { remote ? list.provider(for: .github) as? any InboxDirectory : nil }
    private var jira: JiraTaskProvider? { remote ? environment.activeJiraInboxSource : nil }
    var sources: [TaskSource] {
        [TaskSource.reminders, .github, .jira].filter {
            if $0 == .reminders { return environment.reminderStore.accessState != .notDetermined }
            return remote && (list.provider(for: $0) != nil || list.sourceStates[$0] == .signedOut)
        }
    }

    var reminderLists: [ListInfo] {
        guard environment.reminderStore.accessState == .fullAccess else { return [] }
        let selected = environment.settings.selectedReminderListIDs.map(Set.init)
        return environment.reminderStore.lists().filter {
            $0.id != environment.settings.shoppingListID && (selected?.contains($0.id) ?? true)
        }
    }

    func title(_ source: TaskSource) -> String {
        switch source {
        case .reminders: String(localized: "Erinnerungen")
        case .github: "GitHub"
        case .jira: "Jira"
        case .local: String(localized: "Lokal")
        }
    }

    func warning(_ source: TaskSource) -> String? {
        if (source == .reminders && environment.reminderStore.accessState != .fullAccess)
            || (source == .jira && jira == nil) {
            return String(localized: "Kein Zugriff auf diese Quelle.")
        }
        switch list.sourceStates[source] {
        case .loaded:
            if source == .github && environment.gitHub.personalPlansUnavailable {
                return String(localized: "Persönliche GitHub-Daten konnten nicht geladen werden.")
            }
            if source == .github, let provider = github as? GitHubTaskProvider,
               let selection = environment.settings.selectedProjectIDs,
               !Set(selection).isSubset(of: provider.projects.map(\.id)) {
                return String(localized: "Die GitHub-Projekte sind noch nicht geladen.")
            }
            return source == .jira ? jira?.scopeWarning : nil
        case .offline(_, let reason):
            let message = String(localized: "Offline. Die Liste kann unvollständig sein und ist nur lesbar.")
            return reason.map { message + " " + $0 } ?? message
        case .noAccess, .signedOut: return String(localized: "Kein Zugriff auf diese Quelle.")
        case .failed(let reason): return reason
        case nil: return nil
        }
    }

    private func pending(_ source: TaskSource) -> Bool {
        list.loadingSources.contains(source) || list.sourceStates[source] == nil
            || list.pendingCompletions.contains { $0.source == source }
    }

    var loading: Bool {
        sources.contains { pending($0) }
    }

    var outside: [GitHubInboxIssue] {
        switch list.sourceStates[.github] {
        case .loaded, .offline: return (github as? GitHubTaskProvider)?.outsideProjects ?? []
        default: return []
        }
    }

    func undated(lists: [ListInfo], outside: [GitHubInboxIssue]) -> [TaskItem] {
        let selection = environment.settings.selectedProjectIDs.map(Set.init)
        let scoped = list.items.filter { item in
            switch item.id.source {
            case .jira: return jira?.isListed(item) == true
            case .github:
                // Projectless tasks come only from the verified personal snapshot.
                return item.statuses.contains { placement in
                    !GitHubMapping.isDone(placement.current) && (selection?.contains(placement.subContainerID) ?? true)
                }
            default: return true
            }
        }
        let personal = outside.filter(\.needsProject).map(\.item)
        return UndatedInbox.rows(personal + scoped, githubLogin: github?.login,
                                 jiraAccount: jira?.account.accountID, reminderLists: Set(lists.map(\.id)))
    }

    func live(_ source: TaskSource) -> Bool {
        list.sourceStates[source] == .loaded && !pending(source) && warning(source) == nil
    }
}
