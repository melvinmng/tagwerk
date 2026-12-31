import Foundation
import TagwerkCore

/// Inputs are scoped by the task providers. A start date, a waiting mark and a
/// parent deadline have no bearing on the task's own due date.
enum UndatedInbox {
    static func rows(_ tasks: [TaskItem], githubLogin: String?, jiraAccount: String?,
                     reminderLists: Set<String>) -> [TaskItem] {
        var seen = Set<TaskID>()
        return tasks.filter { item in
            guard seen.insert(item.id).inserted, !item.isCompleted, item.due == nil else { return false }
            switch item.id.source {
            case .local: return false
            case .reminders: return reminderLists.contains(item.container.id)
            case .github:
                guard let githubLogin, !githubLogin.isEmpty else { return false }
                return AssigneeRules.contains(item.assignees, githubLogin)
            case .jira:
                guard let jiraAccount, !jiraAccount.isEmpty else { return false }
                return item.assignees?.contains(jiraAccount) == true
            }
        }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id.key < $1.id.key : order == .orderedAscending
        }
    }
}
