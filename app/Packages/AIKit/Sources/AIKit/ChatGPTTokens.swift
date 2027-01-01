import Foundation
import Synchronization

/// The ChatGPT session tokens, stored together as one keychain entry so they never get out of sync.
public struct ChatGPTTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var idToken: String?
    public var expiresAt: Date
    public var clientID: String
    public var accountID: String?

    // Records created before identity validation have no subject or grant and require reauthorization.
    let subject: String?
    let scopes: Set<String>?
    let email: String?
    let nonce: String?

    public init(accessToken: String, refreshToken: String, idToken: String?, expiresAt: Date,
                clientID: String, accountID: String?, subject: String? = nil,
                scopes: Set<String>? = nil, email: String? = nil, nonce: String? = nil) {
        self.subject = subject
        self.scopes = scopes
        self.email = email
        self.nonce = nonce
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.idToken = idToken
        self.expiresAt = expiresAt
        self.clientID = clientID
        self.accountID = accountID
    }

    /// True when the access token expires within five minutes.
    public func needsRefresh(now: Date) -> Bool {
        expiresAt.timeIntervalSince(now) < 300
    }
}

extension ChatGPTTokens: CustomStringConvertible, CustomDebugStringConvertible {
    /// Never reveals token values (logs, crash reports, debugger output).
    public var description: String {
        "ChatGPTTokens(accessToken: <redacted>, refreshToken: <redacted>, expiresAt: \(expiresAt))"
    }

    public var debugDescription: String { description }
}

/// Shared by all sessions using the same token entry. Only the opaque retry ID persists.
/// Checking the ID and deleting must be indivisible with respect to a new login's save.
public final class ChatGPTTokenCleanup: Sendable {
    private static let persistentLock = NSLock()
    private let memory = Mutex<UUID?>(nil)
    private let defaultsKey: String?

    public init(defaultsKey: String? = nil) {
        self.defaultsKey = defaultsKey
    }

    // A reopened store can coexist with an older one. Read the marker under the same lock as the write.
    private func withPending<T>(_ operation: (inout UUID?) throws -> T) rethrows -> T {
        guard let defaultsKey else { return try memory.withLock { try operation(&$0) } }
        return try Self.persistentLock.withLock {
            let defaults = UserDefaults.standard
            let previous = defaults.string(forKey: defaultsKey).flatMap(UUID.init(uuidString:))
            var id = previous
            defer {
                if id != previous { defaults.set(id?.uuidString, forKey: defaultsKey) }
            }
            return try operation(&id)
        }
    }

    public var id: UUID? { withPending { $0 } }

    public func load(_ read: () throws -> ChatGPTTokens?) rethrows -> ChatGPTTokens? {
        try withPending { id in
            guard id == nil else { return nil }
            return try read()
        }
    }

    public func save(_ write: () throws -> Void) rethrows {
        try withPending { id in
            try write()
            id = nil
        }
    }

    public func delete(retrying request: UUID?, _ remove: () throws -> Void) throws {
        try withPending { id in
            if let request, id != request { return }
            do {
                try remove()
                id = nil
            } catch {
                id = request ?? UUID()
                throw error
            }
        }
    }
}

/// Persistence of the ChatGPT session (keychain in the app, memory in tests).
///
/// The tokens are one entry that sign-out deletes. The issued `client_id` and the
/// `ext_agent_host_id` are separate entries that survive sign-out, so a later sign-in
/// re-authorizes the same registered client instead of registering a new one.
public protocol ChatGPTCredentialStore: Sendable {
    var tokenCleanup: ChatGPTTokenCleanup { get }
    func loadTokens() throws -> ChatGPTTokens?
    func saveTokens(_ tokens: ChatGPTTokens) throws
    func deleteTokens(retrying request: UUID?) throws
    func loadClientID() throws -> String?
    func saveClientID(_ clientID: String) throws
    func loadHostID() throws -> String?
    func saveHostID(_ hostID: String) throws
}

public extension ChatGPTCredentialStore {
    func deleteTokens() throws { try deleteTokens(retrying: nil) }
}

/// Credential store in memory, for tests and the simulator demo mode.
public final class InMemoryChatGPTCredentialStore: ChatGPTCredentialStore {
    public let tokenCleanup: ChatGPTTokenCleanup

    private struct State {
        var deletionFailures = 0
        var tokens: ChatGPTTokens?
        var clientID: String?
        var hostID: String?
        var tokenSaves = 0
        var clientIDSaves = 0
    }

    private let state: Mutex<State>

    public init(tokens: ChatGPTTokens? = nil, clientID: String? = nil, hostID: String? = nil,
                tokenCleanup: ChatGPTTokenCleanup = ChatGPTTokenCleanup()) {
        self.tokenCleanup = tokenCleanup
        state = Mutex(State(tokens: tokens, clientID: clientID, hostID: hostID))
    }

    public var tokens: ChatGPTTokens? { state.withLock { $0.tokens } }
    public var tokenSaveCount: Int { state.withLock { $0.tokenSaves } }
    public var clientIDSaveCount: Int { state.withLock { $0.clientIDSaves } }

    /// Replaces the tokens without counting a save.
    public func setTokens(_ tokens: ChatGPTTokens?) {
        tokenCleanup.save { state.withLock { $0.tokens = tokens } }
    }

    public func loadTokens() throws -> ChatGPTTokens? { tokenCleanup.load { tokens } }
    public func saveTokens(_ tokens: ChatGPTTokens) throws {
        tokenCleanup.save { state.withLock { $0.tokens = tokens; $0.tokenSaves += 1 } }
    }
    public func failNextDeletion() { state.withLock { $0.deletionFailures += 1 } }

    public func deleteTokens(retrying request: UUID?) throws {
        try tokenCleanup.delete(retrying: request) {
            try state.withLock { state in
                if state.deletionFailures > 0 {
                    state.deletionFailures -= 1
                    throw URLError(.cannotRemoveFile)
                }
                state.tokens = nil
            }
        }
    }
    public func loadClientID() throws -> String? { state.withLock { $0.clientID } }
    public func saveClientID(_ clientID: String) throws {
        state.withLock { $0.clientID = clientID; $0.clientIDSaves += 1 }
    }
    public func loadHostID() throws -> String? { state.withLock { $0.hostID } }
    public func saveHostID(_ hostID: String) throws { state.withLock { $0.hostID = hostID } }
}
