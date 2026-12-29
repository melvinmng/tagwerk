#if DEBUG && targetEnvironment(simulator)
import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct JiraInboxTests {
    private let network = JiraFixture()
    private var issue: JiraJSON { DemoJira.Service.issue(id: "81", changes: ["assignee": .null]) }

    @Test func independentSources() {
        #expect(TasksDestination.inboxes(github: false, jira: false).isEmpty)
        #expect(TasksDestination.inboxes(github: true, jira: false) == [.gitHubInbox])
        #expect(TasksDestination.inboxes(github: false, jira: true) == [.jiraInbox])
        #expect(TasksDestination.inboxes(github: true, jira: true) == [.gitHubInbox, .jiraInbox])
    }

    @Test func noImplicitSiteSearchAndNoPersonalTaskChanges() async throws {
        let source = DemoJira.provider(transport: network)
        let mine = try await source.openTasks()
        let calls = await network.recorded().count
        let scope = try #require(source.catalog.projects.first)
        await source.inbox.load(source)
        #expect(await network.recorded().count == calls)
        let closed = DemoJira.Service.issue(id: "84", done: true, changes: ["assignee": .null])
        let unknown = DemoJira.Service.issue(id: "85", changes: ["assignee": .object([:])])
        try await network.respond("/search/jql", .issueList([issue, closed, unknown, DemoJira.Service.issue()]), method: "POST")
        await source.inbox.load(source, filter: scope.id)
        #expect(source.inbox.rows.map(\.id) == ["81"])
        #expect(source.cachedTasks == mine)
        #expect(source.record(for: TaskID(source: .jira, rawValue: "\(source.account.site.id):81")) == nil)
        let query = try #require(await network.recorded().last?.body["jql"].text)
        #expect(query.contains("assignee IS EMPTY") && query.contains("project = 10"))
        #expect(source.inbox.count(at: Date()) == nil)
        source.choose([])
        let count = await network.recorded().count
        await source.inbox.load(source, filter: scope.id)
        #expect(await network.recorded().count == count)
        #expect(source.inbox.rows.isEmpty)
    }

    @Test func deduplicatesAcrossBoardsAndProjectsAndRetainsOnlyMarkedOfflineResults() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let scopes = source.catalog.scopes.filter { $0.kind != .filter }
        source.choose(Set(scopes.map(\.id)))
        try await network.respond("/search/jql", .issueList([issue]), method: "POST")
        try await network.respond("/board/10/issue", .issueList([issue]))
        await source.inbox.load(source)
        let row = try #require(source.inbox.rows.first)
        #expect(Set(row.memberships) == Set(scopes))
        #expect(source.inbox.count(at: Date()) == 1)
        #expect(source.inbox.count(at: .distantFuture) == nil)
        #expect(source.cachedTasks.isEmpty)
        await network.disconnect()
        await source.inbox.load(source)
        #expect(source.inbox.isOffline && source.inbox.count(at: Date()) == nil)
        #expect(source.inbox.rows.count == 1 && !source.inbox.contains(row))
        source.clear()
        #expect(source.inbox.rows.isEmpty)
    }

    @Test(arguments: [true, false])
    func discardLateResponsesAfterDisconnectOrSelectionChange(disconnect: Bool) async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let project = try #require(source.catalog.projects.first)
        source.choose([project.id])
        try await network.respond("/search/jql", .issueList([issue]), method: "POST")
        await network.pause("/search/jql")
        let task = Task { await source.inbox.load(source) }
        try await network.waitForPause()
        if disconnect { source.clear() } else { source.choose([]) }
        await network.resume()
        await task.value
        #expect(source.inbox.rows.isEmpty && !source.inbox.isLoading)
        #expect(source.inbox.count(at: Date()) == nil)
    }

    @Test func boundedPagesUseThePreviousCursorOnlyOnDemand() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let project = try #require(source.catalog.projects.first)
        source.choose([project.id])
        let first = (100..<150).map { DemoJira.Service.issue(id: String($0), changes: ["assignee": .null]) }
        try await network.respond("/search/jql", .issueList(first, last: false, token: "next"), method: "POST")
        try await network.respond("/search/jql", .issueList([issue]), method: "POST")
        await source.inbox.load(source)
        #expect(source.inbox.hasMore && source.inbox.rows.count == 50)
        #expect(source.inbox.count(at: Date()) == nil)
        await source.inbox.load(source, more: true)
        #expect(await network.recorded().last?.body["nextPageToken"].text == "next")
        #expect(source.inbox.count(at: Date()) == 51)
    }

    @Test(arguments: [false, true])
    func denyReadOnlyOrAlreadyAssignedWithoutWriting(readOnly: Bool) async throws {
        let site = DemoJira.site
        let grant = readOnly ? JiraGrant(scopes: ["read:jira-work", "read:jira-user"]) : site.grant
        let scopedSite = try #require(JiraSite(id: site.id, name: site.name, url: site.url, grant: grant))
        let account = JiraAccount(site: scopedSite, accountID: "test-user", displayName: "Alex")
        let source = DemoJira.provider(transport: network, account: account)
        _ = try await source.openTasks()
        let project = try #require(source.catalog.projects.first)
        try await network.respond("/search/jql", .issueList([issue]), method: "POST")
        await source.inbox.load(source, filter: project.id)
        let row = try #require(source.inbox.rows.first)
        try await network.respond("/search/jql", .issueList([issue]), method: "POST")
        try await network.respond("/issue/81", DemoJira.Service.issue(id: "81"))
        do {
            try await source.assignFromInbox(row, to: "test-user")
            Issue.record("An unverified assignment was accepted")
        } catch { }
        #expect(await network.writes().isEmpty)
    }
}
#endif
