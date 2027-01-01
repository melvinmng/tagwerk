import Foundation
import Synchronization
import TagwerkCore
import Testing
@testable import GitHubKit

extension GitHubTaskProviderReadTests {
    private static let emptySearch = #"{"data":{"search":{"pageInfo":{"hasNextPage":false,"endCursor":null},"nodes":[]}}}"#

    private func startDiscovery() {
        transport.enqueueJSON("/graphql", Fixtures.viewerProjects)
        transport.enqueueJSON("/graphql", Self.emptySearch)
    }

    private func board(_ id: String, issues: [String], more: Bool = false) -> String {
        let cards = issues.map {
            #"{"isArchived":false,"content":{"id":"\#($0)","state":"OPEN","repository":{"isArchived":false}}}"#
        }.joined(separator: ",")
        return """
        {"id":"\(id)","closed":false,"items":{"pageInfo":{"hasNextPage":\(more),"endCursor":"NEXT"},"nodes":[
          {"isArchived":true,"content":{"id":"OLD","state":"OPEN","repository":{"isArchived":false}}},
          {"isArchived":false,"content":{"id":"CLOSED","state":"CLOSED","repository":{"isArchived":false}}},
          {"isArchived":false,"content":{"id":"ARCHIVED","state":"OPEN","repository":{"isArchived":true}}},
          {"isArchived":false,"content":null},null,\(cards)
        ]}}
        """
    }

