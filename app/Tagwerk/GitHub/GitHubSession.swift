import Foundation
import GitHubKit
import Observation

/// Shared by all login screens so leaving Settings cannot dismiss a pending cleanup.
@MainActor
@Observable
final class GitHubSession {
    let tokens: TokenManager
    private let store: GitHubSessionStore
    private(set) var pendingDeletion: String?
    private(set) var retryFailed = false
    private(set) var isRetrying = false

    init(store: GitHubSessionStore, client: DeviceFlowClient) {
        self.store = store
        tokens = TokenManager(store: store, client: client)
        pendingDeletion = store.pendingDeletion
    }

    func signIn(_ credentials: GitHubCredentials) async throws {
        try await tokens.store(credentials)
        retryFailed = false
        pendingDeletion = store.pendingDeletion
    }

    func signOut() async {
        retryFailed = false
        do {
            try await tokens.signOut()
            pendingDeletion = nil
        } catch {
            pendingDeletion = store.pendingDeletion
        }
    }

    func retryDeletion(_ id: String) async {
        guard pendingDeletion == id, !isRetrying else { return }
        retryFailed = false
        isRetrying = true
        defer { isRetrying = false }
        let store = store
        do {
            try await Task.detached { try store.retryDeletion(id) }.value
        } catch {
            retryFailed = store.pendingDeletion == id
        }
        pendingDeletion = store.pendingDeletion
    }
}
