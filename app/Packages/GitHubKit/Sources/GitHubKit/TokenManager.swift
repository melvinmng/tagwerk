import Foundation

/// Hands out valid access tokens and refreshes them. At most one refresh runs at a time,
/// because GitHub refresh tokens are single-use: a second parallel refresh would sign the user out.
public actor TokenManager {
    /// Refresh errors after which the stored credentials are unusable.
    static let signOutErrors: Set<String> = ["bad_refresh_token", "incorrect_client_credentials"]

    private let store: CredentialStore
    private let client: DeviceFlowClient
    nonisolated let now: @Sendable () -> Date
    private var credentials: GitHubCredentials?
    private var didLoad = false
    private var refreshTask: Task<GitHubCredentials, Error>?
    /// Incremented on sign-out and when new credentials are stored; a refresh that finishes afterwards
    /// must neither store its tokens nor clear the current credentials.
    nonisolated let budget = RequestBudget()
    private(set) var session = 0

    public init(store: CredentialStore, client: DeviceFlowClient, now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.client = client
        self.now = now
    }

    /// For the UI only; an unreadable store counts as not signed in here. Use `hasCredentials()` for decisions.
    public var isSignedIn: Bool {
        get async { (try? current()) != nil }
    }

    /// Whether credentials exist. Throws `credentialsUnreadable` when the store cannot be read right now,
    /// so callers never mistake a locked keychain for a sign-out.
    public func hasCredentials() async throws -> Bool {
        try current() != nil
    }

    /// A token that is valid for at least five more minutes, refreshing it if needed.
    public func validAccessToken() async throws -> String {
        try await validAccessToken(in: session)
    }

    func validAccessToken(in expectedSession: Int) async throws -> String {
        guard session == expectedSession else { throw CancellationError() }
        guard let credentials = try current() else { throw GitHubAuthError.signedOut }
        guard credentials.needsRefresh(now: now()), credentials.refreshToken != nil else {
            return credentials.accessToken
        }
        return try await refreshed().accessToken
    }

    /// Only a rotation within the original sign-in may supply credentials for a retry.
    func handleUnauthorized(failedToken: String, in expectedSession: Int) async throws -> String {
        guard session == expectedSession else { throw CancellationError() }
        guard let credentials = try current() else { throw GitHubAuthError.signedOut }
        if credentials.accessToken != failedToken { return credentials.accessToken }
        guard credentials.refreshToken != nil else {
            try clear()
            throw GitHubAuthError.signedOut
        }
        return try await refreshed().accessToken
    }

    public func store(_ credentials: GitHubCredentials) async throws {
        // A new session invalidates any in-flight refresh: its outcome (tokens or sign-out) belongs to the old credentials.
        session += 1
        budget.reset(session: session)
        refreshTask?.cancel()
        refreshTask = nil
        try store.save(credentials)
        self.credentials = credentials
        didLoad = true
    }

    public func signOut() async throws {
        session += 1
        budget.reset(session: session)
        refreshTask?.cancel()
        refreshTask = nil
        try clear()
    }

    // MARK: Private

    private func current() throws -> GitHubCredentials? {
        if !didLoad {
            do {
                credentials = try store.load()
            } catch {
                throw GitHubAuthError.credentialsUnreadable
            }
            didLoad = true
        }
        return credentials
    }

    private func refreshed() async throws -> GitHubCredentials {
        if let running = refreshTask {
            return try await mapRefreshErrors { try await running.value }
        }
        guard let refreshToken = credentials?.refreshToken else { throw GitHubAuthError.signedOut }
        let client = self.client
        let startedIn = session
        // Commit or rollback inside the shared task so joiners never receive discarded tokens.
        let task = Task<GitHubCredentials, Error> {
            do {
                let fresh = try await client.refresh(refreshToken)
                try await self.commitRefresh(fresh, startedIn: startedIn)
                return fresh
            } catch GitHubAuthError.server(let code) where Self.signOutErrors.contains(code) {
                await self.clearAfterRejectedRefresh(startedIn: startedIn)
                throw GitHubAuthError.signedOut
            } catch {
                let signedOut = await self.finishFailedRefresh(startedIn: startedIn)
                throw signedOut ? GitHubAuthError.signedOut : error
            }
        }
        refreshTask = task
        return try await mapRefreshErrors { try await task.value }
    }

    private func commitRefresh(_ fresh: GitHubCredentials, startedIn: Int) throws {
        guard session == startedIn else { throw GitHubAuthError.signedOut }
        refreshTask = nil
        // Keep the rotated tokens in memory even if the keychain write fails: the old refresh token is spent.
        credentials = fresh
        try store.save(fresh)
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

    /// Callers that joined a running refresh see the same outcome as the caller that started it.
    private func mapRefreshErrors(_ operation: () async throws -> GitHubCredentials) async throws -> GitHubCredentials {
        do {
            return try await operation()
        } catch GitHubAuthError.server(let code) where Self.signOutErrors.contains(code) {
            throw GitHubAuthError.signedOut
        }
    }

    private func clear() throws {
        credentials = nil
        didLoad = true
        try store.delete()
    }
}
