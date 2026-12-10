import Foundation
import Testing
import TagwerkCore
@testable import GitHubKit

/// Moving a card on the board: the column field and, for the Status field, closing and reopening the issue (#355, rule 10).
@MainActor
struct ProjectItemMoveTests {
    let transport = StubTransport()

    private func makeProvider(signedIn: Bool = true) -> GitHubTaskProvider {
        let credentials = GitHubCredentials(accessToken: "gho_valid", refreshToken: "ghr", accessExpiresAt: nil, refreshExpiresAt: nil)
        let client = DeviceFlowClient(clientID: "client", transport: transport, sleep: { _ in }, now: { fixedNow })
        let tokens = TokenManager(store: MemoryCredentialStore(signedIn ? credentials : nil), client: client, now: { fixedNow })
        return GitHubTaskProvider(api: GitHubAPI(transport: transport, tokens: tokens), tokens: tokens, cache: MemoryGitHubCache(),
                                  selectedProjectIDs: { nil }, now: { fixedNow }, settling: .immediate)
    }

    private static let fieldOK = Fixtures.mutationOK
    private static let closeOK = #"{"data":{"closeIssue":{"issue":{"id":"I_1"}}}}"#
    private static let reopenOK = #"{"data":{"reopenIssue":{"issue":{"id":"I_1"}}}}"#
    private static let failure = #"{"errors":[{"message":"boom"}],"data":null}"#
    private static let open = #"{"data":{"node":{"state":"OPEN"}}}"#
    private static let closed = #"{"data":{"node":{"state":"CLOSED"}}}"#

    private func reply(_ bodies: String...) {
        for body in bodies { transport.enqueueJSON("/graphql", body) }
    }

    private func move(_ stateChange: IssueStateChange? = nil, to value: ProjectItemMove.Value = .singleSelectOption("OPT_done"),
                      previous: ProjectItemMove.Value? = .singleSelectOption("OPT_ready")) -> ProjectItemMove {
        ProjectItemMove(projectID: "PVT_1", itemID: "PVTI_1", issueID: "I_1", fieldID: "F_status", value: value, previous: previous,
                        stateChange: stateChange)
    }

    /// One entry per request in the order they were sent: "close", "reopen", "state" (the read-back of the issue), "item" (the read of the project item), "clear" or "field <ID>".
    private func calls() -> [String] {
        transport.requests.map { request in
            let body = request.bodyString
            if body.contains("clearProjectV2ItemFieldValue") { return "clear" }
            if body.contains("updateProjectV2ItemFieldValue") {
                for key in ["singleSelectOptionId", "iterationId"] {
                    if let range = body.range(of: "\"\(key)\":\"") { return "field " + body[range.upperBound...].prefix { $0 != "\"" } }
                }
                return "field ?"
            }
            if body.contains("reopenIssue(") { return "reopen" }
            if body.contains("closeIssue(") { return "close" }
            if body.contains("... on Issue { state }") { return "state" }
            if body.contains("ProjectV2Item {") { return "item" }
            return "other"
        }
    }

    // MARK: Field only

