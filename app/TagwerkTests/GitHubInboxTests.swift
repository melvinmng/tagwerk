import Foundation
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct GitHubInboxTests {
    private func issue(_ number: Int, repository: String = "team/app", assignees: [String]? = [],
                       projects: [String] = ["App"], title: String? = nil) -> TaskItem {
        let statuses = projects.map {
            SubContainerStatus(subContainerID: $0, subContainerName: $0, current: "Ready", options: [], isWritable: false)
        }
        let container = TaskContainer(id: repository, name: repository, colorHex: nil)
        return TaskItem(id: TaskID(source: .github, rawValue: "\(repository)/\(number)"), title: title ?? "Test \(number)",
                        notes: nil, due: nil, priority: nil, estimateMinutes: nil, isCompleted: false, container: container,
                        url: URL(string: "https://github.com/\(repository)/issues/\(number)"), version: "v1",
                        editableFields: [.assignees], assignees: assignees, statuses: statuses)
    }

    @Test func linkedRecipientsRetainTheirGitHubHandles() {
        let list = TaskListModel(providers: [])
        list.blockerContact = { login in
            login == "lea-m" ? (id: "friend:1", name: "Lea") : nil
        }
        #expect(list.gitHubAssigneeLabel("Lea-M") == "Lea · Lea-M")
        #expect(list.gitHubAssigneeLabel("Lea-M", showAtSign: true) == "Lea · @Lea-M")
        #expect(list.gitHubAssigneeLabel("lea", showAtSign: true) == "@lea")
    }

    @Test func filtersIntersectAndSharedIssuesCountOnce() {
        let shared = issue(4, projects: ["App", "Website"])
        var doneInWebsite = issue(3, projects: ["App", "Website"])
        doneInWebsite.statuses[1].current = "Done"
        var completed = issue(5)
        completed.isCompleted = true
        var local = makeTask("Test", source: .local)
        local.assignees = []
        var jira = makeTask("Ticket", source: .jira)
        jira.assignees = []
        let web = issue(4, repository: "team/web", projects: ["Website"])
        let issues = [web, shared, issue(6, assignees: ["me"]), completed, local, jira, issue(7, assignees: nil), doneInWebsite]
        let inbox = GitHubInbox(issues: issues)
        #expect(inbox.projects.map(\.id) == ["App", "Website"])
        #expect(inbox.repositories == ["team/app", "team/web"])
        #expect(inbox.groups.flatMap(\.issues) == [doneInWebsite, shared, web])
        let filtered = GitHubInbox(issues: issues, project: inbox.projects.last, repository: "team/app")
        #expect(filtered.groups.flatMap(\.issues) == [shared])
        #expect(GitHubInbox(issues: issues, project: inbox.projects.first, repository: "team/web").groups.isEmpty)
    }

    @Test func lastAssignmentKeepsTheSelectedProjectAndRepositoryUntilReset() throws {
        let picked = try #require(GitHubInbox(issues: [issue(1)]).projects.first)
        let remaining = [issue(2, repository: "team/web", projects: ["Website"])]
        let empty = GitHubInbox(issues: remaining, project: picked, repository: "team/app")
        #expect(empty.projects.map(\.id) == ["App", "Website"])
        #expect(empty.repositories == ["team/app", "team/web"])
        #expect(empty.groups.isEmpty)
        #expect(GitHubInbox(issues: remaining).groups.flatMap(\.issues) == remaining)
    }

    @Test func searchMatchesTitleRepositoryAndExactIssueNumber() {
        let target = issue(42, repository: "team/mobile-app", projects: [], title: "Größe prüfen")
        #expect(GitHubInboxSearch("GROSSE").matches(target))
        #expect(GitHubInboxSearch("TEAM/mobile").matches(target))
        #expect(GitHubInboxSearch("  mobile PRUFEN #42\n").matches(target))
        #expect(GitHubInboxSearch("42").matches(target))
        #expect(!GitHubInboxSearch("#4").matches(target))
        #expect(!GitHubInboxSearch("mobile missing").matches(target))

        var noNumber = issue(43, title: "Mention #42")
        noNumber.url = nil
        #expect(GitHubInboxSearch("mention").matches(noNumber))
        #expect(!GitHubInboxSearch("#42").matches(noNumber))
    }

    @Test func searchIntersectsFiltersAndKeepsTheirOptionsForEmptyResults() throws {
        let target = issue(42)
        let sameNumberElsewhere = issue(42, repository: "team/web", projects: ["App", "Website"])
        let wrongNumber = issue(420)
        var doneInApp = issue(42, projects: ["App", "Website"])
        doneInApp.statuses[0].current = "Done"
        let issues = [target, sameNumberElsewhere, wrongNumber]
        let initial = GitHubInbox(issues: issues)
        let project = try #require(initial.projects.first)
        let search = GitHubInboxSearch("#42")
        let filtered = GitHubInbox(issues: issues, project: project, repository: "team/app", search: search)
        #expect(filtered.groups.flatMap(\.issues) == [target])
        let empty = GitHubInbox(issues: [doneInApp, sameNumberElsewhere, wrongNumber], project: project,
                                repository: "team/app", search: search)
        #expect(empty.groups.isEmpty)
        #expect(empty.projects == initial.projects)
        #expect(empty.repositories == initial.repositories)
        let cleared = GitHubInbox(issues: issues, project: project, repository: "team/app", search: GitHubInboxSearch(" \n"))
        #expect(cleared.groups.flatMap(\.issues) == [target, wrongNumber])
    }

    @Test func claimStaysInListAndUndoReturnsItToTheInbox() async throws {
        let original = issue(1)
        let github = FakeTaskProvider(source: .github, tasks: [original])
        github.viewerLogin = "octo"
        let list = TaskListModel(providers: [github])
        await list.reload()
        list.filter = .local
        #expect(list.unassignedIssues == [original])
        let result = try await list.assignFromInbox(original, to: "OCTO")
        #expect(list.items == [result] && list.unassignedIssues.isEmpty)
        #expect(github.appliedEdits.first?.expectedVersion == original.version)
        await list.undoInboxAssignment(result, login: "OCTO")
        #expect(list.unassignedIssues.map(\.id) == [original.id])
        #expect(github.appliedEdits.last?.expectedVersion == result.version)
    }

    @Test func confirmedHandoverRemovesOnlyTheTargetAndCanBeUndone() async throws {
        let issue = issue(1)
        let other = self.issue(2)
        let github = FakeTaskProvider(source: .github, tasks: [issue, other])
        github.viewerLogin = "octo"
        let list = TaskListModel(providers: [github])
        var removed = [TaskID]()
        var boardUpdates = [TaskID]()
        list.onAssignmentChanged = { boardUpdates.append($0) }
        list.onHandedOver = { removed.append($0) }
        await list.reload()
        let result = try await list.assignFromInbox(issue, to: "lea-m")
        #expect(removed == [issue.id])
        #expect(list.items == [other] && list.unassignedIssues == [other])
        await list.undoInboxAssignment(result, login: "lea-m")
        #expect(Set(list.unassignedIssues.map(\.id)) == [issue.id, other.id])
        #expect(boardUpdates == [issue.id, issue.id])
    }

    @Test func undoKeepsAConcurrentAssignmentAndRefreshesTheRow() async throws {
        let original = issue(1)
        let github = FakeTaskProvider(source: .github, tasks: [original])
        github.viewerLogin = "octo"
        let list = TaskListModel(providers: [github])
        await list.reload()
        let mine = try await list.assignFromInbox(original, to: "octo")
        var changed = mine
        changed.assignees = ["octo", "lea-m"]
        changed.version = "newer"
        github.conflictOnNextApply = changed
        await list.undoInboxAssignment(mine, login: "octo")
        #expect(github.appliedEdits.last?.expectedVersion == mine.version)
        #expect(github.tasks == [changed] && list.items == [changed])
        #expect(list.lastError != nil && list.unassignedIssues.isEmpty)
    }

    @Test func ignoredAssignmentNeverLooksLikeSuccessAndStaleRowsDoNotWrite() async throws {
        let original = issue(1)
        let github = FakeTaskProvider(source: .github, tasks: [original])
        github.viewerLogin = "octo"
        github.droppedAssignees = ["unknown"]
        let list = TaskListModel(providers: [github])
        await list.reload()
        await #expect(throws: TaskWriteError.failed("unknown konnte nicht zugewiesen werden.")) {
            try await list.assignFromInbox(original, to: "unknown")
        }
        let newVersion = try #require(list.unassignedIssues.first)
        await #expect(throws: TaskWriteError.conflict(current: newVersion)) {
            try await list.assignFromInbox(original, to: "octo")
        }
        #expect(github.appliedEdits.count == 1)
    }

    @Test(arguments: [false, true])
    func linkWorksWithoutAssignmentPermissionOrWhileOffline(offline: Bool) async throws {
        var original = issue(42)
        if !offline { original.editableFields = [.title] }
        let address = "https://github.com/team/app/issues/42?view=full#issuecomment-1"
        original.url = try #require(URL(string: address))
        let github = FakeTaskProvider(source: .github, tasks: [original])
        if offline { github.offlineSince = testNow() }
        let list = TaskListModel(providers: [github])
        await list.reload()

        let row = try #require(GitHubInbox(issues: list.unassignedIssues).groups.first?.issues.first)
        let actions = GitHubInbox.IssueActions(row, offline: list.sourceStates[.github]?.isOffline == true)
        #expect(!actions.canAssign)
        let link = try #require(actions.link)
        #expect(link.url.absoluteString == address)
        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        link.copy(to: pasteboard)
        #expect(pasteboard.url?.absoluteString == address)
        let failure = offline ? TaskWriteError.offline : .accessDenied
        await #expect(throws: failure) { try await list.assignFromInbox(row, to: "octo") }
        #expect(github.appliedEdits.isEmpty)
    }

    @Test func missingOrInvalidLinksDoNotAffectAssignment() {
        var row = issue(42)
        for url in [nil, URL(string: "https://github.com/team/app/pull/42"), URL(string: "https://example.org/team/app/issues/42")] {
            row.url = url
            let actions = GitHubInbox.IssueActions(row, offline: false)
            #expect(actions.link == nil)
            #expect(actions.canAssign)
        }
    }

    @Test func offlineIsReadOnlyAndVoiceOverAnnouncesBothMarkers() async {
        let original = issue(1)
        let github = FakeTaskProvider(source: .github, tasks: [original])
        github.offlineSince = testNow()
        let list = TaskListModel(providers: [github])
        await list.reload()
        #expect(list.unassignedIssues == [original])
        #expect(GitHubInbox(issues: list.unassignedIssues, search: GitHubInboxSearch("#1")).groups.flatMap(\.issues) == [original])
        await #expect(throws: TaskWriteError.offline) { try await list.assignFromInbox(original, to: "octo") }
        #expect(github.appliedEdits.isEmpty)
        let spoken = TaskRowText.accessibilityLabel(item: original, isRecurring: false, now: testNow(),
                                                    calendar: testCalendar(), waiting: "Warte auf Alex")
        #expect(spoken.contains("Unzugewiesen") && spoken.contains("Warte auf Alex"))
    }
}
