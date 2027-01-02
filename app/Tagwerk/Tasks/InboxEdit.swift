import TagwerkCore

/// An action opens a draft. The editor checks permissions again before committing it.
struct InboxEdit: Identifiable {
    let item: TaskItem
    var intent: Intent = .details
    var id: TaskID { item.id }

    enum Intent {
        case details, people, dueDate
        case jiraTransition(String)
        case close(GitHubCloseReason)
        case reopen, claim
        case projectStatus(project: String, option: String)
    }
}
