import Foundation
import TagwerkCore

/// The invented GitHub issues of the UI test mode (`-TagwerkUITestGitHubTasks`), kept in memory. They are taken from the cards of the
/// demo project "Beispiel-Projekt" (`ProjectProgressSources.demo`), so the node ID, the title, the number and the state of an issue are
/// those of its card, and the issues of the board and of the task list cannot drift apart. Open issues with no assignee or with the demo
/// user among their assignees are listed. Other issues appear only on the board.
///
/// The editor offers the title and the description of an issue; the due date is shown on the cards but not edited (no reminders and no
/// planned time come into the flows these issues serve).
///
/// The completion of an issue lives here: completing or reopening it in the editor or in the task list changes what the demo board
/// shows afterwards (`reconciled`), as the project of a connected account does once it is read again.
@MainActor
final class DemoGitHubIssues {
    /// The login of the demo user.
    static let login = "melvinmng"

    private struct Issue {
        var item: TaskItem
        var completedAt: Date?
        var revision = 1
    }

    private var issues: [String: Issue] = [:]
    private var order: [String] = []
    private let now: () -> Date

    init(now: @escaping () -> Date) {
        self.now = now
    }

    var isSeeded: Bool { !issues.isEmpty }

    /// Takes one issue from every card that has a repository and a number. Seeds once: a second call changes nothing.
    func seed(from facts: [ProjectItemFact]) {
        guard !isSeeded else { return }
        for fact in facts {
            guard let repository = fact.repository, let number = fact.number,
                  let url = URL(string: "https://github.com/\(repository)/issues/\(number)") else { continue }
            let id = TaskID(source: .github, rawValue: fact.id)
            var item = TaskItem(
                id: id, title: fact.title, notes: nil, due: fact.due, priority: nil, estimateMinutes: fact.estimateMinutes,
                isCompleted: fact.state != .open, container: Self.container(of: repository), url: url, version: "1",
                editableFields: [.title, .notes, .assignees], labels: fact.labels, assignees: fact.assignees,
                statuses: [SubContainerStatus(subContainerID: "PVT_demo_tagwerk", subContainerName: "Beispiel-Projekt",
                                              current: fact.status, options: [], isWritable: true)])
            item.canToggleCompletion = item.isCompleted ? fact.canReopen : fact.canClose
            if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestGitHubStages") {
                item.editableFields.insert(.status)
                item.statuses = [SubContainerStatus(subContainerID: DemoGitHubTaskProvider.projectID,
                    subContainerName: "Beispiel-Projekt", current: fact.status,
                    options: ["Ready", "Review", "Done"], isWritable: true)]
            }
            if ProcessInfo.processInfo.arguments.contains("-TagwerkUITestGitHubNoAssignment") {
                item.editableFields.remove(.assignees)
            }
            if fact.id == "t8", ProcessInfo.processInfo.arguments.contains("-TagwerkUITestUnplannedPath") {
                item.subContainers = [TaskContainer(id: DemoGitHubTaskProvider.projectID, name: "Beispiel-Projekt", colorHex: nil)]
            }
            if fact.id == "t8", ProcessInfo.processInfo.arguments.contains("-TagwerkUITestGitHubWaiting") {
                item.blockerLogins = ["alex"]
                item.openBlockerReferences = ["demo/app#42 · Referenzlauf"]
            }
            issues[fact.id] = Issue(item: item, completedAt: fact.closedAt)
            order.append(fact.id)
        }
    }

    var containers: [TaskContainer] {
        var seen = Set<String>()
        return order.compactMap { issues[$0]?.item.container }.filter { seen.insert($0.id).inserted }
    }

    /// Open issues that are unassigned or assigned to the demo user.
    func openTasks() -> [TaskItem] {
        order.compactMap { issues[$0]?.item }.filter { !$0.isCompleted && belongsToList($0) }
    }

    /// An issue by its node ID, open or completed (a completed one is not in the task list, the board reads it from here).
    func task(rawValue: String) -> TaskItem? {
        issues[rawValue]?.item
    }

    /// Applies the fields the editor and the task list write; every write gives the issue a new version, so a stale write conflicts.
    func apply(_ edit: TaskEdit, to rawValue: String, expectedVersion: String?) throws -> TaskItem {
        guard var issue = issues[rawValue] else { throw TaskWriteError.notFound }
        if let expectedVersion, expectedVersion != issue.item.version { throw TaskWriteError.conflict(current: issue.item) }
        if case .set(let title) = edit.title { issue.item.title = title }
        if case .set(let notes) = edit.notes { issue.item.notes = notes }
        if case .set(let due) = edit.due { issue.item.due = due }
        if let status = edit.statusChanges[DemoGitHubTaskProvider.projectID] {
            issue.item.statuses[0].current = status
        }
        if case .set(let completed) = edit.isCompleted, completed != issue.item.isCompleted {
            issue.item.isCompleted = completed
            issue.item.gitHubCloseReason = completed ? edit.gitHubCloseReason : nil
            issue.completedAt = completed ? now() : nil
        }
        if case .set(let change) = edit.assignees {
            issue.item.assignees = AssigneeRules.applying(change, to: issue.item.assignees ?? [])
        }
        issue.revision += 1
        issue.item.version = String(issue.revision)
        issues[rawValue] = issue
        return issue.item
    }

    /// Completes or reopens an issue from the board (a move into or out of "Done" closes and reopens the issue).
    func setCompleted(_ completed: Bool, rawValue: String) {
        var edit = TaskEdit()
        edit.isCompleted = .set(completed)
        _ = try? apply(edit, to: rawValue, expectedVersion: nil)
    }

    /// The cards as the issues stand now. A card whose issue was completed moves to `completedColumn` and is closed; a card whose issue
    /// was reopened is open again in `reopenedColumn` (the workflow of the project sets the status when an issue is reopened). Every
    /// card gets the link of its issue, and the key of its task while the issue is an open task of the user, as the mapping of a
    /// connected project gives them.
    func reconciled(_ facts: [ProjectItemFact], layout: ProjectBoardLayout, completedColumn: ProjectBoardColumn.Key,
                    reopenedColumn: ProjectBoardColumn.Key) -> [ProjectItemFact] {
        facts.map { original in
            guard let issue = issues[original.id] else { return original }
            var fact = original
            fact.url = issue.item.url
            fact.assignees = issue.item.assignees ?? []
            fact.taskKey = !issue.item.isCompleted && belongsToList(issue.item) ? issue.item.id.key : nil
            let isClosed = fact.state != .open
            if issue.item.isCompleted != isClosed, let from = ProjectBoardRules.key(of: fact, layout: layout) {
                let move = ProjectBoardMove(fact: fact, from: from, to: issue.item.isCompleted ? completedColumn : reopenedColumn,
                                            stateChange: issue.item.isCompleted ? .close : .reopen)
                fact = ProjectBoardRules.applying(move, to: [fact], layout: layout, now: issue.completedAt ?? now()).first ?? fact
            }
            return fact
        }
    }

    private func belongsToList(_ item: TaskItem) -> Bool {
        AssigneeRules.belongsInTaskList(item.assignees ?? [], viewer: Self.login)
    }

    private static func container(of repository: String) -> TaskContainer {
        TaskContainer(id: repository, name: repository, colorHex: nil)
    }
}

