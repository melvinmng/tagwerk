import Testing
import UIKit
import TagwerkCore
@testable import Tagwerk

@MainActor
struct TaskIssueLinkTests {
    private let github = "https://github.com/octo/app/issues/42?view=full#issuecomment-123"
    private let jira = "https://team.example.invalid/browse/APP-42?focusedCommentId=123#comment-123"

    @Test(arguments: [TaskSource.github, .jira])
    func offlineReadOnlyIssueKeepsTheOriginalLink(source: TaskSource) async throws {
        var item = makeTask("Login", source: source)
        let address = source == .github ? github : jira
        item.url = try #require(URL(string: address))
        item.editableFields = []
        item.canToggleCompletion = false
        let provider = FakeTaskProvider(source: source, tasks: [item])
        provider.offlineSince = testNow()
        let model = TaskListModel(providers: [provider], now: testNow, calendar: testCalendar())
        await model.reload()

        #expect(model.sourceStates[source]?.isOffline == true)
        let cached = try #require(model.items.first)
        let link = try #require(TaskIssueLink(cached))
        #expect(link.openTitle == (source == .github ? "Auf GitHub öffnen" : "In Jira öffnen"))
        #expect(link.url.absoluteString == address)

        let pasteboard = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: pasteboard.name) }
        link.copy(to: pasteboard)
        #expect(pasteboard.url?.absoluteString == address)
        #expect(provider.appliedEdits.isEmpty)
    }

    @Test func jiraUsesTheStoredSiteAndPort() throws {
        var item = makeTask("Login", source: .jira)
        let url = try #require(URL(string: "HTTP://issues.example.invalid:8080/browse/APP-42"))
        item.url = url
        #expect(TaskIssueLink(item)?.url == url)
    }

    @Test(arguments: [TaskSource.local, .reminders])
    func nonRemoteTasksIgnoreEvenValidIssueLinks(source: TaskSource) throws {
        var item = makeTask("Login", source: source)
        for address in [github, jira] {
            item.url = try #require(URL(string: address))
            #expect(TaskIssueLink(item) == nil)
        }
    }

    @Test(arguments: [TaskSource.github, .jira])
    func missingInvalidAndMismatchedLinksAreHidden(source: TaskSource) throws {
        var item = makeTask("Login", source: source)
        #expect(TaskIssueLink(item) == nil)
        let invalid = source == .github
            ? [jira, "https://github.com/octo/app", "https://github.com/octo/app/issues/0",
               "https://github.com.example.invalid/octo/app/issues/42", "file://github.com/octo/app/issues/42"]
            : [github, "https://team.example.invalid/browse/APP", "https:///browse/APP-42",
               "https://user@team.example.invalid/browse/APP-42", "tagwerk://team.example.invalid/browse/APP-42"]
        for address in invalid + ["relative/path", "mailto:team@example.invalid"] {
            item.url = try #require(URL(string: address))
            #expect(TaskIssueLink(item) == nil, "Unexpected link for \(address)")
        }
    }
}
