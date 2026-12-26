import CryptoKit
import Foundation
import SecureStore

/// These are OAuth capabilities for one cloud. Per-issue permissions and workflow checks still apply.
struct JiraGrant: Codable, Hashable, Sendable {
    let write: Bool
    let boards: Bool
    let boardConfiguration: Bool

    init(scopes: Set<String>, maximum: JiraGrant? = nil) {
        write = maximum?.write != false && scopes.contains("write:jira-work")
        boards = maximum?.boards != false &&
            scopes.isSuperset(of: ["read:board-scope:jira-software", "read:project:jira", "read:issue-details:jira"])
        boardConfiguration = boards && maximum?.boardConfiguration != false && scopes.contains("read:board-scope.admin:jira-software")
    }

    func permits(_ grant: JiraGrant) -> Bool {
        (!grant.write || write) && (!grant.boards || boards) && (!grant.boardConfiguration || boardConfiguration)
    }
}

/// The cloud ID is immutable across renames. Only the browser uses the site's own HTTPS origin.
struct JiraSite: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let url: URL

    // Older keychain entries predate per-site grants. Never infer write access from a missing grant.
    let grant: JiraGrant?
    var canWrite: Bool { grant?.write == true }
    var canReadBoards: Bool { grant?.boards == true }
    var canReadBoardConfiguration: Bool { grant?.boardConfiguration == true }

    init?(id: String, name: String, url: URL, grant: JiraGrant? = nil) {
        guard UUID(uuidString: id) != nil, url.scheme == "https", let host = url.host(), !host.isEmpty,
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil, url.path.isEmpty || url.path == "/" else { return nil }
        self.id = id.lowercased()
        self.name = name
        self.url = url
        self.grant = grant
    }

    var endpoint: URL {
        URL(string: "https://api.atlassian.com/ex/jira/")!.appending(path: id)
    }
}

struct JiraAccount: Codable, Hashable, Sendable {
    let site: JiraSite
    let accountID: String
    let displayName: String

    let namespace: String

    init(site: JiraSite, accountID: String, displayName: String) {
        self.site = site
        self.accountID = accountID
        self.displayName = displayName
        namespace = Self.namespace(cloud: site.id, accountID: accountID)
    }

    static func namespace(cloud: String, accountID: String) -> String {
        SHA256.hash(data: Data("\(cloud):\(accountID)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The keychain needs a stable cache key, not a stored user profile. Resolve the current identity on first contact.
    private enum CodingKeys: String, CodingKey { case site, namespace }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let stored = try values.decode(JiraSite.self, forKey: .site)
        let key = try values.decode(String.self, forKey: .namespace)
        guard let site = JiraSite(id: stored.id, name: stored.name, url: stored.url, grant: stored.grant), key.utf8.count == 64,
              key.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw JiraFailure.invalidResponse
        }
        self.site = site
        namespace = key
        accountID = ""
        displayName = String(localized: "Jira-Konto")
    }

    static func profile(_ me: JiraJSON, site: JiraSite) throws -> JiraAccount {
        guard let id = me["accountId"].text, !id.isEmpty, let name = me["displayName"].text,
              me["active"].flag != false else { throw JiraFailure.access }
        return JiraAccount(site: site, accountID: id, displayName: name)
    }
}

struct JiraToken: Codable, Sendable {
    let access: String
    let refresh: String
    let expires: Date
    let issuer: URL
    var policy: JiraGrant?
}

struct JiraCredentials: Codable, Sendable {
    let account: JiraAccount
    let token: JiraToken
}

protocol JiraCredentialStore: Sendable {
    func load() throws -> JiraCredentials?
    func save(_ value: JiraCredentials) throws
    func delete() throws
}

struct JiraKeychain: JiraCredentialStore {
    private let store: SecureStore
    private let key = "jira.oauth.v1"

    init(store: SecureStore = SecureStore()) { self.store = store }

    func load() throws -> JiraCredentials? {
        guard let value = try store.string(for: key) else { return nil }
        return try JSONDecoder().decode(JiraCredentials.self, from: Data(value.utf8))
    }

    func save(_ value: JiraCredentials) throws {
        try store.set(String(decoding: JSONEncoder().encode(value), as: UTF8.self), for: key)
    }

    func delete() throws { try store.remove(key) }
}

struct JiraAuthorization: Sendable {
    let state: String
    let verifier: String

