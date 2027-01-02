#if DEBUG && targetEnvironment(simulator)
import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct JiraInboxTests {
    private let network = JiraFixture()
    private var issue: JiraJSON { DemoJira.Service.issue(id: "81", changes: ["assignee": .null]) }

    @Test func unassignedNavigationSharesOnlyTheSameScopeAndManualRefreshPassesThrough() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let inbox = source.inbox
        await inbox.refreshForNavigation(source)
        let fetched = try #require(inbox.fetchedAt)
        let calls = await network.recorded().count
        await inbox.refreshForNavigation(source, now: fetched.addingTimeInterval(60))
        #expect(await network.recorded().count == calls)
        await inbox.refreshForNavigation(source, manual: true)
        #expect(await network.recorded().count == calls + 1)
        let project = try #require(source.catalog.projects.first)
        await inbox.refreshForNavigation(source, filter: project.id)
        #expect(inbox.filter == project.id)
        #expect(await network.recorded().count == calls + 2)
        source.choose([project.id], persist: false)
        await inbox.refreshForNavigation(source)
        #expect(await network.recorded().count == calls + 3)
    }

    @Test(arguments: [true, false])
    func simulatorInboxChecksTheRequestedIssueAndConfirmsTheWrite(claim: Bool) async throws {
        let source = DemoJira.provider(transport: DemoJira.Service(inbox: true))
        _ = try await source.openTasks()
        await source.inbox.load(source)
        let row = try #require(source.inbox.rows.first)
        #expect(row.id == "81")
        if claim {
            try await source.assignFromInbox(row, to: source.account.accountID)
        } else {
            let record = try await source.fresh(row.taskID, requireUnassigned: true)
            let action = try #require(record.transitions.first)
            try await source.transitionFromInbox(row, action: action, inputs: [:])
        }
        let result = try await source.fresh(row.taskID)
        #expect(result.done == !claim)
        #expect(result.assignee?.id == (claim ? source.account.accountID : nil))
        _ = try await source.openTasks()
        await source.inbox.load(source)
        #expect(source.inbox.count(at: Date()) == 0)
    }

    @Test func independentSources() {
        #expect(TasksDestination.inboxes(github: false, jira: false).isEmpty)
        #expect(TasksDestination.inboxes(github: true, jira: false) == [.gitHubInbox])
        #expect(TasksDestination.inboxes(github: false, jira: true) == [.jiraInbox])
        #expect(TasksDestination.inboxes(github: true, jira: true) == [.gitHubInbox, .jiraInbox])
    }

    @Test func entryDistinguishesInitialFilteredStaleFailedAndCompleteWithoutRequestingData() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let inbox = source.inbox
        let calls = await network.recorded().count
        #expect(inbox.entry(at: Date(), lastSync: nil, live: true) == .check)
        #expect(await network.recorded().count == calls)
        await inbox.load(source)
        let date = try #require(inbox.fetchedAt)
        #expect(inbox.entry(at: date, lastSync: nil, live: true) == .hidden)
        #expect(inbox.entry(at: date.addingTimeInterval(301), lastSync: nil, live: true) == .check)
        #expect(inbox.entry(at: date, lastSync: date.addingTimeInterval(1), live: true) == .check)
        #expect(inbox.entry(at: date, lastSync: nil, live: false) == .check)
        let project = try #require(source.catalog.projects.first)
        await inbox.load(source, filter: project.id)
        #expect(inbox.entry(at: Date(), lastSync: nil, live: true) == .check)
        try await network.respond("/search/jql", .issueList([issue]), method: "POST")
        await inbox.load(source)
        #expect(inbox.entry(at: Date(), lastSync: nil, live: true) == .populated(1))
        await network.disconnect()
        await inbox.load(source)
        #expect(inbox.entry(at: Date(), lastSync: nil, live: false) == .populated(nil))
        await network.disconnect(false)
        try await network.respond("/search/jql", method: "POST", status: 403)
        await inbox.load(source)
        #expect(inbox.failure == .access)
        #expect(inbox.entry(at: Date(), lastSync: nil, live: true) == .check)
        await inbox.load(source)
        #expect(inbox.entry(at: Date(), lastSync: nil, live: true) == .hidden)
    }

    @Test func noImplicitSiteSearchAndNoPersonalTaskChanges() async throws {
        let source = DemoJira.provider(transport: network)
        let mine = try await source.openTasks()
        let calls = await network.recorded().count
        let scope = try #require(source.catalog.projects.first)
        await source.inbox.load(source)
        let automatic = await network.recorded().dropFirst(calls)
        #expect(automatic.count == 1)
        #expect(automatic.first?.body["jql"].text == "(assignee IS EMPTY AND statusCategory != Done) AND project = 10")
        #expect(source.inbox.count(at: Date()) == 0)
        #expect(source.cachedTasks == mine)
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

    @Test func automaticIncludesPagedProjectsWithoutAssignedWorkAndKeepsManualRestrictions() async throws {
        let source = DemoJira.provider(transport: network)
        let second = JiraJSON.object(["id": .string("11"), "name": .string("Team"), "key": .string("TEAM")])
        try await network.respond("/project/search", .object(["values": .array([DemoJira.Service.project]), "isLast": .bool(false)]))
        try await network.respond("/project/search", .object(["values": .array([second]), "isLast": .bool(true)]))
        let mine = try await source.openTasks()
        let other = issue.replacing("fields", with: issue["fields"].replacing("project", with: second))
            .replacing("key", with: .string("TEAM-81"))
        try await network.respond("/search/jql", .issueList([other, other]), method: "POST")
        await source.inbox.load(source)
        let project = try #require(source.catalog.projects.last)
        #expect(source.catalog.projects.count == 2)
        #expect(await network.recorded().last?.body["jql"].text == "(project in (10,11) AND assignee IS EMPTY AND statusCategory != Done)")
        #expect(source.inbox.rows.map(\.id) == ["81"])
        #expect(source.inbox.rows.first?.memberships == [project])
        #expect(source.cachedTasks == mine)
        source.choose([project.id])
        try await network.respond("/search/jql", .issueList([issue, other]), method: "POST")
        await source.inbox.load(source)
        #expect(source.inbox.rows.map(\.key) == ["TEAM-81"])
        #expect(await network.recorded().last?.body["jql"].text?.contains("project = 11") == true)
        source.choose([])
        let count = await network.recorded().count
        await source.inbox.load(source)
        #expect(await network.recorded().count == count)
        #expect(source.inbox.fetchedAt == nil && source.inbox.failure == nil)
    }

    @Test(arguments: [200, 403, 500])
    func missingDirectoryIsNeverAnEmptyInbox(status: Int) async throws {
        let source = DemoJira.provider(transport: network)
        try await network.respond("/project/search", .object(["values": .array([]), "isLast": .bool(true)]), status: status)
        try await network.respond("/search/jql", .issueList([]), method: "POST")
        _ = try await source.openTasks()
        let calls = await network.recorded().count
        await source.inbox.load(source)
        #expect(await network.recorded().count == calls)
        #expect(source.inbox.count(at: Date()) == nil)
        let expected: JiraFailure? = status == 200 ? nil : (status == 403 ? .access : .incomplete)
        #expect(source.inbox.failure == expected)
    }

    @Test func deniedManualScopeRetainsItsErrorAndDoesNotFallBackToAllProjects() async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        let scope = try #require(source.catalog.scopes.first { $0.kind == .filter })
        try await network.respond("/search/jql", method: "POST", status: 403)
        await source.inbox.load(source, filter: scope.id)
        #expect(source.inbox.failure == .access)
        #expect(source.inbox.filter == scope.id)
        #expect(source.inbox.rows.isEmpty && source.inbox.fetchedAt == nil)
        #expect(await network.recorded().last?.body["jql"].text?.contains("filter = 10") == true)
    }

    @Test(arguments: [true, false])
    func inboxWorkflowRechecksRightsBeforePosting(allowed: Bool) async throws {
        let source = DemoJira.provider(transport: network)
        _ = try await source.openTasks()
        for _ in 0..<2 { try await network.respond("/search/jql", .issueList([issue]), method: "POST") }
        await source.inbox.load(source)
        let row = try #require(source.inbox.rows.first)
        let steps = DemoJira.Service.actions(done: false)
        let action = try #require(JiraTransition.available(steps.values ?? [], expanded: true).first)
        if !allowed { try await network.respond("/mypermissions", .object(["permissions": .object([:])])) }
        try await network.respond("/issue/81/transitions", .object(["transitions": steps]))
        try await network.respond("/issue/81", issue)
        if !allowed {
            do {
                try await source.transitionFromInbox(row, action: action, inputs: [:])
                Issue.record("A transition without permission succeeded")
            } catch {}
            #expect(await network.writes().isEmpty)
            return
        }
        try await network.respond("/issue/81/transitions", method: "POST", status: 204)
        try await network.respond("/issue/81/transitions", .object(["transitions": .array([])]))
        try await network.respond("/issue/81", DemoJira.Service.issue(id: "81", done: true, changes: ["assignee": .null]))
        try await source.transitionFromInbox(row, action: action, inputs: [:])
        let writes = await network.writes()
        #expect(writes.count == 1)
        #expect(writes.first?.body == .object(["transition": .object(["id": .string("21")])]))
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
