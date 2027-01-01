import Foundation
import Testing
import TagwerkCore
@testable import GitHubKit

@MainActor
private final class PersonalStore: PersonalIssuePlanStore {
    var values: [String: [String: PersonalIssuePlan]] = [:]
    var unavailable = false
    var ignoresWrites = false
    func plans(viewerID: String) throws -> [String: PersonalIssuePlan] {
        if unavailable { throw TaskWriteError.accessDenied }
        return values[viewerID] ?? [:]
    }
    func set(_ plan: PersonalIssuePlan?, viewerID: String, issueID: String) throws {
        if !ignoresWrites { values[viewerID, default: [:]][issueID] = plan }
    }
}

extension GitHubTaskProviderReadTests {
    private func node(_ number: Int = 7, assignees: [String] = ["octo"], state: String = "OPEN",
                      items: [String] = [], labels: [String] = []) -> String {
        let names = labels.map { #"{"name":"\#($0)"}"# }.joined(separator: ",")
        return Fixtures.searchNode(id: "I_\(number)", number: number, state: state, assignees: assignees, items: items)
            .replacingOccurrences(of: #""labels":{"nodes":[]}"#, with: #""labels":{"nodes":[\#(names)]}"#)
    }

    private func enqueuePersonal(_ nodes: [String], viewer: String = "U1") {
        transport.enqueueJSON("/graphql", Fixtures.viewerProjects)
        transport.enqueueJSON("/graphql", """
        {"data":{"viewer":{"id":"\(viewer)","login":"octo"},"search":{"pageInfo":{"hasNextPage":false,"endCursor":null},
        "nodes":[\(nodes.joined(separator: ","))]}}}
        """)
        transport.enqueueJSON("/graphql", Fixtures.noUnassigned)
    }

    private func detail(_ content: String) {
        transport.enqueueJSON("/graphql", #"{"data":{"node":\#(content)}}"#)
    }

    private var placement: String {
        #"{"id":"PVTI_a","updatedAt":"2026-11-17T11:00:00Z","isArchived":false,"project":{"id":"PVT_1"},"fieldValues":{"nodes":[{"date":"2026-11-20","field":{"name":"Due date"}}]}}"#
    }

    @Test func personalScopeOnlyIncludesOwnOpenIssuesAndDistinguishesDeselectedProjects() async throws {
        let source = makeProvider(selection: ["PVT_2"])
        let archived = placement.replacingOccurrences(of: "false", with: "true")
        let done = placement.replacingOccurrences(of: #""date":"2026-11-20""#, with: #""name":"Done""#)
            .replacingOccurrences(of: "Due date", with: "Status")
        let other = placement.replacingOccurrences(of: "PVT_1", with: "PVT_2")
        enqueuePersonal([node(), node(), node(8, assignees: []), node(9, state: "CLOSED"), node(10, assignees: ["other"]),
                         node(11, items: [placement]), node(12, items: [archived]), node(13, items: [done]),
                         node(14, items: [placement, other]), node(15).replacingOccurrences(of: "projectItems", with: "missing")])
        let tasks = try await source.openTasks()
        #expect(tasks.map(\.id.rawValue) == ["I_14"])
        #expect(source.outsideProjects.filter(\.needsProject).map(\.id) == ["I_7"])
        #expect(source.outsideProjects.flatMap(\.projects).map(\.id) == ["PVT_1"])
        #expect(transport.requests.count == 3)
    }

    @Test func personalDateMustBeConfirmedAndAnUnreadablePlanIsNotUndated() async throws {
        let store = PersonalStore()
        let source = makeProvider(personalStore: store)
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        let issue = try #require(source.outsideProjects.first)
        let due = PlanDay(year: 2027, month: 1, day: 1)
        let plan = try #require(PersonalIssuePlan(start: nil, due: due))
        store.ignoresWrites = true
        #expect(throws: TaskWriteError.unconfirmedDate) {
            try source.setPersonalPlan(plan, issue: issue, session: source.account)
        }
        #expect(source.outsideProjects.first?.item.due == nil)
        store.ignoresWrites = false
        _ = try source.setPersonalPlan(plan, issue: issue, session: source.account)
        store.unavailable = true
        enqueuePersonal([node(), node(8, items: [placement])])
        let tasks = try await source.openTasks()
        #expect(source.personalPlansUnavailable && source.outsideProjects.isEmpty)
        #expect(tasks.map(\.id.rawValue) == ["I_8"])
        store.unavailable = false
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        #expect(!source.personalPlansUnavailable)
        #expect(source.outsideProjects.first?.item.due.map(PlanDay.init) == due)
    }

    @Test func personalWindowIsLocalReversibleAndScopedToVerifiedIdentity() async throws {
        let store = PersonalStore()
        let source = makeProvider(personalStore: store)
        enqueuePersonal([node()])
        let original = try await source.openTasks()
        #expect(original.isEmpty)
        let issue = try #require(source.outsideProjects.first)
        let session = source.account
        let first = PlanDay(year: 2026, month: 12, day: 2)
        let last = PlanDay(year: 2026, month: 12, day: 4)
        #expect(PersonalIssuePlan(start: last, due: first) == nil)
        let plan = try #require(PersonalIssuePlan(start: first, due: last))
        let count = transport.requests.count
        let item = try source.setPersonalPlan(plan, issue: issue, session: session)
        #expect(item?.earliestStartDay == first)
        #expect(item?.due == DueDate(year: 2026, month: 12, day: 4))
        #expect(transport.requests.count == count)
        transport.enqueue("/graphql", .failure(.notConnectedToInternet))
        let offline = try await source.openTasks()
        #expect(offline.first == item)
        #expect(source.offlineSince != nil)
        #expect(throws: TaskWriteError.accessDenied) { try source.setPersonalPlan(nil, issue: issue, session: session) }
        source.forgetAccount()
        #expect(source.outsideProjects.isEmpty)
        enqueuePersonal([node()], viewer: "U2")
        let switched = try await source.openTasks()
        #expect(switched.isEmpty)
        #expect(throws: TaskWriteError.accessDenied) { try source.setPersonalPlan(plan, issue: issue, session: session) }
        let relaunched = makeProvider(personalStore: store)
        enqueuePersonal([node()])
        let reloaded = try await relaunched.openTasks()
        #expect(reloaded.first == item)
        enqueuePersonal([node(items: [placement])])
        let project = try await relaunched.openTasks()
        #expect(project.count == 1)
        #expect(project.first?.earliestStartDay == nil)
        #expect(project.first?.due == DueDate(year: 2026, month: 11, day: 20))
        let note = try #require(relaunched.outsideProjects.first)
        #expect(note.personalPlan == plan)
        #expect(note.listedInProject)
        let requestsBeforeRemoval = transport.requests.count
        let remaining = try relaunched.setPersonalPlan(nil, issue: note, session: relaunched.account)
        #expect(remaining == project.first)
        #expect(relaunched.outsideProjects.isEmpty)
        #expect(transport.requests.count == requestsBeforeRemoval)
        enqueuePersonal([node(assignees: ["other"])])
        let handedOver = try await relaunched.openTasks()
        #expect(handedOver.isEmpty)
        #expect(relaunched.outsideProjects.isEmpty)
        #expect(transport.requests.allSatisfy { $0.url?.path == "/graphql" })
    }

    @Test func removingPersonalPlanWithoutAProjectLeavesTheIssueAndMakesNoRequest() async throws {
        let store = PersonalStore()
        let source = makeProvider(personalStore: store)
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        let original = try #require(source.outsideProjects.first)
        let plan = try #require(PersonalIssuePlan(start: PlanDay(year: 2026, month: 12, day: 30), due: nil))
        _ = try source.setPersonalPlan(plan, issue: original, session: source.account)
        let planned = try #require(source.outsideProjects.first)
        let requestsBeforeRemoval = transport.requests.count

        let remainingTask = try source.setPersonalPlan(nil, issue: planned, session: source.account)

        #expect(remainingTask == nil)
        #expect(try store.plans(viewerID: "U1").isEmpty)
        #expect(source.outsideProjects.first?.item == original.item)
        #expect(source.outsideProjects.first?.personalPlan == nil)
        #expect(transport.requests.count == requestsBeforeRemoval)
    }

    @Test func issueEditsUseOriginalAndNeverPatchPersonalDates() async throws {
        let source = makeProvider(personalStore: PersonalStore())
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        let entry = try #require(source.outsideProjects.first)
        let plan = PersonalIssuePlan(start: nil, due: PlanDay(year: 2026, month: 11, day: 30))
        _ = try source.setPersonalPlan(plan, issue: entry, session: source.account)
        let path = "/repos/octo/r/issues/7"
        var edit = TaskEdit()
        edit.title = .set("New title")
        edit.notes = .set("New body")
        edit.isCompleted = .set(true)
        detail(node())
        transport.enqueueJSON(path, "{}")
        let closed = node(state: "CLOSED").replacingOccurrences(of: "Issue 7", with: "New title")
            .replacingOccurrences(of: #""body":"""#, with: #""body":"New body""#)
        detail(closed)
        let saved = try await source.apply(edit, to: entry.item.id, expectedVersion: entry.item.version)
        #expect(saved.isCompleted && saved.title == "New title")
        #expect(source.outsideProjects.isEmpty)
        let body = try #require(transport.requests(to: path).first?.httpBody)
        let patch = try JSONDecoder().decode([String: String].self, from: body)
        #expect(patch == ["title": "New title", "body": "New body", "state": "closed", "state_reason": "completed"])
        detail(closed)
        transport.enqueueJSON(path, "{}")
        detail(node())
        var reopen = TaskEdit()
        reopen.isCompleted = .set(false)
        let open = try await source.apply(reopen, to: entry.item.id, expectedVersion: saved.version)
        #expect(!open.isCompleted)
        #expect(open.due == DueDate(year: 2026, month: 11, day: 30))
        #expect(transport.requests(to: path).map(\.httpMethod) == ["PATCH", "PATCH"])
    }

    @Test(arguments: [GitHubCloseReason.completed, .notPlanned])
    func closeReasonMustRoundTripThroughGitHub(reason: GitHubCloseReason) async throws {
        let source = makeProvider()
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        let issue = try #require(source.outsideProjects.first?.item)
        var draft = issue
        draft.isCompleted = true
        draft.gitHubCloseReason = reason
        let edit = TaskEdit.diff(from: issue, to: draft)
        let path = "/repos/octo/r/issues/7"
        let closed = node(state: "CLOSED").replacingOccurrences(of: #""state":"CLOSED""#,
            with: #""state":"CLOSED","stateReason":"\#(reason.rawValue)""#)
        detail(node())
        transport.enqueueJSON(path, "{}")
        detail(closed)
        let result = try await source.apply(edit, to: issue.id, expectedVersion: issue.version)
        #expect(result.gitHubCloseReason == reason && result.isCompleted)
        #expect(result.version != issue.version)
        #expect(source.outsideProjects.isEmpty)
        let body = try #require(transport.requests(to: path).first?.httpBody)
        let patch = try JSONDecoder().decode([String: String].self, from: body)
        #expect(patch == ["state": "closed", "state_reason": reason.rawValue.lowercased()])
        detail(closed)
        transport.enqueueJSON(path, "{}")
        detail(node())
        let restored = try await source.apply(TaskEdit.diff(from: result, to: issue), to: issue.id, expectedVersion: result.version)
        #expect(restored == issue)
        #expect(source.outsideProjects.first?.item == issue)
        let reopen = try #require(transport.requests(to: path).last?.httpBody)
        #expect(try JSONDecoder().decode([String: String].self, from: reopen) == ["state": "open"])
    }

    @Test func revokedPermissionOfflineAndStaleStatePreventWrites() async throws {
        let source = makeProvider()
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        let issue = try #require(source.outsideProjects.first?.item)
        var edit = TaskEdit()
        edit.isCompleted = .set(true)
        edit.gitHubCloseReason = .notPlanned
        detail(node().replacingOccurrences(of: #""viewerCanClose":true"#, with: #""viewerCanClose":false"#))
        await #expect(throws: TaskWriteError.accessDenied) {
            try await source.apply(edit, to: issue.id, expectedVersion: issue.version)
        }
        detail(node(state: "CLOSED"))
        await #expect(throws: TaskWriteError.self) {
            try await source.apply(edit, to: issue.id, expectedVersion: issue.version)
        }
        transport.enqueue("/graphql", .failure(.notConnectedToInternet))
        _ = try await source.openTasks()
        let calls = transport.requests.count
        await #expect(throws: TaskWriteError.offline) {
            try await source.apply(edit, to: issue.id, expectedVersion: issue.version)
        }
        #expect(transport.requests.count == calls)
        #expect(transport.requests.allSatisfy { $0.url?.path == "/graphql" })
    }

    @Test func concurrentCloseIsRejectedAndWrongReasonIsNotConfirmed() async throws {
        let source = makeProvider()
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        let issue = try #require(source.outsideProjects.first?.item)
        var edit = TaskEdit()
        edit.isCompleted = .set(true)
        edit.gitHubCloseReason = .notPlanned
        let gate = AsyncGate()
        let path = "/repos/octo/r/issues/7"
        detail(node())
        transport.enqueue(path, .gatedJSON(gate, "{}"))
        detail(node(state: "CLOSED").replacingOccurrences(of: #""state":"CLOSED""#, with: #""state":"CLOSED","stateReason":"COMPLETED""#))
        let first = Task { try await source.apply(edit, to: issue.id, expectedVersion: issue.version) }
        await gate.waitUntilEntered()
        await #expect(throws: TaskWriteError.self) {
            try await source.apply(edit, to: issue.id, expectedVersion: issue.version)
        }
        await gate.release()
        await #expect(throws: TaskWriteError.self) { try await first.value }
        #expect(transport.requests(to: path).count == 1)
    }

    @Test func handoverConfirmsServerAssignmentAndRemovesPersonalTask() async throws {
        let source = makeProvider(personalStore: PersonalStore())
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        let issue = try #require(source.outsideProjects.first)
        _ = try source.setPersonalPlan(PersonalIssuePlan(start: nil, due: nil), issue: issue, session: source.account)
        let path = "/repos/octo/r/issues/7/assignees"
        detail(node())
        transport.enqueueJSON(path, "{}")
        transport.enqueueJSON(path, "{}")
        detail(node(assignees: ["other"]))
        var edit = TaskEdit()
        edit.assignees = .set(AssigneeChange(add: ["other"], remove: ["octo"]))
        let saved = try await source.apply(edit, to: issue.item.id, expectedVersion: issue.item.version)
        #expect(saved.assignees == ["other"])
        #expect(transport.requests(to: path).map(\.httpMethod) == ["POST", "DELETE"])
        #expect(source.cachedTasks.isEmpty)
        #expect(source.outsideProjects.isEmpty)
    }

    @Test func staleVersionAndProjectOnlyChangesNeverMutateTheIssue() async throws {
        let source = makeProvider()
        enqueuePersonal([node()])
        _ = try await source.openTasks()
        let issue = try #require(source.outsideProjects.first)
        var edit = TaskEdit()
        edit.due = .set(DueDate(year: 2027, month: 1, day: 1))
        detail(node())
        do {
            _ = try await source.apply(edit, to: issue.item.id, expectedVersion: issue.item.version)
            Issue.record("A project field must not be written")
        } catch TaskWriteError.accessDenied {}
        detail(node(assignees: ["octo", "other"]))
        edit = TaskEdit()
        edit.title = .set("New title")
        do {
            _ = try await source.apply(edit, to: issue.item.id, expectedVersion: issue.item.version)
            Issue.record("A stale version must not be written")
        } catch TaskWriteError.conflict(let fresh) {
            #expect(fresh.assignees == ["octo", "other"])
        }
        #expect(transport.requests.allSatisfy { $0.url?.path == "/graphql" })
    }

    private func label(_ name: String) throws -> RepositoryLabel {
        let id = name == "A" ? 1 : 2
        let data = Data(#"{"id":\#(id),"name":"\#(name)","color":"ffcc00"}"#.utf8)
        return try JSONDecoder().decode(RepositoryLabel.self, from: data)
    }

    private func labelDetail(_ labels: [String], second: Int, viewer: String = "U1", total: Int? = nil) {
        let content = node(labels: labels)
            .replacingOccurrences(of: "10:00:00Z", with: "10:00:0\(second)Z")
            .replacingOccurrences(of: #""labels":{"nodes""#, with: #""labels":{"totalCount":\#(total ?? labels.count),"nodes""#)
        transport.enqueueJSON("/graphql", """
        {"data":{"viewer":{"id":"\(viewer)","login":"octo"},"node":\(content)}}
        """)
    }

    @Test func atomicChangesPreserveConcurrentLabelAndOnlyTargetTheOpenedIssue() async throws {
        let source = makeProvider()
        enqueuePersonal([node(labels: ["A"]), node(8, labels: ["A"])])
        _ = try await source.openTasks()
        let item = try #require(source.outsideProjects.first { $0.id == "I_7" }?.item)
        let path = "/repos/octo/r/issues/7/labels"
        // C was added by somebody else between opening the issue and tapping B.
        labelDetail(["A", "C"], second: 1)
        transport.enqueueJSON(path, "[]")
        labelDetail(["A", "B", "C"], second: 2)
        let added = try await source.toggleLabel(label("B"), on: item, selected: true, session: source.account)
        #expect(added.labels == ["A", "B", "C"])
        #expect(added.version != item.version)
        labelDetail(["A", "B", "C"], second: 2)
        transport.enqueueJSON(path + "/A", "[]")
        labelDetail(["B", "C"], second: 3)
        let removed = try await source.toggleLabel(label("A"), on: added, selected: false, session: source.account)
        #expect(removed.labels == ["B", "C"])
        #expect(source.outsideProjects.first { $0.id == "I_7" }?.item.labels == ["B", "C"])
        #expect(source.outsideProjects.first { $0.id == "I_8" }?.item.labels == ["A"])
        let writes = transport.requests.filter { $0.url?.path != "/graphql" }
        #expect(writes.map(\.httpMethod) == ["POST", "DELETE"])
        #expect(writes.map(\.url?.path) == [path, path + "/A"])
        let body = try #require(writes.first?.httpBody)
        #expect(try JSONDecoder().decode([String: [String]].self, from: body) == ["labels": ["B"]])
    }

    @Test func lastLabelRemovalUsesNamedEndpointAndConfirmsEmptySelection() async throws {
        let source = makeProvider()
        enqueuePersonal([node(labels: ["A"])])
        _ = try await source.openTasks()
        let item = try #require(source.outsideProjects.first?.item)
        let path = "/repos/octo/r/issues/7/labels/A"
        labelDetail(["A"], second: 0)
        transport.enqueueJSON(path, "[]")
        labelDetail([], second: 1)
        let cleared = try await source.toggleLabel(label("A"), on: item, selected: false, session: source.account)
        #expect(cleared.labels == [])
        #expect(transport.requests(to: path).map(\.httpMethod) == ["DELETE"])
    }

    @Test func ignoredLabelMutationReturnsActualMembershipAndNeverReportsSuccess() async throws {
        let source = makeProvider()
        enqueuePersonal([node(labels: ["A"])])
        _ = try await source.openTasks()
        let item = try #require(source.outsideProjects.first?.item)
        let path = "/repos/octo/r/issues/7/labels"
        labelDetail(["A"], second: 0)
        transport.enqueueJSON(path, status: 200, "[]")
        labelDetail(["A", "C"], second: 1)
        do {
            _ = try await source.toggleLabel(label("B"), on: item, selected: true, session: source.account)
            Issue.record("A successful HTTP response alone cannot confirm label membership")
        } catch IssueLabelError.unconfirmed(let current) {
            #expect(current.labels == ["A", "C"])
            #expect(source.outsideProjects.first?.item.labels == current.labels)
        }
        #expect(transport.requests(to: path).count == 1)
    }

    @Test func forbiddenLabelMutationDoesNotPublishOptimisticChangesOrRetry() async throws {
        let source = makeProvider()
        enqueuePersonal([node(labels: ["A"])])
        _ = try await source.openTasks()
        let item = try #require(source.outsideProjects.first?.item)
        let path = "/repos/octo/r/issues/7/labels"
        labelDetail(["A"], second: 0)
        transport.enqueueJSON(path, status: 403, "{}")
        do {
            _ = try await source.toggleLabel(label("B"), on: item, selected: true, session: source.account)
            Issue.record("A denied edit must fail")
        } catch GitHubAPIError.http(403) {}
        #expect(source.outsideProjects.first?.item == item)
        #expect(transport.requests(to: path).count == 1)
    }

    @Test func mismatchedViewerAndPartialMembershipPreventLabelWrites() async throws {
        let source = makeProvider()
        enqueuePersonal([node(labels: ["A"])])
        _ = try await source.openTasks()
        let item = try #require(source.outsideProjects.first?.item)
        labelDetail(["A"], second: 0, viewer: "U2")
        do {
            _ = try await source.toggleLabel(label("B"), on: item, selected: true, session: source.account)
            Issue.record("A changed account must stop the write")
        } catch TaskWriteError.accessDenied {}
        labelDetail(["A"], second: 0, total: 2)
        do {
            _ = try await source.toggleLabel(label("B"), on: item, selected: true, session: source.account)
            Issue.record("A partial label set must not be used as evidence of absence")
        } catch GitHubAPIError.decoding {}
        #expect(transport.requests.allSatisfy { $0.url?.path == "/graphql" })
    }
}
