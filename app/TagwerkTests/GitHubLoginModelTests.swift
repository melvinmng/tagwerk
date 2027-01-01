import Foundation
import GitHubKit
import Testing
@testable import Tagwerk

@MainActor
struct GitHubLoginModelTests {
    let store = MemoryCredentials()
    let credentials = GitHubCredentials(accessToken: "gho_test", refreshToken: "ghr_test", accessExpiresAt: nil, refreshExpiresAt: nil)

    let pendingKey = "github.tests.pendingDeletion.\(UUID())"

    private func makeSession() -> GitHubSession {
        GitHubSession(store: GitHubSessionStore(backing: store, pendingKey: pendingKey),
                      client: DeviceFlowClient(clientID: "client", transport: URLSessionTransport()))
    }

    @Test func login_success_movesToSignedInAndRegistersProvider() async {
        var signedInCalls = 0
        let model = GitHubLoginModel(login: FakeDeviceLogin(outcome: .success(credentials)), session: makeSession(),
                                     onSignedIn: { signedInCalls += 1; return "octo" }, onSignedOut: {})
        await model.start()
        #expect(model.phase == .signedIn("octo"))
        #expect(signedInCalls == 1)
        #expect(store.current == credentials)
    }

    @Test func login_expired_showsRestartableError() async {
        let model = GitHubLoginModel(login: FakeDeviceLogin(outcome: .failure(.expired)), session: makeSession(),
                                     onSignedIn: { "octo" }, onSignedOut: {})
        await model.start()
        #expect(model.phase == .failed("Der Code ist abgelaufen. Bitte neu starten."))
        #expect(store.current == nil)
    }

    @Test func login_denied_showsError() async {
        let model = GitHubLoginModel(login: FakeDeviceLogin(outcome: .failure(.denied)), session: makeSession(),
                                     onSignedIn: { "octo" }, onSignedOut: {})
        await model.start()
        #expect(model.phase == .failed("Die Anmeldung wurde auf GitHub abgelehnt."))
    }

    @Test func login_offline_showsError() async {
        let model = GitHubLoginModel(login: FakeDeviceLogin(outcome: .failure(.network("offline"))), session: makeSession(),
                                     onSignedIn: { "octo" }, onSignedOut: {})
        await model.start()
        #expect(model.phase == .failed("Keine Verbindung zu GitHub."))
    }

    @Test func signOut_deletesCredentialsAndRemovesProvider() async throws {
        try store.save(credentials)
        var signedOut = false
        let model = GitHubLoginModel(login: FakeDeviceLogin(outcome: .success(credentials)), session: makeSession(),
                                     onSignedIn: { "octo" }, onSignedOut: { signedOut = true })
        await model.signOut()
        #expect(store.current == nil)
        #expect(signedOut)
        #expect(model.phase == .idle)
    }

    @Test func failedDeletionDisconnectsAndSurvivesReopeningUntilRetrySucceeds() async throws {
        defer { UserDefaults.standard.removeObject(forKey: pendingKey) }
        let session = makeSession()
        try await session.signIn(credentials)
        store.failDeletions(2)
        var disconnections = 0
        let model = GitHubLoginModel(login: FakeDeviceLogin(outcome: .success(credentials)), session: session,
                                     onSignedIn: { "octo" }, onSignedOut: { disconnections += 1 })
        await model.signOut()
        #expect(model.phase == .idle)
        #expect(disconnections == 1)
        #expect(await session.tokens.isSignedIn == false)
        #expect(store.current == credentials)
        let id = try #require(session.pendingDeletion)
        let reopened = makeSession()
        #expect(reopened.pendingDeletion == id)
        #expect(try await reopened.tokens.hasCredentials() == false)
        await reopened.retryDeletion(id)
        #expect(reopened.retryFailed)
        #expect(reopened.pendingDeletion == id)
        #expect(store.current == credentials)
        await reopened.retryDeletion(id)
        #expect(!reopened.retryFailed)
        #expect(reopened.pendingDeletion == nil)
        #expect(store.current == nil)
        #expect(makeSession().pendingDeletion == nil)
        #expect(disconnections == 1)
    }

    @Test func staleRetryFromAnotherScreenCannotDeleteNewSession() async throws {
        defer { UserDefaults.standard.removeObject(forKey: pendingKey) }
        let old = makeSession()
        try await old.signIn(credentials)
        store.failDeletions(1)
        await old.signOut()
        let id = try #require(old.pendingDeletion)
        let newSession = makeSession()
        let replacement = GitHubCredentials(accessToken: "replacement", refreshToken: nil,
                                             accessExpiresAt: nil, refreshExpiresAt: nil)
        let login = GitHubLoginModel(login: FakeDeviceLogin(outcome: .success(replacement)), session: newSession,
                                     onSignedIn: { "octo" }, onSignedOut: {})
        await login.start()
        #expect(newSession.pendingDeletion == nil)
        await old.retryDeletion(id)
        #expect(store.current == replacement)
        #expect(try await makeSession().tokens.validAccessToken() == replacement.accessToken)
    }

    @Test func concurrentRetryAndSaveAlwaysKeepTheReplacement() async throws {
        defer { UserDefaults.standard.removeObject(forKey: pendingKey) }
        let original = GitHubSessionStore(backing: store, pendingKey: pendingKey)
        let reopened = GitHubSessionStore(backing: store, pendingKey: pendingKey)
        try original.save(credentials)
        store.failDeletions(1)
        #expect(throws: GitHubAuthError.credentialsUnreadable) { try original.delete() }
        let id = try #require(original.pendingDeletion)
        let replacement = GitHubCredentials(accessToken: "replacement", refreshToken: nil,
                                             accessExpiresAt: nil, refreshExpiresAt: nil)
        async let retry: Void = original.retryDeletion(id)
        async let save: Void = reopened.save(replacement)
        _ = try await (retry, save)
        #expect(try reopened.load() == replacement)
        #expect(original.pendingDeletion == nil)
    }
}