/// The GitHub task source of the UI test mode: the issues of `DemoGitHubIssues`, no network and no account. Registered in the task list
/// only with `-TagwerkUITestGitHubTasks`.
@MainActor
final class DemoGitHubTaskProvider: TaskProvider {
    let source: TaskSource = .github
    let offlineSince: Date?
    private let issues: DemoGitHubIssues
    private let settings: AppSettings?
    static let projectID = "PVT_demo_tagwerk"

    init(issues: DemoGitHubIssues, settings: AppSettings? = nil) {
        self.settings = settings
        self.issues = issues
        offlineSince = ProcessInfo.processInfo.arguments.contains("-TagwerkUITestGitHubOffline") ? UITestMode.now() : nil
    }

    var login: String? { DemoGitHubIssues.login }
    func assignableUsers(in repository: String, maxAge: TimeInterval) async -> [String]? {
        [DemoGitHubIssues.login, "lea-m", "sam"]
    }

    func isListed(_ item: TaskItem) -> Bool {
        AssigneeRules.belongsInTaskList(item.assignees ?? [], viewer: DemoGitHubIssues.login)
    }

    func openTasks() async throws -> [TaskItem] {
        guard settings?.selectedProjectIDs?.contains(Self.projectID) != false else { return [] }
        return issues.openTasks()
    }

    func task(id: TaskID) async throws -> TaskItem? { issues.task(rawValue: id.rawValue) }

    func containers() async throws -> [TaskContainer] { issues.containers }

    func apply(_ edit: TaskEdit, to id: TaskID, expectedVersion: String?) async throws -> TaskItem {
        try issues.apply(edit, to: id.rawValue, expectedVersion: expectedVersion)
    }

    func create(_ draft: TaskDraft) async throws -> TaskItem {
        throw TaskWriteError.accessDenied
    }

    /// GitHub closes the issue instead of deleting it.
    func delete(_ id: TaskID, expectedVersion: String?) async throws {
        var edit = TaskEdit()
        edit.isCompleted = .set(true)
        _ = try issues.apply(edit, to: id.rawValue, expectedVersion: expectedVersion)
    }
}
