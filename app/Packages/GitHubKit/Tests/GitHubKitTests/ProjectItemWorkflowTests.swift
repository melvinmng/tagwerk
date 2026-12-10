import Foundation
import Synchronization
import Testing
import TagwerkCore
@testable import GitHubKit

/// A GitHub Project whose workflow "Item reopened" sets the status a few requests after the issue was reopened, as GitHub does a few
/// seconds later (issue #77 of the board bug: "Done" → "In review" ended in "Ready"). Time is counted in requests.
private final class WorkflowTransport: HTTPTransport {
    private struct State {
        var isOpen = false
        var status = "OPT_done"
        /// Requests that may still pass after the reopening before the workflow writes; `nil` while it is not armed.
        var workflowIn: Int?
        var requests: [String] = []
        /// After the workflow ran, the next field write of the board counts as the user's and is kept (one-shot workflow).
        var firedCount = 0
    }

    private let state = Mutex(State())
    /// The status the workflow writes after a reopening.
    let workflowValue: String
    /// Requests between the reopening and the workflow; `nil`: the workflow never runs.
    let workflowDelay: Int?
    /// The workflow runs after every reopening and after every write of the board when `true` (a status that never holds).
    let overridesAlways: Bool

    init(workflowValue: String = "OPT_ready", workflowDelay: Int? = 2, overridesAlways: Bool = false) {
        self.workflowValue = workflowValue
        self.workflowDelay = workflowDelay
        self.overridesAlways = overridesAlways
    }

    var status: String { state.withLock { $0.status } }
    var isOpen: Bool { state.withLock { $0.isOpen } }
    var requests: [String] { state.withLock { $0.requests } }
    var firedCount: Int { state.withLock { $0.firedCount } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        let reply: String = state.withLock { state in
            // The workflow runs between two requests, before the next one is answered.
            if let remaining = state.workflowIn {
                if remaining <= 1 {
                    state.status = workflowValue
                    state.workflowIn = nil
                    state.firedCount += 1
                } else {
                    state.workflowIn = remaining - 1
                }
            }
            if body.contains("updateProjectV2ItemFieldValue") {
                state.requests.append("field")
                if let range = body.range(of: "\"singleSelectOptionId\":\"") {
                    state.status = String(body[range.upperBound...].prefix { $0 != "\"" })
                }
                if overridesAlways { state.status = workflowValue }
                return Fixtures.mutationOK
            }
            if body.contains("reopenIssue(") {
                state.requests.append("reopen")
                state.isOpen = true
                state.workflowIn = workflowDelay
                return #"{"data":{"reopenIssue":{"issue":{"id":"I_1"}}}}"#
            }
            if body.contains("ProjectV2Item {") {
                state.requests.append("read")
                return #"{"data":{"node":{"fieldValues":{"nodes":[{"optionId":"OPT_p1","field":{"id":"F_priority"}},{},"#
                    + #"{"optionId":"\#(state.status)","field":{"id":"F_status"}}]}}}}"#
            }
            state.requests.append("other")
            return #"{"data":{}}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data(reply.utf8), response)
    }
}

/// A board move out of "Done" ends in the chosen column although the workflow "Item reopened" sets the status afterwards.
@MainActor
struct ProjectItemWorkflowTests {
    private func makeProvider(_ transport: HTTPTransport, settling: WorkflowSettling = .immediate) -> GitHubTaskProvider {
        let credentials = GitHubCredentials(accessToken: "gho_valid", refreshToken: "ghr", accessExpiresAt: nil, refreshExpiresAt: nil)
        let client = DeviceFlowClient(clientID: "client", transport: transport, sleep: { _ in }, now: { fixedNow })
        let tokens = TokenManager(store: MemoryCredentialStore(credentials), client: client, now: { fixedNow })
        return GitHubTaskProvider(api: GitHubAPI(transport: transport, tokens: tokens), tokens: tokens, cache: MemoryGitHubCache(),
                                  selectedProjectIDs: { nil }, now: { fixedNow }, settling: settling)
    }

    private func reopen(to option: String, workflowValue: String? = "OPT_ready") -> ProjectItemMove {
        ProjectItemMove(projectID: "PVT_1", itemID: "PVTI_1", issueID: "I_1", fieldID: "F_status", value: .singleSelectOption(option),
                        previous: .singleSelectOption("OPT_done"), stateChange: .reopen,
                        workflowValue: workflowValue.map { .singleSelectOption($0) })
    }

    @Test func workflowOverridesTheStatus_theChosenColumnIsWrittenAgain() async throws {
        let transport = WorkflowTransport()
        try await makeProvider(transport).moveProjectItem(reopen(to: "OPT_review"))
        #expect(transport.firedCount == 1, "the workflow did run")
        #expect(transport.status == "OPT_review", "the chosen column wins over the workflow")
        #expect(transport.isOpen)
        // field, reopen, then read (still ours), read (workflow's), the correction, and the read that confirms it.
        #expect(transport.requests == ["field", "reopen", "read", "read", "field", "read"])
    }

    @Test func workflowSlowerThanSeveralReads_isStillCaught() async throws {
        let transport = WorkflowTransport(workflowDelay: 7)
        try await makeProvider(transport).moveProjectItem(reopen(to: "OPT_review"))
        #expect(transport.status == "OPT_review")
        #expect(transport.requests.filter { $0 == "field" }.count == 2)
    }

