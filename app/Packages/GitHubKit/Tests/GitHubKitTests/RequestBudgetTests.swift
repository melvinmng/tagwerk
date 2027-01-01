import Foundation
import Testing
@testable import GitHubKit

struct RequestBudgetTests {
    private let budget = RequestBudget()
    private let now = Date(timeIntervalSince1970: 1000)

    private func response(_ fields: [String: String], status: Int = 200) throws -> HTTPURLResponse {
        try #require(HTTPURLResponse(url: GitHubAPI.graphQLURL, statusCode: status, httpVersion: nil, headerFields: fields))
    }

    @Test func lowBudgetOnlyDefersAutomaticGraphQLReadsUntilReset() throws {
        let reply = try response(["X-RateLimit-Limit": "5000", "X-RateLimit-Remaining": "4", "X-RateLimit-Reset": "1300"])
        budget.record(reply, graphQL: true, session: 0, now: now)
        #expect(budget.deferBackgroundRead(now: now, lastCost: 3))
        #expect(!budget.deferBackgroundRead(now: now, lastCost: 2))
        #expect(!budget.blocked(graphQL: true, now: now))
        #expect(!budget.deferBackgroundRead(now: now.addingTimeInterval(300), lastCost: 3))
    }

    @Test func exhaustedWindowCannotBeReopenedByLateResponses() throws {
        for value in ["0", "120"] {
            let reply = try response(["X-RateLimit-Remaining": value, "X-RateLimit-Reset": "1100"])
            budget.record(reply, graphQL: true, session: 0, now: now)
        }
        #expect(budget.blocked(graphQL: true, now: now))
        #expect(!budget.blocked(graphQL: false, now: now))
        #expect(!budget.blocked(graphQL: true, now: now.addingTimeInterval(100)))
    }

    @Test func secondaryLimitCoversBothAPIsAndCannotCrossAccounts() throws {
        let reply = try response(["Retry-After": "75"], status: 429)
        budget.record(reply, graphQL: false, session: 0, now: now)
        #expect(budget.blocked(graphQL: true, now: now.addingTimeInterval(74)))
        #expect(!budget.blocked(graphQL: false, now: now.addingTimeInterval(75)))
        budget.reset(session: 1)
        budget.record(reply, graphQL: false, session: 0, now: now)
        #expect(!budget.blocked(graphQL: false, now: now))
    }

    @Test func rateLimitedEnvelopeStopsAnotherRequestWithoutAPreflight() async throws {
        let tests = GitHubAPITests()
        let api = tests.makeAPI()
        tests.transport.enqueueJSON("/graphql", #"{"errors":[{"type":"RATE_LIMITED","message":"slow down"}]}"#)
        await #expect(throws: GitHubAPIError.graphQL("slow down")) { _ = try await api.viewerLogin() }
        await #expect(throws: GitHubAPIError.http(429)) { _ = try await api.viewerLogin() }
        #expect(tests.transport.requests.count == 1)
    }
}