    private func enqueueNodes(_ nodes: [String]) {
        transport.enqueueJSON("/graphql", #"{"data":{"nodes":[\#(nodes.joined(separator: ","))]}}"#)
    }

    @Test func unassignedAcrossBoardsIsDiscoveredOnceWithAllPlacementsAndCached() async throws {
        startDiscovery()
        enqueueNodes([board("PVT_1", issues: ["I_1"], more: true), board("PVT_2", issues: ["I_1"]), "null"])
        enqueueNodes([board("PVT_1", issues: ["I_2", "I_3", "I_4", "I_5"])])
        enqueueNodes([
            Fixtures.projectIssueNode(number: 1), Fixtures.projectIssueNode(number: 2, assignees: ["other"]),
            Fixtures.projectIssueNode(number: 3, status1: "Done", status2: "Done"),
            Fixtures.projectIssueNode(number: 4, assignees: ["OCTO"]), "null",
        ])
        let provider = makeProvider()
        let tasks = try await provider.openTasks()
        #expect(tasks.map(\.id.rawValue) == ["I_1", "I_4"])
        #expect(tasks.first?.isUnassignedGitHubIssue == true)
        #expect(tasks.first?.statuses.count == 2)
        #expect(Set(tasks.first?.subContainers.map(\.id) ?? []) == ["PVT_1", "PVT_2"])
        #expect(provider.defaultSelectedProjectIDs == ["PVT_1", "PVT_2"])
        #expect(transport.requests.count == 5)
        #expect(transport.requests[2].bodyString.contains("no:assignee"))
        #expect(!transport.requests[2].bodyString.contains("search("))
        let page = transport.requests[3].bodyString
        #expect(page.contains("NEXT") && page.contains("PVT_1") && !page.contains("PVT_2"))
        let details = try #require(try JSONSerialization.jsonObject(with: transport.requests[4].httpBody ?? Data()) as? [String: Any])
        let ids = (details["variables"] as? [String: [String]])?["ids"]
        #expect(ids == ["I_1", "I_2", "I_3", "I_4", "I_5"])
        #expect(makeProvider().cachedTasks == tasks)
    }

    @Test func unassignedRespectsSelectionEvenWhenOpenInOtherProjects() async throws {
        startDiscovery()
        enqueueNodes([board("PVT_1", issues: ["I_1", "I_2"])])
        enqueueNodes([Fixtures.projectIssueNode(number: 1, status1: "Done"), Fixtures.projectIssueNode(number: 2)])
        let tasks = try await makeProvider(selection: ["PVT_1"]).openTasks()
        #expect(tasks.map(\.id.rawValue) == ["I_2"])
        #expect(tasks.first?.statuses.map(\.subContainerID) == ["PVT_1"])
        #expect(!transport.requests[2].bodyString.contains("PVT_2"))
    }

    @Test func emptySelectionNeverSearchesUnscoped() async throws {
        startDiscovery()
        let tasks = try await makeProvider(selection: []).openTasks()
        #expect(tasks.isEmpty)
        #expect(transport.requests.count == 2)
    }

    @Test func recordChangesInsideOneSecondConflictBeforeAssignment() async throws {
        startDiscovery()
        enqueueNodes([board("PVT_1", issues: ["I_1"])])
        enqueueNodes([Fixtures.projectIssueNode(number: 1)])
        let provider = makeProvider()
        let issue = try #require(try await provider.openTasks().first)
        transport.enqueueJSON("/graphql", Fixtures.issue(assignees: ["lea-m"]))
        var edit = TaskEdit()
        edit.assignees = .set(AssigneeChange(add: ["octo"]))
        do {
            _ = try await provider.apply(edit, to: issue.id, expectedVersion: issue.version)
            Issue.record("The newer assignment must conflict")
        } catch TaskWriteError.conflict(let fresh) {
            #expect(fresh.assignees == ["lea-m"])
        }
        #expect(transport.requests(to: "/repos/beispiel/app/issues/1/assignees").isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func oldBoardReadCannotOverwriteConfirmedClaim() async throws {
        startDiscovery()
        enqueueNodes([board("PVT_1", issues: ["I_1"])])
        enqueueNodes([Fixtures.projectIssueNode(number: 1)])
        let provider = makeProvider()
        let issue = try #require(try await provider.openTasks().first)

        // Hold the final response of the old refresh while the user takes over the issue.
        let gate = AsyncGate()
        startDiscovery()
        enqueueNodes([board("PVT_1", issues: ["I_1"])])
        let old = #"{"data":{"nodes":[\#(Fixtures.projectIssueNode(number: 1))]}}"#
        transport.enqueue("/graphql", .gatedJSON(gate, old))
        let reading = Task { try await provider.openTasks() }
        await gate.waitUntilEntered()
        defer { Task { await gate.release() } }
        transport.enqueueJSON("/graphql", Fixtures.issue(assignees: []))
        transport.enqueueJSON("/repos/beispiel/app/issues/1/assignees", Fixtures.issuePatchOK)
        transport.enqueueJSON("/graphql", Fixtures.issue(assignees: ["octo"]))
        var edit = TaskEdit()
        edit.assignees = .set(AssigneeChange(add: ["octo"]))
        let claimed = try await provider.apply(edit, to: issue.id, expectedVersion: issue.version)
        await gate.release()
        let loaded = try await reading.value
        #expect(loaded == [claimed])
        #expect(makeProvider().cachedTasks == [claimed])
    }

    @Test func signOutForgetsInMemoryIssuesAndDiscoveredTeamBoards() async throws {
        Fixtures.enqueueAssignedIssues(on: transport)
        let provider = makeProvider()
        _ = try await provider.openTasks()
        #expect(provider.projects.contains { $0.id == "PVT_foreign" })
        provider.forgetAccount()
        cache.snapshot = nil
        #expect(provider.cachedTasks.isEmpty && provider.projects.isEmpty)
        #expect(provider.login == nil)
        startDiscovery()
        enqueueNodes([])
        _ = try await provider.openTasks()
        #expect(transport.requests.last?.bodyString.contains("PVT_foreign") == false)
    }

    @Test func releaseClaimAndHandoverUpdateTheReadCache() async throws {
        startDiscovery()
        enqueueNodes([board("PVT_1", issues: ["I_1"])])
        enqueueNodes([Fixtures.projectIssueNode(number: 1)])
        let provider = makeProvider()
        var issue = try #require(try await provider.openTasks().first)
        let path = "/repos/beispiel/app/issues/1/assignees"
        let assignments: [[String]] = [["octo"], [], ["lea-m"]]
        for people in assignments {
            transport.enqueueJSON("/graphql", Fixtures.issue(assignees: issue.assignees ?? []))
            transport.enqueueJSON(path, Fixtures.issuePatchOK)
            transport.enqueueJSON("/graphql", Fixtures.issue(assignees: people))
            var edit = TaskEdit()
            edit.assignees = .set(try #require(AssigneeRules.change(original: issue.assignees, edited: people)))
            issue = try await provider.apply(edit, to: issue.id, expectedVersion: issue.version)
            if people == ["lea-m"] {
                #expect(!provider.isListed(issue))
                #expect(makeProvider().cachedTasks.isEmpty)
            } else {
                #expect(provider.isListed(issue))
                #expect(makeProvider().cachedTasks.first?.assignees == people)
            }
        }
        #expect(transport.requests(to: path).compactMap(\.httpMethod) == ["POST", "DELETE", "POST"])
        #expect(cache.snapshot?.fetchedAt == fixedNow)
    }
}

extension GitHubAssigneeTests {
    @Test func assignableUsersIncludesEveryPageWithoutDuplicates() async throws {
        let first = (0..<100).map { #"{"login":"person-\#($0)"}"# }.joined(separator: ",")
        let path = "/repos/beispiel/app/assignees"
        transport.enqueueJSON(path, "[\(first)]")
        transport.enqueueJSON(path, #"[{"login":"Person-1"},{"login":"lea-m"}]"#)
        let users = try await makeProvider().api.assignableUsers(repository: "beispiel/app")
        #expect(users.count == 101)
        #expect(users.last == "lea-m")
        #expect(transport.requests.last?.url?.query == "per_page=100&page=2")
    }
}

extension GitHubTaskProviderReadTests {
    @Test func automaticDiscoveryAddsSharedBoardsWithoutEnumeratingRepositories() async throws {
        startDiscovery()
        enqueueNodes([])
        let source = makeProvider()
        _ = try await source.openTasks()
        #expect(!source.projects.contains { $0.id == "PVT_foreign" })
        Fixtures.enqueueAssignedIssues(on: transport)
        let tasks = try await source.openTasks()
        let shared = try #require(tasks.first { $0.id.rawValue == "I_3" })
        #expect(shared.statuses.map(\.subContainerID) == ["PVT_foreign"])
        #expect(shared.due == DueDate(year: 2026, month: 11, day: 25))
        #expect(transport.requests.count == 7)
        #expect(transport.requests.allSatisfy { $0.url?.path == "/graphql" })
        #expect(transport.requests.last?.bodyString.contains(#""includeMetadata":false"#) == true)
    }

    @Test func deselectedSharedBoardNeverExpandsTheUnassignedSearch() async throws {
        Fixtures.enqueueAssignedIssues(on: transport)
        let source = makeProvider(selection: ["PVT_1"])
        let tasks = try await source.openTasks()
        #expect(tasks.map(\.id.rawValue) == ["I_1"])
        #expect(source.projects.contains { $0.id == "PVT_foreign" })
        let request = try #require(transport.requests.last?.bodyString)
        #expect(request.contains("no:assignee") && !request.contains("PVT_foreign"))
    }

    @Test func explicitlySelectedSharedBoardSurvivesItsLastAssignmentAndCanReturnAfterRevocation() async throws {
        let source = makeProvider(selection: ["PVT_foreign"])
        let team = #"{"id":"PVT_foreign","number":4,"title":"Team","closed":false,"viewerCanUpdate":false,"fields":{"nodes":[]},"items":{"nodes":[],"pageInfo":{"hasNextPage":false}}}"#
        for entry in [team, "null", team] {
            startDiscovery()
            enqueueNodes([entry])
            let tasks = try await source.openTasks()
            #expect(tasks.isEmpty)
            let project = source.projects.first { $0.id == "PVT_foreign" }
            #expect((project != nil) == (entry == team))
            #expect(project?.canWrite != true)
            #expect(transport.requests.last?.bodyString.contains(#""includeMetadata":true"#) == true)
        }
        #expect(transport.requests.count == 9)
    }

    @Test func revokedDuringDiscoveryDropsThePlacementAndDoesNotInventAPersonalIssue() async throws {
        Fixtures.enqueueAssignedIssues(on: transport, unassigned: #"{"data":{"nodes":[null]}}"#)
        let source = makeProvider(selection: ["PVT_foreign"])
        let tasks = try await source.openTasks()
        #expect(tasks.isEmpty && source.outsideProjects.isEmpty)
        #expect(!source.projects.contains { $0.id == "PVT_foreign" })
        #expect(cache.snapshot?.records.map(\.issueID) == ["I_1"])
    }

    @Test func partialRateLimitPreservesCacheButAccountMismatchCannotReuseIt() async throws {
        let clock = Mutex(fixedNow)
        let source = makeProvider(now: { clock.withLock { $0 } })
        Fixtures.enqueueAssignedIssues(on: transport)
        let first = try await source.openTasks()
        startDiscovery()
        transport.enqueueJSON("/graphql", #"{"errors":[{"type":"RATE_LIMITED","message":"Slow down"}],"data":{"nodes":[null,null,null]}}"#)
        let offline = try await source.openTasks()
        #expect(offline == first && source.offlineReason == "Slow down")
        let calls = transport.requests.count
        let throttled = try await source.openTasks()
        #expect(throttled == first && transport.requests.count == calls)
        clock.withLock { $0.addTimeInterval(60) }
        startDiscovery()
        transport.enqueueJSON("/graphql", #"{"data":{"viewer":{"id":"U2","login":"another"},"nodes":[]}}"#)
        await #expect(throws: TaskWriteError.accessDenied) { try await source.openTasks() }
        #expect(source.cachedTasks.isEmpty && source.projects.isEmpty)
        #expect(cache.snapshot?.records.isEmpty == true)
    }

    @Test(.timeLimit(.minutes(1))) func logoutDuringBoardLookupDiscardsLateDiscovery() async throws {
        let source = makeProvider()
        let gate = AsyncGate()
        transport.enqueueJSON("/graphql", Fixtures.viewerProjects)
        transport.enqueueJSON("/graphql", Fixtures.assignedPage1)
        transport.enqueueJSON("/graphql", Fixtures.assignedPage2)
        transport.enqueue("/graphql", .gatedJSON(gate, Fixtures.noUnassigned))
        let reading = Task { try await source.openTasks() }
        await gate.waitUntilEntered()
        source.forgetAccount()
        await gate.release()
        let tasks = try await reading.value
        #expect(tasks.isEmpty && source.projects.isEmpty && source.login == nil)
        #expect(cache.snapshot == nil)
    }
}
