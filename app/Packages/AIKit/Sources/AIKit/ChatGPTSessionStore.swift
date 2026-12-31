import Foundation

/// One sign-in attempt: the authorize URL plus the secrets needed to finish it.
public struct ChatGPTLoginAttempt: Sendable {
    public let url: URL
    let state: String
    let nonce: String
    let verifier: String
    let storedClientID: String?
    let generation: Int

    var isRegistration: Bool { storedClientID == nil }
}

/// Owns the ChatGPT session: hands out valid access tokens and refreshes them.
///
/// At most one refresh runs at a time, because the refresh token rotates: a second refresh with
/// the spent token would fail and sign the user out.
public actor ChatGPTSessionStore {
    private let store: ChatGPTCredentialStore
    private let transport: AIHTTPTransport
    private let now: @Sendable () -> Date
    private var tokens: ChatGPTTokens?
    private var didLoad = false
    private var refreshTask: Task<ChatGPTTokens, Error>?
    /// Incremented on sign-out and sign-in; a refresh that finishes afterwards must not store its tokens.
    private var session = 0

    public init(store: ChatGPTCredentialStore, transport: AIHTTPTransport, now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.transport = transport
        self.now = now
    }

    public var isSignedIn: Bool { (try? current()) != nil }

    /// The e-mail address from the ID token, for display only.
    public var accountEmail: String? {
        (try? current())?.email
    }

    /// The ChatGPT account the tokens belong to; some ChatGPT endpoints expect it as a header.
    var accountID: String? { (try? current())?.accountID }

    /// A token that is valid for at least five more minutes, refreshing it if needed.
    public func validAccessToken() async throws -> String {
        guard let tokens = try current() else { throw ChatGPTError.notSignedIn }
        guard tokens.needsRefresh(now: now()) else { return tokens.accessToken }
        return try await refreshed().accessToken
    }

    /// Called after HTTP 401. Refreshes unless the failed token was already replaced meanwhile.
    public func handleUnauthorized(failedToken: String) async throws -> String {
        guard let tokens = try current() else { throw ChatGPTError.notSignedIn }
        if tokens.accessToken != failedToken { return tokens.accessToken }
        return try await refreshed().accessToken
    }

    private func save(_ tokens: ChatGPTTokens) throws {
        session += 1
        refreshTask?.cancel()
        refreshTask = nil
        try store.saveTokens(tokens)
        self.tokens = tokens
        didLoad = true
    }

    /// Deletes the tokens. The registered client and host ID stay for the next sign-in.
    public func signOut() throws {
        session += 1
        refreshTask?.cancel()
        refreshTask = nil
        try clear()
    }

    /// Read all fields in one actor turn so the settings never combine two sessions.
    public var accountState: (signedIn: Bool, email: String?, pendingDeletion: UUID?) {
        let currentTokens = try? current()
        return (currentTokens != nil, currentTokens?.email, pendingTokenDeletion)
    }

    public var pendingTokenDeletion: UUID? { store.tokenCleanup.id }

    public func retryTokenDeletion(_ request: UUID) throws {
        try store.deleteTokens(retrying: request)
    }

    // MARK: Sign-in

    /// Prepares a sign-in: PKCE verifier, `state`, `nonce` and the authorize URL.
    public func beginLogin() throws -> ChatGPTLoginAttempt {
        let clientID = try store.loadClientID()
        let hostID: String
        if let stored = try store.loadHostID() {
            hostID = stored
        } else {
            hostID = "urn:uuid:\(UUID().uuidString.lowercased())"
            try store.saveHostID(hostID)
        }
        let verifier = ChatGPTAuth.randomURLSafeString()
        let state = ChatGPTAuth.randomURLSafeString(byteCount: 16)
        let nonce = ChatGPTAuth.randomURLSafeString(byteCount: 16)
        let url = ChatGPTAuth.authorizeURL(
            clientID: clientID, hostID: hostID, state: state, nonce: nonce,
            challenge: ChatGPTAuth.codeChallenge(verifier: verifier)
        )
        return ChatGPTLoginAttempt(url: url, state: state, nonce: nonce, verifier: verifier, storedClientID: clientID, generation: session)
    }

    /// Exchanges the callback's code for tokens. A failure here never touches an existing session.
    public func completeLogin(callback: URL, attempt: ChatGPTLoginAttempt) async throws {
        guard session == attempt.generation else { throw ChatGPTAuthError.cancelled }
        let parsed = try ChatGPTAuth.parseCallback(callback, expectedState: attempt.state, isRegistration: attempt.isRegistration)
        if let stored = attempt.storedClientID, let returned = parsed.clientID, returned != stored {
            throw ChatGPTAuthError.clientIDMismatch
        }
        guard let clientID = attempt.storedClientID ?? parsed.clientID else { throw ChatGPTAuthError.missingIssuedClientID }

        let request = ChatGPTAuth.tokenRequest(clientID: clientID, code: parsed.code, verifier: attempt.verifier)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw ChatGPTAuthError.network
        }
        switch ChatGPTAuth.parseTokenResponse(status: response.statusCode, body: data) {
        case .failure(let status, let code):
            throw ChatGPTAuthError.tokenExchangeFailed(status: status, code: code)
        case .tokens(let access, let refresh, let idToken, let expiresIn, let scopes):
            guard let idToken else { throw ChatGPTAuthError.invalidIdentity }
            let claims = try await ChatGPTIdentity.verify(idToken, clientID: clientID, nonce: attempt.nonce,
                                                          transport: transport, now: now)
            try Task.checkCancellation()
            guard session == attempt.generation else { throw ChatGPTAuthError.cancelled }
            if let previous = try current(),
               previous.subject != claims.sub || previous.clientID != clientID ||
               (previous.accountID != nil && previous.accountID != claims.auth?.chatgpt_account_id) {
                throw ChatGPTAuthError.invalidIdentity
            }
            guard let scopes, scopes.contains(ChatGPTIdentity.planScope) else {
                throw ChatGPTAuthError.planPermissionMissing
            }
            guard let refresh, !refresh.isEmpty else { throw ChatGPTAuthError.tokenExchangeFailed(status: 200, code: "missing_refresh_token") }
            // The issued client ID is stored only now, after a successful exchange.
            if attempt.isRegistration { try store.saveClientID(clientID) }
            try save(ChatGPTTokens(
                accessToken: access, refreshToken: refresh, idToken: idToken,
                expiresAt: now().addingTimeInterval(expiresIn ?? ChatGPTAuth.defaultLifetime),
                clientID: clientID, accountID: claims.auth?.chatgpt_account_id,
                subject: claims.sub, scopes: scopes, email: claims.email, nonce: attempt.nonce
            ))
        }
    }

    // MARK: Private

    private func current() throws -> ChatGPTTokens? {
        if !didLoad {
            if let stored = try store.loadTokens(), stored.subject?.isEmpty == false,
               stored.scopes?.contains(ChatGPTIdentity.planScope) == true {
                tokens = stored
            }
            didLoad = true
        }
        return tokens
    }

    private func refreshed() async throws -> ChatGPTTokens {
        if let running = refreshTask {
            return try await running.value
        }
        guard let old = tokens else { throw ChatGPTError.notSignedIn }
        let transport = self.transport
        let now = self.now
        let startedIn = session
        // Commit or rollback runs inside the shared task so concurrent joiners see the exact same outcome.
        let task = Task<ChatGPTTokens, Error> {
            do {
                let fresh = try await Self.refresh(old, transport: transport, now: now)
                try await self.commitRefresh(fresh, startedIn: startedIn)
                return fresh
            } catch ChatGPTError.notSignedIn {
                await self.clearAfterRejectedRefresh(startedIn: startedIn)
                throw ChatGPTError.notSignedIn
            } catch {
                let signedOut = await self.finishFailedRefresh(startedIn: startedIn)
                throw signedOut ? ChatGPTError.notSignedIn : error
            }
        }
        refreshTask = task
        return try await task.value
    }

    private func commitRefresh(_ fresh: ChatGPTTokens, startedIn: Int) throws {
        guard session == startedIn else { throw ChatGPTError.notSignedIn }
        refreshTask = nil
        // Keep the rotated tokens in memory even if the keychain write fails: the old refresh token is spent.
        tokens = fresh
        try store.saveTokens(fresh)
    }

    private func clearAfterRejectedRefresh(startedIn: Int) {
        guard session == startedIn else { return }
        refreshTask = nil
        try? clear()
    }

    private func finishFailedRefresh(startedIn: Int) -> Bool {
        guard session == startedIn else { return true }
        refreshTask = nil
        return false
    }

    /// Calls the token endpoint. Throws `.notSignedIn` when the server rejects the refresh token
    /// (an OAuth error with HTTP 400 or 401); server errors and transport failures keep the session.
    private static func refresh(_ old: ChatGPTTokens, transport: AIHTTPTransport,
                                now: @Sendable () -> Date) async throws -> ChatGPTTokens {
        let request = ChatGPTAuth.refreshRequest(clientID: old.clientID, refreshToken: old.refreshToken)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw ChatGPTError.network
        }
        switch ChatGPTAuth.parseTokenResponse(status: response.statusCode, body: data) {
        case .tokens(let access, let refresh, let idToken, let expiresIn, let granted):
            guard let scopes = granted ?? old.scopes, scopes.contains(ChatGPTIdentity.planScope) else {
                throw ChatGPTError.notSignedIn
            }
            var accountID = old.accountID
            var email = old.email
            if let idToken {
                let claims: ChatGPTIdentity.Claims
                do {
                    claims = try await ChatGPTIdentity.verify(idToken, clientID: old.clientID, nonce: nil,
                                                               transport: transport, now: now)
                } catch ChatGPTAuthError.invalidIdentity {
                    throw ChatGPTError.notSignedIn
                }
                guard claims.sub == old.subject, claims.nonce == nil || claims.nonce == old.nonce else {
                    throw ChatGPTError.notSignedIn
                }
                if let account = claims.auth?.chatgpt_account_id {
                    guard old.accountID == nil || account == old.accountID else { throw ChatGPTError.notSignedIn }
                    accountID = account
                }
                email = claims.email ?? email
            }
            return ChatGPTTokens(
                accessToken: access,
                refreshToken: refresh ?? old.refreshToken,
                idToken: idToken ?? old.idToken,
                expiresAt: now().addingTimeInterval(expiresIn ?? ChatGPTAuth.defaultLifetime),
                clientID: old.clientID,
                accountID: accountID, subject: old.subject, scopes: scopes, email: email, nonce: old.nonce
            )
        case .failure(let status, let code):
            if status == 200 && code == "invalid_id_token" { throw ChatGPTError.notSignedIn }
            if (status == 400 || status == 401) && code != nil { throw ChatGPTError.notSignedIn }
            throw ChatGPTError.server(status, code)
        }
    }

    private func clear() throws {
        tokens = nil
        didLoad = true
        try store.deleteTokens()
    }
}
