#if DEBUG && targetEnvironment(simulator)
import Foundation
import Synchronization
import TagwerkCore
@testable import Tagwerk

/// Routes that have no override go to the in-memory service. Record only paths and fixture issue bodies, never headers.
actor JiraFixture: JiraTransport {
    struct Call: Sendable {
        let path: String
        let method: String
        let query: [URLQueryItem]
        let body: JiraJSON
        var isWrite: Bool { method != "GET" && !path.hasSuffix("/search/jql") && path.contains("/api/3/issue") }
    }

    private struct Answer: Sendable {
        let suffix: String
        let method: String
        let result: Result<JiraReply, JiraFailure>
    }

    private let fallback = DemoJira.Service()
    private var answers: [Answer] = []
    private var calls: [Call] = []
    private var disconnected = false
    private var pauseAt: String?
    private var continuation: CheckedContinuation<Void, Never>?

    func respond(_ suffix: String, _ body: JiraJSON = .null, method: String = "GET", status: Int = 200, location: URL? = nil) throws {
        let reply = JiraReply(status: status, data: try JSONEncoder().encode(body), location: location)
        answers.append(Answer(suffix: suffix, method: method, result: .success(reply)))
    }

    func fail(_ suffix: String, method: String = "GET") {
        answers.append(Answer(suffix: suffix, method: method, result: .failure(.network)))
    }

    func disconnect(_ value: Bool = true) { disconnected = value }
    func recorded() -> [Call] { calls }
    func writes() -> [Call] { calls.filter(\.isWrite) }
    func pause(_ suffix: String) { pauseAt = suffix }
    func waitForPause() async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while continuation == nil {
            if clock.now >= deadline {
                pauseAt = nil
                throw JiraFailure.network
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
    }

    func send(_ request: URLRequest) async throws -> JiraReply {
        guard let url = request.url, ["api.atlassian.com", "broker.example.invalid"].contains(url.host() ?? ""),
              url.scheme == "https", url.user == nil, url.password == nil else { throw JiraFailure.invalidInput }
        let path = url.path
        let method = request.httpMethod ?? "GET"
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let body: JiraJSON
        if let data = request.httpBody, path.contains("/api/3/") {
            body = try JSONDecoder().decode(JiraJSON.self, from: data)
        } else { body = .null }
        calls.append(Call(path: path, method: method, query: query, body: body))
        if let pauseAt, path.hasSuffix(pauseAt) {
            self.pauseAt = nil
            await withCheckedContinuation { continuation = $0 }
        }
        if disconnected { throw JiraFailure.network }
        if let index = answers.firstIndex(where: { path.hasSuffix($0.suffix) && method == $0.method }) {
            return try answers.remove(at: index).result.get()
        }
        guard url.host() == "api.atlassian.com" else { throw JiraFailure.invalidInput }
        return try await fallback.send(request)
    }
}

final class JiraTestStore: JiraCredentialStore {
    private struct Contents: Sendable {
        var credentials: JiraCredentials?
        var unavailable = false
        var saves = 0
    }

    private let contents = Mutex(Contents())
    var saves: Int { contents.withLock { $0.saves } }
    func lock(_ value: Bool) { contents.withLock { $0.unavailable = value } }

    func load() throws -> JiraCredentials? {
        try contents.withLock {
            if $0.unavailable { throw JiraFailure.keychain }
            return $0.credentials
        }
    }

    func save(_ value: JiraCredentials) throws {
        try contents.withLock {
            if $0.unavailable { throw JiraFailure.keychain }
            $0.saves += 1
            $0.credentials = value
        }
    }

    func delete() throws {
        try contents.withLock {
            if $0.unavailable { throw JiraFailure.keychain }
            $0.credentials = nil
        }
    }
}

extension JiraJSON {
    static func issueList(_ values: [Self], last: Bool = true, token: String? = nil) -> Self {
        var data: [String: Self] = ["issues": .array(values), "isLast": .bool(last)]
        if let token { data["nextPageToken"] = .string(token) }
        return .object(data)
    }

    func replacing(_ name: String, with value: Self) -> Self {
        var dictionary = fields ?? [:]
        dictionary[name] = value
        return .object(dictionary)
    }
}
#endif