    init() {
        var random = SystemRandomNumberGenerator()
        func nonce() -> String {
            Self.base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &random) }))
        }
        state = nonce()
        verifier = nonce()
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func url(base: URL) -> URL {
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        return base.appending(path: "authorize").appending(queryItems: [
            URLQueryItem(name: "state", value: state), URLQueryItem(name: "challenge", value: challenge)
        ])
    }

    func ticket(from callback: URL) throws -> String {
        guard callback.scheme == "tagwerk", callback.host() == "jira", callback.path == "/callback",
              callback.user == nil, callback.password == nil, callback.port == nil, callback.fragment == nil,
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 2, items.contains(URLQueryItem(name: "state", value: state)),
              let ticket = items.first(where: { $0.name == "ticket" })?.value, ticket.count == 43,
              ticket.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
            throw JiraFailure.denied
        }
        return ticket
    }
}

struct JiraOAuth: Sendable {
    let base: URL?
    let transport: any JiraTransport

    init(origin: String, transport: any JiraTransport) {
        self.transport = transport
        self.base = Self.origin(origin)
    }

    /// Only a dedicated DNS host is valid. User input is never interpreted as a complete authorization URL.
    static func origin(_ input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard value.hasPrefix("https://"), value.utf8.count <= 262 else { return nil }
        let host = String(value.dropFirst(8).dropLast(value.hasSuffix("/") ? 1 : 0))
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, labels.last?.first?.isLetter == true,
              labels.allSatisfy({ label in
                  (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-" &&
                      label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
              }), let url = URL(string: "https://" + host), url.host() == host else { return nil }
        return url
    }

    /// No browser cookies or Jira credentials are used to probe a manually entered service.
    func checkService() async throws -> JiraServiceCheck {
        guard let base else { throw JiraFailure.configuration }
        let attempt = JiraAuthorization()
        let start = try await transport.send(.jira(attempt.url(base: base)))
        guard start.status == 302, let location = start.location,
              var parts = URLComponents(url: location, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "auth.atlassian.com", parts.path == "/authorize",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil else {
            throw JiraFailure.configuration
        }
        // URLSearchParams encodes form spaces as '+'. Decode them before percent escapes so %2B stays literal.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        guard let items = parts.queryItems, items.count == 7, Set(items.map(\.name)).count == items.count else {
            throw JiraFailure.configuration
        }
        func value(_ key: String) -> String? { items.first { $0.name == key }?.value }
        guard value("redirect_uri") == base.appending(path: "callback").absoluteString,
              value("audience") == "api.atlassian.com", value("response_type") == "code", value("prompt") == "consent",
              value("client_id")?.isEmpty == false, let state = value("state"), state != attempt.state,
              state.utf8.count == 43, state.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil,
              let scope = value("scope") else { throw JiraFailure.configuration }
        let scopes = scope.split(separator: " ").map(String.init)
        guard scopes.count == Set(scopes).count else { throw JiraFailure.configuration }
        let grant = try JiraServiceCheck.grant(for: Set(scopes))
        for path in ["exchange", "refresh"] {
            let result = try await transport.send(.jira(base.appending(path: path), method: "POST", body: .object([:])))
            guard result.status == 400 else { throw JiraFailure.configuration }
        }
        return JiraServiceCheck(origin: base, grant: grant)
    }

    func exchange(_ attempt: JiraAuthorization, callback: URL) async throws -> JiraToken {
        try await request("exchange", fields: [
            "ticket": .string(attempt.ticket(from: callback)), "verifier": .string(attempt.verifier)
        ])
    }

    func refresh(_ token: JiraToken) async throws -> JiraToken {
        guard let base, Self.origin(token.issuer.absoluteString) == base else { throw JiraFailure.configuration }
        return try await request("refresh", fields: ["refresh_token": .string(token.refresh)])
    }

    private func request(_ path: String, fields: [String: JiraJSON]) async throws -> JiraToken {
        guard let base else { throw JiraFailure.configuration }
        let request = try URLRequest.jira(base.appending(path: path), method: "POST", body: .object(fields))
        let result = try await transport.send(request).checked()
        guard let access = result["access_token"].text, !access.isEmpty,
              let refresh = result["refresh_token"].text, !refresh.isEmpty,
              let lifetime = result["expires_in"].number, lifetime > 0 else { throw JiraFailure.invalidResponse }
        var token = JiraToken(access: access, refresh: refresh, expires: Date().addingTimeInterval(TimeInterval(lifetime)), issuer: base)
        if let requested = result.fields?["requested_scopes"] {
            let scopes = Set(requested.values?.compactMap(\.text) ?? [])
            guard scopes.isSuperset(of: ["read:jira-work", "read:jira-user"]) else { throw JiraFailure.invalidResponse }
            token.policy = JiraGrant(scopes: scopes)
        }
        return token
    }

    func sites(using token: JiraToken) async throws -> [JiraSite] {
        let url = URL(string: "https://api.atlassian.com/oauth/token/accessible-resources")!
        let result = try await transport.send(.jira(url, token: token.access)).checked()
        var seen = Set<String>()
        let sites = (result.values ?? []).compactMap { resource -> JiraSite? in
            guard let id = resource["id"].text, let name = resource["name"].text,
                  let values = resource["scopes"].values, let link = resource["url"].text,
                  let url = URL(string: link) else { return nil }
            let scopes = Set(values.compactMap(\.text))
            guard scopes.isSuperset(of: ["read:jira-work", "read:jira-user"]),
                  let site = JiraSite(id: id, name: name, url: url, grant: JiraGrant(scopes: scopes, maximum: token.policy)),
                  seen.insert(site.id).inserted else { return nil }
            return site
        }
        guard !sites.isEmpty else { throw JiraFailure.access }
        return sites
    }

    func identify(_ site: JiraSite, using token: JiraToken) async throws -> JiraCredentials {
        let url = site.endpoint.appending(path: "rest/api/3/myself")
        let me = try await transport.send(.jira(url, token: token.access)).checked()
        return try JiraCredentials(account: JiraAccount.profile(me, site: site), token: token)
    }
}

struct JiraServiceCheck: Equatable, Sendable {
    let origin: URL
    let grant: JiraGrant

