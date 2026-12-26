import Foundation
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

    private func node(_ id: String, assignees: [String] = [], status1: String = "Ready", status2: String = "Ready") -> String {
        let issue = Fixtures.issue(status1: status1, status2: status2, assignees: assignees)
        return String(issue.dropFirst(#"{"data":{"node":"#.count).dropLast(2)).replacingOccurrences(of: "I_1", with: id)
    }

    @Test func unassignedAcrossBoardsIsDiscoveredOnceWithAllPlacementsAndCached() async throws {
        startDiscovery()
        enqueueNodes([board("PVT_1", issues: ["I_1"], more: true), board("PVT_2", issues: ["I_1"]), "null"])
        enqueueNodes([board("PVT_1", issues: ["I_2", "I_3", "I_4", "I_5"])])
        enqueueNodes([node("I_1"), node("I_2", assignees: ["other"]), node("I_3", status1: "Done", status2: "Done"),
                      node("I_4", assignees: ["OCTO"]), "null"])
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
        enqueueNodes([node("I_1", status1: "Done"), node("I_2")])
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
        enqueueNodes([node("I_1")])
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

    @Test func releaseClaimAndHandoverUpdateTheReadCache() async throws {
        startDiscovery()
        enqueueNodes([board("PVT_1", issues: ["I_1"])])
        enqueueNodes([node("I_1")])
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