    @Test func fieldOnly_writesTheOptionID() async throws {
        reply(Self.fieldOK)
        try await makeProvider().moveProjectItem(move())
        #expect(calls() == ["field OPT_done"])
        let body = try #require(transport.requests.first?.bodyString)
        for part in [#""project":"PVT_1""#, #""item":"PVTI_1""#, #""field":"F_status""#] { #expect(body.contains(part)) }
        #expect(transport.requests.count == 1, "no closeIssue and no REST call")
    }

    @Test func fieldOnly_writesTheIterationID() async throws {
        reply(Self.fieldOK)
        try await makeProvider().moveProjectItem(move(to: .iteration("IT_6"), previous: .iteration("IT_5")))
        #expect(calls() == ["field IT_6"])
        #expect(try #require(transport.requests.first?.bodyString).contains(#""iterationId":"IT_6""#))
    }

    // MARK: Into Done

    @Test func close_closesFirstThenWritesTheField() async throws {
        reply(Self.closeOK, Self.fieldOK)
        try await makeProvider().moveProjectItem(move(.close))
        #expect(calls() == ["close", "field OPT_done"])
        let body = try #require(transport.requests.first?.bodyString)
        #expect(body.contains("COMPLETED") && body.contains(#""id":"I_1""#))
    }

    @Test func close_notPlannedUsesTheNotPlannedReason() async throws {
        reply(Self.closeOK, Self.fieldOK)
        try await makeProvider().moveProjectItem(move(.closeNotPlanned))
        #expect(try #require(transport.requests.first?.bodyString).contains("NOT_PLANNED"))
    }

    @Test func close_failingFirstStepWritesNothingElse() async {
        reply(Self.failure, Self.open)
        await #expect(throws: TaskWriteError.failed("boom")) { try await makeProvider().moveProjectItem(move(.close)) }
        #expect(calls() == ["close", "state"], "the read-back is the only request after the failure; the field is not written")
    }

    @Test func close_alreadyClosedCountsAsDone() async throws {
        reply(Self.failure, Self.closed, Self.fieldOK)
        try await makeProvider().moveProjectItem(move(.close))
        #expect(calls() == ["close", "state", "field OPT_done"])
    }

    @Test func close_fieldFailureReopensTheIssue() async {
        reply(Self.closeOK, #"{"errors":[{"message":"denied"}],"data":null}"#, Self.reopenOK)
        await #expect(throws: TaskWriteError.failed("denied")) { try await makeProvider().moveProjectItem(move(.close)) }
        #expect(calls() == ["close", "field OPT_done", "reopen"])
    }

    @Test func close_fieldAndRollbackFailureIsClosedButNotMoved() async {
        reply(Self.closeOK, Self.failure, Self.failure, Self.closed)
        await #expect(throws: ProjectItemMoveError.closedButNotMoved) { try await makeProvider().moveProjectItem(move(.close)) }
        #expect(calls() == ["close", "field OPT_done", "reopen", "state"])
    }

    // MARK: Out of Done

    @Test func reopen_writesTheFieldFirstThenReopens() async throws {
        reply(Self.fieldOK, Self.reopenOK)
        try await makeProvider().moveProjectItem(move(.reopen, to: .singleSelectOption("OPT_ip"), previous: .singleSelectOption("OPT_done")))
        #expect(calls().prefix(2) == ["field OPT_ip", "reopen"])
    }

    @Test func reopen_failureWritesThePreviousValueBack() async {
        reply(Self.fieldOK, Self.failure, Self.closed, Self.fieldOK)
        await #expect(throws: TaskWriteError.failed("boom")) {
            try await makeProvider().moveProjectItem(move(.reopen, to: .singleSelectOption("OPT_ip"), previous: .singleSelectOption("OPT_done")))
        }
        #expect(calls() == ["field OPT_ip", "reopen", "state", "field OPT_done"])
    }

    @Test func reopen_failureWithoutAPreviousValueClearsTheField() async {
        reply(Self.fieldOK, Self.failure, Self.closed, Self.fieldOK)
        await #expect(throws: TaskWriteError.failed("boom")) {
            try await makeProvider().moveProjectItem(move(.reopen, to: .singleSelectOption("OPT_ip"), previous: nil))
        }
        #expect(calls() == ["field OPT_ip", "reopen", "state", "clear"])
    }

    @Test func reopen_alreadyOpenCountsAsDone() async throws {
        reply(Self.fieldOK, Self.failure, Self.open)
        try await makeProvider().moveProjectItem(move(.reopen, to: .singleSelectOption("OPT_ip"), previous: .singleSelectOption("OPT_done")))
        #expect(calls().prefix(3) == ["field OPT_ip", "reopen", "state"], "no rollback")
    }

    @Test func reopen_rollbackFailureIsMovedButStillClosed() async {
        reply(Self.fieldOK, Self.failure, Self.closed, Self.failure)
        await #expect(throws: ProjectItemMoveError.movedButStillClosed) {
            try await makeProvider().moveProjectItem(move(.reopen, to: .singleSelectOption("OPT_ip"), previous: .singleSelectOption("OPT_done")))
        }
    }

    // MARK: Failures of the first step

    @Test func networkErrorInTheFirstStepIsOffline() async {
        for change in [nil, IssueStateChange.close, .reopen] {
            let before = transport.requests.count
            transport.enqueue("/graphql", .failure(.notConnectedToInternet))
            await #expect(throws: TaskWriteError.offline) { try await makeProvider().moveProjectItem(move(change)) }
            #expect(transport.requests.count - before == 1, "nothing is sent after the first request failed")
        }
    }

    @Test func signedOutIsSignedOut() async {
        await #expect(throws: TaskWriteError.signedOut) { try await makeProvider(signedIn: false).moveProjectItem(move(.close)) }
        #expect(transport.requests.isEmpty)
    }
}