    static func grant(for scopes: Set<String>) throws -> JiraGrant {
        let required: Set<String> = ["read:jira-user", "read:jira-work", "offline_access"]
        let boards: Set<String> = ["read:board-scope:jira-software", "read:project:jira", "read:issue-details:jira"]
        let allowed = required.union(boards).union(["write:jira-work", "read:board-scope.admin:jira-software"])
        let grant = JiraGrant(scopes: scopes)
        guard required.isSubset(of: scopes), scopes.isSubset(of: allowed),
              scopes.isDisjoint(with: boards) || grant.boards,
              !scopes.contains("read:board-scope.admin:jira-software") || grant.boardConfiguration else {
            throw JiraFailure.configuration
        }
        return grant
    }
}

/// One session per sign-in. Revocation also invalidates requests already in flight.
@MainActor
final class JiraSession {
    private(set) var account: JiraAccount
    private let store: any JiraCredentialStore
    private let oauth: JiraOAuth
    private var token: JiraToken?
    private var rotation: Task<JiraToken, Error>?
    private var needsPersistence = false

    init(credentials: JiraCredentials, store: any JiraCredentialStore, oauth: JiraOAuth) {
        self.account = credentials.account
        self.token = credentials.token
        self.store = store
        self.oauth = oauth
    }

    var active: Bool { token != nil }

    /// Migrate an existing sign-in only after the current token has proved the same account and cloud.
    func restoreIdentity(_ me: JiraJSON) async throws -> JiraAccount {
        var site = account.site
        let needsGrant = site.grant == nil
        if needsGrant {
            guard let token else { throw CancellationError() }
            let sites = try await oauth.sites(using: token)
            guard let match = sites.first(where: { $0.id == site.id }) else { throw JiraFailure.access }
            site = match
        }
        let profile = try JiraAccount.profile(me, site: site)
        guard profile.namespace == account.namespace else { throw JiraFailure.expired }
        guard let token, !Task.isCancelled else { throw CancellationError() }
        account = profile
        if needsGrant {
            needsPersistence = true
            try persist(token)
        }
        return profile
    }

    func invalidate() {
        token = nil
        needsPersistence = false
        rotation?.cancel()
        rotation = nil
    }

    /// A temporarily locked Keychain must not cause another exchange of a consumed refresh token.
    private func persist(_ value: JiraToken) throws {
        do { try store.save(JiraCredentials(account: account, token: value)) }
        catch { throw JiraFailure.keychain }
        needsPersistence = false
    }

    func access(rejected: String? = nil) async throws -> String {
        guard let token else { throw CancellationError() }
        if let rotation { return try await rotation.value.access }
        if needsPersistence { try persist(token) }
        if token.access != rejected, token.expires.timeIntervalSinceNow > 60 { return token.access }
        // A rotating refresh token has only one successor. All concurrent calls await the same persisted value.
        let work = Task { @MainActor [self] in
            let updated = try await oauth.refresh(token)
            try Task.checkCancellation()
            guard active else { throw CancellationError() }
            // A narrower policy needs a fresh site selection before retrying any in-flight action.
            if let grant = account.site.grant, updated.policy?.permits(grant) == false { throw JiraFailure.expired }
            self.token = updated
            needsPersistence = true
            try persist(updated)
            return updated
        }
        rotation = work
        defer { rotation = nil }
        return try await work.value.access
    }
}
