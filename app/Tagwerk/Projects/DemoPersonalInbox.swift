#if DEBUG && targetEnvironment(simulator)
import Foundation
import GitHubKit

/// Exercise the production query, editor and REST writer without a device account.
actor DemoPersonalInbox: GitHubKit.HTTPTransport {
    private struct MemoryOnly: GitHubKit.CredentialStore {
        func load() throws -> GitHubCredentials? {
            GitHubCredentials(accessToken: "fixture", refreshToken: nil, accessExpiresAt: nil, refreshExpiresAt: nil)
        }
        func save(_ credentials: GitHubCredentials) throws {}
        func delete() throws {}
    }

    @MainActor static func provider(cache: GitHubCache, plans: any PersonalIssuePlanStore) -> GitHubTaskProvider {
        let service = DemoPersonalInbox()
        let tokens = TokenManager(store: MemoryOnly(), client: DeviceFlowClient(clientID: "fixture", transport: service))
        return GitHubTaskProvider(api: GitHubAPI(transport: service, tokens: tokens), tokens: tokens,
                                  cache: cache, personalStore: plans, selectedProjectIDs: { nil })
    }

    private var reason: String?
    private var people = ["alex"]

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { throw URLError(.badURL) }
        let input = try request.httpBody.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let output: Any
        if url.path == "/graphql", let query = input?["query"] as? String {
            let revoked = query.contains("node(id:") && ProcessInfo.processInfo.arguments.contains("-TagwerkUITestRevokeClose")
            let node: [String: Any] = [
                "__typename": "Issue", "id": "I_701", "number": 701, "title": "Testausgabe prüfen",
                "state": reason == nil ? "OPEN" : "CLOSED", "stateReason": reason ?? "REOPENED",
                "viewerCanClose": reason == nil && !revoked, "viewerCanReopen": reason != nil, "viewerCanAssign": true,
                "updatedAt": "2026-01-01T10:00:00Z", "url": "https://github.com/example/sample/issues/701",
                "repository": ["nameWithOwner": "example/sample"], "assignees": ["nodes": people.map { ["login": $0] }],
                "labels": ["nodes": []], "projectItems": ["nodes": []]
            ]
            let viewer: [String: Any] = ["id": "U_1", "login": "alex", "projectsV2": ["nodes": []]]
            if query.contains("search(") {
                let page: [String: Any] = ["nodes": reason == nil ? [node] : [], "pageInfo": ["hasNextPage": false]]
                output = ["data": ["viewer": viewer, "search": page]]
            } else if query.contains("node(id:") {
                output = ["data": ["node": node]]
            } else {
                output = ["data": ["viewer": viewer]]
            }
        } else if request.httpMethod == "PATCH", url.path == "/repos/example/sample/issues/701",
                  let patch = input as? [String: String] {
            switch patch["state"] {
            case "open" where patch.count == 1: reason = nil
            case "closed" where patch.count == 2 && ["completed", "not_planned"].contains(patch["state_reason"] ?? ""):
                reason = patch["state_reason"]?.uppercased()
            default: throw URLError(.badServerResponse)
            }
            output = [String: String]()
        } else if url.path == "/repos/example/sample/issues/701/assignees", request.httpMethod == "POST",
                  let added = input?["assignees"] as? [String], added == ["sam"] {
            people.append(contentsOf: added)
            output = [String: String]()
        } else if url.path.hasSuffix("/assignees"), request.httpMethod == "GET" {
            output = [["login": "alex"], ["login": "sam"]]
        } else if url.path.hasSuffix("/labels") {
            output = [String]()
        } else { throw URLError(.unsupportedURL) }
        return (try JSONSerialization.data(withJSONObject: output), response)
    }
}
#endif
