#if DEBUG && targetEnvironment(simulator)
import Foundation
import SecureStore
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

    private static func signInCallback(for url: URL) throws -> URL {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        let state = try #require(items?.first { $0.name == "state" }?.value)
        let ticket = String(repeating: "T", count: 43)
        return try #require(URL(string: "tagwerk://jira/callback?state=\(state)&ticket=\(ticket)"))
    }

    private var resource: JiraJSON {
        .object(["id": .string(DemoJira.site.id), "name": .string("Team"),
                 "url": .string(DemoJira.site.url.absoluteString),
                 "scopes": .array(DemoJira.scopes.map(JiraJSON.string))])
    }

    @Test func individualSignInsOnTheSameSiteKeepIdentitySelectionAndCredentialsSeparate() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let tasks = TaskListModel(providers: [], now: testNow, calendar: testCalendar())
        let source = JiraConnection(settings: settings, store: store, transport: network, origin: origin, cacheDirectory: nil) { url in
            try Self.signInCallback(for: url)
        }
        for id in ["test-user", "another-user", "test-user"] {
            try await network.respond("/exchange", rotated, method: "POST")
            try await network.respond("/accessible-resources", .array([resource]))
            try await network.respond("/myself", DemoJira.Service.person.replacing("accountId", with: .string(id)))
            await source.start(in: tasks)
            let provider = try #require(source.provider)
            let stored = try store.load()
            let persisted = try #require(stored)
            #expect(provider.account.accountID == id && persisted.account == provider.account)
            #expect(provider.account.namespace == JiraAccount.namespace(cloud: DemoJira.site.id, accountID: id))
            if id == "another-user" {
                #expect(provider.selection == nil && provider.cachedTasks.isEmpty)
                #expect(tasks.items.isEmpty)
            } else if store.saves == 1 {
                #expect(tasks.items.count == 1)
                provider.choose([])
            } else {
                #expect(provider.selection == [] && provider.cachedTasks.isEmpty)
            }
            #expect(source.disconnect())
            await tasks.unregister(.jira)
            #expect(try store.load() == nil)
            #expect(!provider.api.session.active && provider.cachedTasks.isEmpty)
        }
        let writes = await network.writes()
        #expect(writes.isEmpty)
    }

    @Test func serviceTemplateIsIncludedInTheInstalledApp() throws {
        let url = try #require(JiraServiceSetup.template)
        let archive = try Data(contentsOf: url)
        #expect(archive.starts(with: [0x50, 0x4b, 0x03, 0x04]))
        for file in ["README.md", "README.en.md", "server.mjs", "preflight.mjs", "service.conf.example"] {
            #expect(archive.range(of: Data(file.utf8)) != nil)
        }
    }

    @Test func legacyTrailingSlashKeepsItsOwnIssuerButCannotRefreshOnAnotherHost() async throws {
        let issuer = try #require(URL(string: origin + "/"))
        let token = JiraToken(access: "old-access", refresh: "old-refresh", expires: .distantPast, issuer: issuer)
        let other = JiraOAuth(origin: "https://different.example.invalid", transport: network)
        await #expect(throws: JiraFailure.configuration) { try await other.refresh(token) }
        let requests = await network.recorded()
        #expect(requests.isEmpty)
        try await network.respond("/refresh", rotated, method: "POST")
        let next = try await oauth.refresh(token)
        #expect(next.issuer == oauth.base)
    }

    @Test func anUnconfiguredBuildCannotStartAuthenticationOrTouchExistingCredentials() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let tasks = TaskListModel(providers: [], now: testNow, calendar: testCalendar())
        let source = JiraConnection(settings: settings, store: store, transport: network, origin: "", cacheDirectory: nil) { _ in
            Issue.record("An unconfigured build must not open the system browser.")
            throw JiraFailure.invalidInput
        }
        try store.save(credentials())
        await source.start(in: tasks)
        #expect(!source.isConfigured && source.error == JiraFailure.configuration.message)
        #expect(try store.load() != nil)
        let requests = await network.recorded()
        #expect(requests.isEmpty)
    }

    // The bundled service builds this redirect with URLSearchParams, not URLComponents.
    private var serviceRedirect: String {
        let state = String(repeating: "A", count: 43)
        return "https://auth.atlassian.com/authorize?audience=api.atlassian.com&client_id=test-client" +
            "&scope=read%3Ajira-user+read%3Ajira-work+offline_access+write%3Ajira-work" +
            "&redirect_uri=https%3A%2F%2Fbroker.example.invalid%2Fcallback&state=\(state)&response_type=code&prompt=consent"
    }

    private func prepareServiceCheck() async throws {
        let location = try #require(URL(string: serviceRedirect))
        try await network.respond("/authorize", status: 302, location: location)
        try await network.respond("/exchange", method: "POST", status: 400)
        try await network.respond("/refresh", method: "POST", status: 400)
    }

    @Test func customServiceChecksTheRedirectScopesAndBothRoutesBeforeSelection() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let connection = JiraConnection(settings: settings, store: store, transport: network, origin: "", cacheDirectory: nil)
        for value in ["https://127.0.0.1", "https://local", "https://test..org", "https://name:pass@broker.example.invalid",
                      "https://broker.example.invalid?state=bad", "https://broker.example.invalid//", "https://broker.example.invalid:443",
                      "https://broker.example.invalid/callback", "https://%61.example.org", "https://example.org\\@test.org"] {
            #expect(JiraOAuth.origin(value) == nil)
        }
        let required = "read:jira-user read:jira-work offline_access"
        let state = String(repeating: "A", count: 43)
        func redirect(_ scope: String, host: String = "auth.atlassian.com", callback: String) -> URL {
            var url = URLComponents(string: "https://\(host)/authorize")!
            url.queryItems = ["audience": "api.atlassian.com", "response_type": "code", "client_id": "test-client",
                              "prompt": "consent", "state": state, "scope": scope, "redirect_uri": callback].map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
            return url.url!
        }
        for url in [
            redirect(required, host: "invalid.example.org", callback: origin + "/callback"),
            redirect(required, callback: "https://other.invalid/callback"),
            redirect(required + " manage:jira-configuration", callback: origin + "/callback"),
            redirect(required + " read:board-scope.admin:jira-software", callback: origin + "/callback"),
            redirect("read:jira-user", callback: origin + "/callback")
        ] {
            try await network.respond("/authorize", status: 302, location: url)
            await #expect(throws: JiraFailure.configuration) { try await connection.checkService(origin) }
            #expect(!connection.isConfigured)
        }
        let wrong = try #require(URL(string: serviceRedirect.replacingOccurrences(of: "+", with: "%2B")))
        try await network.respond("/authorize", status: 302, location: wrong)
        await #expect(throws: JiraFailure.configuration) { try await connection.checkService(origin) }
        try await prepareServiceCheck()
        let checked = try await connection.checkService("  HTTPS://BROKER.EXAMPLE.INVALID/  ")
        #expect(checked.grant.write && !checked.grant.boards && !checked.grant.boardConfiguration)
        #expect(!connection.isConfigured && store.saves == 0)
        connection.useService(checked)
        #expect(connection.serviceOrigin?.absoluteString == origin && connection.hasCustomService)
        connection.useService(nil)
        #expect(!connection.isConfigured)
        let requests = await network.recorded()
        #expect(requests.suffix(2).map(\.path) == ["/exchange", "/refresh"])
        #expect(!requests.contains { $0.isWrite })
    }

    @Test func sharedBuildRestoresManualSignInWithoutABundledService() async throws {
        let service = "test.tagwerk.jira." + UUID().uuidString
        let keychain = JiraKeychain(store: SecureStore(service: service))
        defer { try? keychain.delete() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let tasks = TaskListModel(providers: [], now: testNow, calendar: testCalendar())
        let first = JiraConnection(settings: settings, store: keychain, transport: network, origin: "", cacheDirectory: nil) { url in
            #expect(url.host() == "broker.example.invalid")
            return try Self.signInCallback(for: url)
        }
        #expect(first.restore() == nil)
        #expect(!first.isConfigured)
        try await prepareServiceCheck()
        let checked = try await first.checkService(origin)
        let probeCount = await network.recorded().count
        #expect(!first.isConfigured)
        first.useService(checked)
        #expect(first.hasCustomService)
        #expect(try keychain.load() == nil)
        let scopes = ["read:jira-user", "read:jira-work", "offline_access", "write:jira-work"]
        let token = rotated.replacing("requested_scopes", with: .array(scopes.map(JiraJSON.string)))
        try await network.respond("/exchange", token, method: "POST")
        try await network.respond("/accessible-resources", .array([resource]))
        await first.start(in: tasks)
        let account = try #require(first.provider?.account)
        #expect(account.namespace == DemoJira.account.namespace)
        #expect(account.site.grant == checked.grant)
        #expect(try keychain.load()?.token.issuer == checked.origin)

        // A regular update retains the device keychain. No service is supplied by either build.
        let reopened = JiraKeychain(store: SecureStore(service: service))
        let next = JiraConnection(settings: settings, store: reopened, transport: network, origin: "", cacheDirectory: nil) { _ in
            Issue.record("An update must not prompt for a new sign-in.")
            throw JiraFailure.denied
        }
        let provider = try #require(next.restore())
        #expect(next.serviceOrigin == checked.origin && next.hasCustomService)
        let issues = try await provider.openTasks()
        #expect(issues.map(\.jiraKey) == ["APP-42"])
        #expect(provider.account == account)
        let requests = await network.recorded().dropFirst(probeCount)
        #expect(requests.filter { $0.path == "/exchange" }.count == 1)
        #expect(!requests.contains { $0.path == "/refresh" || $0.isWrite })
    }

    @Test func keychainRestoresCustomIssuerAndRotatesOnlyOnceAcrossColdStarts() async throws {
        let service = "test.tagwerk.jira." + UUID().uuidString
        let keychain = JiraKeychain(store: SecureStore(service: service))
        defer { try? keychain.delete() }
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        try keychain.save(credentials())
        try await network.respond("/refresh", rotated, method: "POST")
        for defaultAddress in ["", "https://new-build.example.invalid"] {
            let freshKeychain = JiraKeychain(store: SecureStore(service: service))
            let connection = JiraConnection(settings: settings, store: freshKeychain, transport: network,
                                            origin: defaultAddress, cacheDirectory: nil) { _ in
                Issue.record("A restored session must not reopen the browser.")
                throw JiraFailure.denied
            }
            let provider = try #require(connection.restore())
            #expect(connection.serviceOrigin == oauth.base)
            connection.useService(nil)
            #expect(connection.serviceOrigin == oauth.base)
            let tasks = try await provider.openTasks()
            #expect(tasks.map(\.jiraKey) == ["APP-42"])
            #expect(provider.account == DemoJira.account)
            #expect(try keychain.load()?.token.refresh == "new-refresh")
            if !defaultAddress.isEmpty { #expect(connection.disconnect()) }
        }
        let requests = await network.recorded()
        #expect(requests.filter { $0.path == "/refresh" }.count == 1)
        #expect(!requests.contains { $0.path == "/authorize" || $0.path == "/exchange" || $0.isWrite })
        #expect(try keychain.load() == nil)
    }

    @Test func loginSelectsOnlyAuthorizedCloudSitesAndUsesTheirGateway() async throws {
        let attempt = JiraAuthorization()
        let ticket = String(repeating: "T", count: 43)
        let callback = try #require(URL(string: "tagwerk://jira/callback?state=\(attempt.state)&ticket=\(ticket)"))
        try await network.respond("/exchange", rotated, method: "POST")
        let token = try await oauth.exchange(attempt, callback: callback)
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
        let other = JiraJSON.object(["id": .string("88888888-2222-3333-4444-555555555555"), "name": .string("Other"),
                                     "url": .string("https://other.example.invalid"),
                                     "scopes": .array([.string("read:jira-work"), .string("read:jira-user")])])
        try await network.respond("/accessible-resources", .array([resource, other]))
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
        let count = await network.recorded().count
        await #expect(throws: JiraFailure.rateLimit) { try await source.api.issue("42") }
        #expect(await network.recorded().count == count)
        #expect(source.api.session.active)
        let calls = await network.recorded()
        #expect(!calls.contains { $0.path.hasSuffix("/refresh") })
    }
}
#endif
