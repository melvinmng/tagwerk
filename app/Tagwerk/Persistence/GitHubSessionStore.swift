import Foundation
import GitHubKit
import Synchronization

/// Only a random deletion ID lives in defaults. A failed deletion must not restore a signed-out
/// account on the next launch, even when the keychain becomes readable again.
struct GitHubSessionStore: CredentialStore {
    private static let lock = Mutex<Void>(())
    private let backing: any CredentialStore
    private let pendingKey: String

    init(backing: any CredentialStore, pendingKey: String = "github.pendingCredentialDeletion") {
        self.backing = backing
        self.pendingKey = pendingKey
    }

    var pendingDeletion: String? {
        UserDefaults.standard.string(forKey: pendingKey)
    }

    func load() throws -> GitHubCredentials? {
        try Self.lock.withLock { _ in
            guard pendingDeletion == nil else { return nil }
            return try backing.load()
        }
    }

    func save(_ credentials: GitHubCredentials) throws {
        try Self.lock.withLock { _ in
            try backing.save(credentials)
            UserDefaults.standard.removeObject(forKey: pendingKey)
        }
    }

    func delete() throws {
        try Self.lock.withLock { _ in
            UserDefaults.standard.set(UUID().uuidString, forKey: pendingKey)
            try removeCredentials()
        }
    }

    /// Check and delete under the same lock as save, including across reopened stores.
    func retryDeletion(_ id: String) throws {
        try Self.lock.withLock { _ in
            guard pendingDeletion == id else { return }
            try removeCredentials()
        }
    }

    private func removeCredentials() throws {
        try backing.delete()
        UserDefaults.standard.removeObject(forKey: pendingKey)
    }
}

/// UI tests never read or write the device keychain.
final class DemoGitHubCredentials: CredentialStore {
    private let failNextDeletion: Mutex<Bool>

    init(failOnce: Bool) {
        failNextDeletion = Mutex(failOnce)
    }

    func load() throws -> GitHubCredentials? { nil }
    func save(_ credentials: GitHubCredentials) throws {}
    func delete() throws {
        try failNextDeletion.withLock { shouldFail in
            if shouldFail {
                shouldFail = false
                throw GitHubAuthError.credentialsUnreadable
            }
        }
    }
}