    @Test func targetIsTheWorkflowsOwnValue_isNotWatched() async throws {
        let transport = WorkflowTransport(workflowValue: "OPT_ready")
        try await makeProvider(transport).moveProjectItem(reopen(to: "OPT_ready"))
        #expect(transport.status == "OPT_ready")
        #expect(transport.requests == ["field", "reopen"], "nothing to correct, so the card is not locked for the watch")
    }

    @Test func unknownWorkflowValue_targetThatHolds_isReadOnlyAndBounded() async throws {
        let transport = WorkflowTransport(workflowValue: "OPT_ready")
        try await makeProvider(transport).moveProjectItem(reopen(to: "OPT_ready", workflowValue: nil))
        #expect(transport.status == "OPT_ready")
        #expect(transport.requests.filter { $0 == "field" }.count == 1, "only the move's own write")
        #expect(transport.requests.filter { $0 == "read" }.count == WorkflowSettling.immediate.maxChecks, "reads only, and bounded")
    }

    @Test func unknownWorkflowValue_replacedValueIsStillCorrected() async throws {
        let transport = WorkflowTransport()
        try await makeProvider(transport).moveProjectItem(reopen(to: "OPT_review", workflowValue: nil))
        #expect(transport.status == "OPT_review")
        #expect(transport.requests == ["field", "reopen", "read", "read", "field", "read"])
    }

    @Test func aValueOtherThanTheWorkflowsIsKept_someoneElseMovedTheCard() async throws {
        // Another device moves the card to "In progress" right after the reopening; that is not the workflow's "Ready".
        let transport = WorkflowTransport(workflowValue: "OPT_progress")
        try await makeProvider(transport).moveProjectItem(reopen(to: "OPT_review"))
        #expect(transport.status == "OPT_progress")
        #expect(transport.requests == ["field", "reopen", "read", "read"], "the watch ends at the foreign value and writes nothing")
    }

    @Test func noWorkflow_readsAreBoundedAndNothingIsRewritten() async throws {
        let transport = WorkflowTransport(workflowDelay: nil)
        try await makeProvider(transport).moveProjectItem(reopen(to: "OPT_review"))
        #expect(transport.requests == ["field", "reopen"] + Array(repeating: "read", count: WorkflowSettling.immediate.maxChecks))
        #expect(transport.status == "OPT_review")
    }

    @Test func aStatusThatNeverHolds_isCorrectedAtMostTwiceAndTheRequestsStayBounded() async throws {
        let transport = WorkflowTransport(overridesAlways: true)
        let settling = WorkflowSettling.immediate
        try await makeProvider(transport, settling: settling).moveProjectItem(reopen(to: "OPT_review"))
        #expect(transport.requests.filter { $0 == "field" }.count == 1 + settling.maxCorrections)
        #expect(transport.requests.count <= 2 + settling.maxChecks + settling.maxCorrections)
    }

    @Test func theMoveWaitsTheConfiguredIntervalBetweenReads() async throws {
        let transport = WorkflowTransport(workflowDelay: nil)
        let recorder = SleepRecorder()
        let settling = WorkflowSettling(interval: .milliseconds(1500), maxChecks: 4, maxCorrections: 2, sleep: recorder.sleep)
        try await makeProvider(transport, settling: settling).moveProjectItem(reopen(to: "OPT_review"))
        #expect(recorder.sleeps == Array(repeating: .milliseconds(1500), count: 4))
        #expect(transport.requests.filter { $0 == "read" }.count == 4)
    }

    @Test func failingReadEndsTheWatchWithoutAnError() async throws {
        let transport = StubTransport()
        for body in [Fixtures.mutationOK, #"{"data":{"reopenIssue":{"issue":{"id":"I_1"}}}}"#] { transport.enqueueJSON("/graphql", body) }
        transport.enqueue("/graphql", .failure(.notConnectedToInternet))
        try await makeProvider(transport).moveProjectItem(reopen(to: "OPT_review"))
        #expect(transport.requests.count == 3, "the move is written; the read that fails is the last request")
    }

    @Test func aMoveWithoutReopeningIsNotWatched() async throws {
        let transport = WorkflowTransport()
        var move = reopen(to: "OPT_review")
        move = ProjectItemMove(projectID: move.projectID, itemID: move.itemID, issueID: move.issueID, fieldID: move.fieldID,
                               value: move.value, previous: move.previous, stateChange: nil)
        try await makeProvider(transport).moveProjectItem(move)
        #expect(transport.requests == ["field"])
    }

    @Test func iterationMoveIsNotWatched() async throws {
        let transport = WorkflowTransport()
        let move = ProjectItemMove(projectID: "PVT_1", itemID: "PVTI_1", issueID: "I_1", fieldID: "F_status", value: .iteration("IT_6"),
                                   previous: nil, stateChange: .reopen)
        try await makeProvider(transport).moveProjectItem(move)
        #expect(transport.requests == ["field", "reopen"])
    }

    @Test func closeIsNotWatched() async throws {
        let transport = WorkflowTransport()
        let move = ProjectItemMove(projectID: "PVT_1", itemID: "PVTI_1", issueID: "I_1", fieldID: "F_status",
                                   value: .singleSelectOption("OPT_done"), previous: .singleSelectOption("OPT_ready"), stateChange: .close)
        try await makeProvider(transport).moveProjectItem(move)
        #expect(!transport.requests.contains("read"))
    }
}
