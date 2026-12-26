#if DEBUG && targetEnvironment(simulator)
import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct JiraAuthenticationTests {
    private let network = JiraFixture()
    private let store = JiraTestStore()
    private let origin = "https://broker.example.invalid"
    private var oauth: JiraOAuth { JiraOAuth(origin: origin, transport: network) }
    private var rotated: JiraJSON {
        .object(["access_token": .string("new-access"), "refresh_token": .string("new-refresh"), "expires_in": .integer(3600)])
    }

    private func credentials(expires: Date = .distantPast) -> JiraCredentials {
        let token = JiraToken(access: "old-access", refresh: "old-refresh", expires: expires, issuer: oauth.base!)
        return JiraCredentials(account: DemoJira.account, token: token)
    }

    @Test func restoredIdentityIsResolvedFromTheSiteAndNeverSubstitutesAnotherAccount() async throws {
        let data = try JSONEncoder().encode(credentials(expires: .distantFuture))
        let encoded = String(decoding: data, as: UTF8.self)
        #expect(!encoded.contains(DemoJira.account.displayName))
        #expect(!encoded.contains(DemoJira.account.accountID))
        let stored = try JSONDecoder().decode(JiraCredentials.self, from: data)
        #expect(stored.account.namespace == DemoJira.account.namespace)
        #expect(stored.account.accountID.isEmpty)
        let source = DemoJira.provider(transport: network, account: stored.account)
        _ = try await source.openTasks()
        #expect(source.account == DemoJira.account)
        let mismatch = DemoJira.provider(transport: network, account: stored.account)
        try await network.respond("/myself", DemoJira.Service.person.replacing("accountId", with: .string("other")))
        do {
            _ = try await mismatch.openTasks()
            Issue.record("A different Jira account replaced the original identity.")
        } catch TaskWriteError.signedOut {}
        #expect(mismatch.cachedTasks.isEmpty)
    }

    @Test func loginUsesAPublicChallengeAndRejectsMismatchedOrAmbiguousCallbacks() throws {
        for base in ["", "http://example.org", "https://user@example.org", "https://example.org/other",
                     "https://example.org?a", "https://example.org#b", "https://example.org:8080"] {
            #expect(JiraOAuth(origin: base, transport: network).base == nil)
        }
        let attempt = JiraAuthorization()
        let url = attempt.url(base: try #require(oauth.base))
        #expect(url.host() == "broker.example.invalid")
        #expect(!url.absoluteString.contains(attempt.verifier))
        #expect(url.absoluteString.contains("challenge="))
        #expect(attempt.verifier != JiraAuthorization().verifier)
        let ticket = String(repeating: "A", count: 43)
        let valid = "tagwerk://jira/callback?state=\(attempt.state)&ticket=\(ticket)"
        #expect(try attempt.ticket(from: URL(string: valid)!) == ticket)
        for link in [
            valid.replacingOccurrences(of: "tagwerk:", with: "https:"),
            valid.replacingOccurrences(of: "//jira", with: "//github"),
            valid.replacingOccurrences(of: "/callback", with: "/other"),
            valid.replacingOccurrences(of: attempt.state, with: "wrong"),
            valid + "&ticket=\(ticket)", valid + "#more", valid + "&error=denied"
        ] {
            #expect(throws: JiraFailure.denied) { try attempt.ticket(from: URL(string: link)!) }
        }
    }

    @Test func loginSelectsOnlyAuthorizedCloudSitesAndUsesTheirGateway() async throws {
        let attempt = JiraAuthorization()
        let ticket = String(repeating: "T", count: 43)
        let callback = try #require(URL(string: "tagwerk://jira/callback?state=\(attempt.state)&ticket=\(ticket)"))
        try await network.respond("/exchange", rotated, method: "POST")
        let token = try await oauth.exchange(attempt, callback: callback)
        let resource = JiraJSON.object(["id": .string(DemoJira.site.id), "name": .string("Team"),
                                        "url": .string(DemoJira.site.url.absoluteString),
                                        "scopes": .array(DemoJira.scopes.map(JiraJSON.string))])
        try await network.respond("/accessible-resources", .array([
            resource.replacing("scopes", with: .array([.string("read:jira-work")])),
            resource.replacing("scopes", with: .array([.string("read:jira-user")])),
            resource.replacing("id", with: .string("bad/id")),
            resource.replacing("url", with: .string("http://insecure.example.invalid")), resource, resource
        ]))
        let sites = try await oauth.sites(using: token)
        #expect(sites == [DemoJira.site])
        try await network.respond("/myself", DemoJira.Service.person)
        let account = try await oauth.identify(DemoJira.site, using: token)
        #expect(account.account == DemoJira.account)
        let calls = await network.recorded()
        #expect(calls.last?.path == "/ex/jira/\(DemoJira.site.id)/rest/api/3/myself")
        #expect(calls.count == 3)
    }

    @Test func grantsAreBoundToOneCloudAndSurviveTheKeychainRoundTrip() async throws {
        let token = credentials(expires: .distantFuture).token
        let first = JiraJSON.object(["id": .string(DemoJira.site.id), "name": .string("Team"),
                                     "url": .string(DemoJira.site.url.absoluteString),
                                     "scopes": .array(DemoJira.scopes.map(JiraJSON.string))])
        let other = JiraJSON.object(["id": .string("88888888-2222-3333-4444-555555555555"), "name": .string("Other"),
                                     "url": .string("https://other.example.invalid"),
                                     "scopes": .array([.string("read:jira-work"), .string("read:jira-user")])])
        try await network.respond("/accessible-resources", .array([first, other]))
        let sites = try await oauth.sites(using: token)
        #expect(sites.count == 2)
        #expect(sites.first?.canWrite == true)
        let limited = try #require(sites.last)
        #expect(!limited.canReadBoards && !limited.canWrite && !limited.canReadBoardConfiguration)
        let account = try JiraAccount.profile(DemoJira.Service.person, site: limited)
        let data = try JSONEncoder().encode(JiraCredentials(account: account, token: token))
        let restored = try JSONDecoder().decode(JiraCredentials.self, from: data)
        #expect(restored.account.site == limited)
        #expect(restored.account.namespace != DemoJira.account.namespace)
    }

    @Test func legacyKeychainReloadsTheExistingCloudGrantWithoutNewConsent() async throws {
        let site = try #require(JiraSite(id: DemoJira.site.id, name: "Team", url: DemoJira.site.url))
        let legacy = try JiraAccount.profile(DemoJira.Service.person, site: site)
        let token = credentials(expires: .distantFuture).token
        let data = try JSONEncoder().encode(JiraCredentials(account: legacy, token: token))
        let restored = try JSONDecoder().decode(JiraCredentials.self, from: data)
        let session = JiraSession(credentials: restored, store: store, oauth: oauth)
        #expect(!session.account.site.canWrite)
        try await network.respond("/accessible-resources", .array([.object([
            "id": .string(site.id), "name": .string(site.name), "url": .string(site.url.absoluteString),
            "scopes": .array(DemoJira.scopes.map(JiraJSON.string))
        ])]))
        let profile = try await session.restoreIdentity(DemoJira.Service.person)
        #expect(profile == DemoJira.account)
        #expect(try store.load()?.account.site.canWrite == true)
        #expect(try store.load()?.account.namespace == legacy.namespace)
        #expect(store.saves == 1)
        let calls = await network.recorded()
        #expect(calls.count == 1 && calls.first?.path.hasSuffix("/accessible-resources") == true)
    }

    @Test func broaderPreviousConsentCannotOverrideTheDeploymentsReadOnlyPolicy() async throws {
        let restricted = rotated.replacing("requested_scopes", with: .array([.string("read:jira-work"), .string("read:jira-user")]))
        try await network.respond("/refresh", restricted, method: "POST")
        let token = try await oauth.refresh(credentials().token)
        try await network.respond("/accessible-resources", .array([.object([
            "id": .string(DemoJira.site.id), "name": .string("Team"), "url": .string(DemoJira.site.url.absoluteString),
            "scopes": .array(DemoJira.scopes.map(JiraJSON.string))
        ])]))
        let sites = try await oauth.sites(using: token)
        let site = try #require(sites.first)
        #expect(!site.canWrite && !site.canReadBoards && !site.canReadBoardConfiguration)

        let session = JiraSession(credentials: credentials(), store: store, oauth: oauth)
        let api = JiraAPI(session: session, transport: network)
        try await network.respond("/refresh", restricted, method: "POST")
        await #expect(throws: JiraFailure.expired) {
            try await api.request("rest/api/3/issue/42", method: "PUT", write: true)
        }
        let writes = await network.writes()
        #expect(writes.isEmpty && !session.active && store.saves == 0)
    }

    @Test func onlyOneRefreshIsPersistedAcrossConcurrentQueries() async throws {
        let session = JiraSession(credentials: credentials(), store: store, oauth: oauth)
        try await network.respond("/refresh", rotated, method: "POST")
        await network.pause("/refresh")
        let first = Task { try await session.access() }
        try await network.waitForPause()
        let second = Task { try await session.access() }
        await network.resume()
        let a = try await first.value
        let b = try await second.value
        #expect(a == "new-access")
        #expect(a == b)
        #expect(store.saves == 1)
        #expect(try store.load()?.token.refresh == "new-refresh")
        let calls = await network.recorded()
        #expect(calls.count == 1)
        #expect(calls.first?.path == "/refresh")
    }

    @Test func temporarilyLockedKeychainRetriesStorageWithoutReusingAConsumedRefreshToken() async throws {
        let session = JiraSession(credentials: credentials(), store: store, oauth: oauth)
        try await network.respond("/refresh", rotated, method: "POST")
        store.lock(true)
        await #expect(throws: JiraFailure.keychain) { try await session.access() }
        await #expect(throws: JiraFailure.keychain) { try await session.access() }
        store.lock(false)
        let saved = try await session.access()
        let calls = await network.recorded()
        #expect(saved == "new-access" && calls.count == 1)
        #expect(try store.load()?.token.refresh == "new-refresh")
        #expect(store.saves == 1)
    }

    @Test func disconnectDuringRotationNeverRestoresCredentials() async throws {
        let session = JiraSession(credentials: credentials(), store: store, oauth: oauth)
        try await network.respond("/refresh", rotated, method: "POST")
        await network.pause("/refresh")
        let refresh = Task { try await session.access() }
        try await network.waitForPause()
        session.invalidate()
        await network.resume()
        let result = try? await refresh.value
        #expect(result == nil)
        #expect(!session.active)
        #expect(store.saves == 0)
    }

    @Test func aRunningAccountReappliesRestoredSelectionsBeforeReloadWithoutWritingThemBack() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let key = DemoJira.account.namespace
        settings.jiraSelections = [key: ["\(DemoJira.site.id):board:10"]]
        settings.selectedProjectIDs = ["GH-Project"]
        try store.save(credentials(expires: .distantFuture))
        let connection = JiraConnection(settings: settings, store: store, transport: network, origin: origin, cacheDirectory: nil)
        let source = try #require(connection.restore())
        let before = try await source.openTasks()
        #expect(before.count == 1 && !connection.restoreSelection())
        settings.jiraSelections = [key: [], "other": ["other:project:7"]]
        let bytes = settings.jiraSelectionsData
        #expect(connection.restoreSelection())
        #expect(source.selection == [] && source.cachedTasks.isEmpty)
        let empty = try await source.openTasks()
        #expect(empty.isEmpty && settings.jiraSelectionsData == bytes)
        settings.jiraSelections = [:]
        #expect(connection.restoreSelection())
        #expect(source.selection == nil && settings.selectedProjectIDs == ["GH-Project"])
        settings.jiraSelectionsData = Data("invalid".utf8)
        #expect(connection.restoreSelection())
        #expect(source.selection == [] && connection.error != nil)
        #expect(settings.jiraSelectionsData == Data("invalid".utf8))
        source.choose([])
        #expect(connection.error == nil && settings.jiraSelections[key] == [])
    }

    @Test func keychainLockedAtLaunchPreservesTheExistingAccountAndTheGitHubSelection() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.selectedProjectIDs = ["GH-Project"]
        settings.jiraSelections = [DemoJira.account.namespace: []]
        try store.save(credentials(expires: .distantFuture))
        let connection = JiraConnection(settings: settings, store: store, transport: network, origin: origin, cacheDirectory: nil)
        store.lock(true)
        #expect(connection.restore() == nil)
        #expect(connection.retryUnlock)
        #expect(connection.error == JiraFailure.keychain.message)
        store.lock(false)
        let source = try #require(connection.restore())
        #expect(source.account == DemoJira.account)
        #expect(source.selection == [])
        store.lock(true)
        #expect(connection.disconnect() == false)
        #expect(connection.provider === source)
        store.lock(false)
        #expect(connection.disconnect())
        #expect(try store.load() == nil)
        #expect(!source.api.session.active)
        #expect(settings.selectedProjectIDs == ["GH-Project"])
        #expect(settings.jiraSelections[DemoJira.account.namespace] == [])
    }

    @Test func permissionAndRateLimitResponsesAreNeverMisreportedAsARevokedGrant() async throws {
        let source = DemoJira.provider(transport: network)
        try await network.respond("/mypermissions", status: 403)
        await #expect(throws: JiraFailure.access) { try await source.api.permissions("42") }
        try await network.respond("/issue/42", status: 429)
        await #expect(throws: JiraFailure.rateLimit) { try await source.api.issue("42") }
        #expect(source.api.session.active)
        let calls = await network.recorded()
        #expect(!calls.contains { $0.path.hasSuffix("/refresh") })
    }
}
#endif
