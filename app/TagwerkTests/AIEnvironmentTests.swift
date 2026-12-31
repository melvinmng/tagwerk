import AIKit
import Foundation
import SwiftData
import Testing
@testable import Tagwerk

@MainActor
struct AIEnvironmentTests {
    let transport = FakeAITransport()
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    /// Held for the whole test: settings objects die with their container.
    let container: ModelContainer

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
    }
    static let modelsBody = #"{"models":[{"slug":"gpt-a","display_name":"GPT-A","visibility":"list","default_reasoning_level":"low","supported_reasoning_levels":[{"effort":"low"},{"effort":"high"}]},{"slug":"gpt-b","display_name":"GPT-B","visibility":"list","supported_reasoning_levels":[{"effort":"medium"}]}]}"#

    func make(signedIn: Bool = true, slug: String? = nil, sharingDefaults: UserDefaults = .standard,
              clock: @escaping @Sendable () -> Date) throws
        -> (AIEnvironment, AppSettings, InMemoryChatGPTCredentialStore) {
        let settings = try AppSettings.current(in: container.mainContext)
        settings.aiModelSlug = slug
        let store = InMemoryChatGPTCredentialStore(tokens: signedIn ? .valid(now: now) : nil, clientID: "oaiapp_test")
        let session = ChatGPTSessionStore(store: store, transport: transport, now: clock)
        let environment = AIEnvironment(session: session, client: ChatGPTClient(session: session, transport: transport),
                                        settings: settings, sharingDefaults: sharingDefaults, now: clock)
        return (environment, settings, store)
    }

    func make(signedIn: Bool = true, slug: String? = nil) throws -> (AIEnvironment, AppSettings, InMemoryChatGPTCredentialStore) {
        let now = self.now
        return try make(signedIn: signedIn, slug: slug, clock: { now })
    }

    @Test func creating_sendsNothing() async throws {
        let (environment, _, _) = try make()
        await environment.refreshAccount()
        #expect(environment.isSignedIn)
        #expect(transport.requests.isEmpty)
    }

    @Test func selectedModel_automatic_usesFirst() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let (environment, _, _) = try make()
        #expect(try await environment.selectedModel() == "gpt-a")
    }

    @Test func selectedModel_storedSlug_isUsed() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let (environment, _, _) = try make(slug: "gpt-b")
        #expect(try await environment.selectedModel() == "gpt-b")
        #expect(!environment.modelFallbackNotice)
    }

    @Test func selectedModel_storedSlugMissing_fallsBackToAutomatic() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let (environment, settings, _) = try make(slug: "gpt-gone")
        #expect(try await environment.selectedModel() == "gpt-a")
        #expect(settings.aiModelSlug == nil)
        #expect(environment.modelFallbackNotice)
    }

    @Test func models_cachedForADay_thenFetchedAgain() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        transport.enqueue("/v1/models", Self.modelsBody)
        let clock = MutableClock(now)
        let (environment, _, _) = try make(clock: { clock.now })
        _ = try await environment.selectedModel()
        _ = try await environment.selectedModel()
        #expect(transport.requests.count == 1)
        clock.now = now.addingTimeInterval(25 * 3600)
        _ = try await environment.selectedModel()
        #expect(transport.requests.count == 2)
    }

    @Test func models_forceRefresh_fetchesAgain() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        transport.enqueue("/v1/models", #"{"models":[{"slug":"gpt-c","display_name":"GPT-C","visibility":"list"}]}"#)
        let (environment, _, _) = try make()
        _ = try await environment.loadModels()
        let refreshed = try await environment.loadModels(force: true)
        #expect(refreshed.map(\.slug) == ["gpt-c"])
        #expect(environment.models.map(\.slug) == ["gpt-c"])
    }

    @Test func models_fetchFails_usesStaleCache() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let clock = MutableClock(now)
        let (environment, _, _) = try make(clock: { clock.now })
        _ = try await environment.loadModels()
        clock.now = now.addingTimeInterval(25 * 3600)
        #expect(try await environment.selectedModel() == "gpt-a")
    }

    @Test func models_survive_newEnvironment() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let settings = try AppSettings.current(in: container.mainContext)
        let now = self.now
        let store = InMemoryChatGPTCredentialStore(tokens: .valid(now: now))
        let session = ChatGPTSessionStore(store: store, transport: transport, now: { now })
        let client = ChatGPTClient(session: session, transport: transport)
        _ = try await AIEnvironment(session: session, client: client, settings: settings, now: { now }).loadModels()
        let second = AIEnvironment(session: session, client: client, settings: settings, now: { now })
        #expect(second.models.map(\.slug) == ["gpt-a", "gpt-b"])
        _ = try await second.selectedModel()
        #expect(transport.requests.count == 1)
    }

    @Test func reasoning_supportedEffort_isSent() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let (environment, settings, _) = try make()
        settings.aiReasoningEffort = "high"
        _ = try await environment.selectedModel()
        #expect(environment.client.options.reasoningEffort == "high")
        #expect(environment.currentModel?.defaultReasoning == "low")
    }

    @Test func reasoning_unsupportedByModel_fallsBackToAutomatic() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let (environment, settings, _) = try make(slug: "gpt-b")
        settings.aiReasoningEffort = "high"
        _ = try await environment.selectedModel()
        #expect(environment.client.options.reasoningEffort == nil)
        #expect(settings.aiReasoningEffort == nil)
    }

    @Test func signOut_failedDeletionResetsLocalStateAndOffersRetry() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let suite = "test.chatgpt.sharing.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["tasks"], forKey: "chat.allowedAreas.v1")
        let now = self.now
        let (environment, settings, store) = try make(slug: "gpt-b", sharingDefaults: defaults, clock: { now })
        await environment.refreshAccount()
        #expect(environment.sharing.allowed.contains(.tasks))
        environment.sharing.begin("Test")
        environment.selectedReasoning = "medium"
        _ = try await environment.selectedModel()
        store.failNextDeletion()
        await environment.signOut()
        await environment.refreshAccount()

        let request = try #require(environment.pendingTokenDeletion)
        #expect(!environment.isSignedIn)
        #expect(environment.accountEmail == nil)
        #expect(!environment.sharing.active)
        #expect(environment.sharing.allowed.isEmpty)
        #expect(ChatSharing(defaults: defaults).allowed.isEmpty)
        #expect(settings.aiModelSlug == nil)
        #expect(settings.aiReasoningEffort == nil)
        #expect(environment.client.options.reasoningEffort == nil)
        #expect(environment.models.isEmpty)
        #expect(environment.modelsFetchedAt == nil)
        #expect(settings.aiModelsData == nil)
        #expect(settings.aiModelsFetchedAt == nil)
        #expect(store.tokens != nil)
        await environment.retryTokenDeletion(request)
        #expect(environment.pendingTokenDeletion == nil)
        #expect(store.tokens == nil)
        #expect(!environment.isSignedIn)
        #expect(transport.requests.count == 1)
    }

    @Test func signOut_clearsTokensAndModel() async throws {
        transport.enqueue("/v1/models", Self.modelsBody)
        let (environment, settings, store) = try make(slug: "gpt-b")
        _ = try await environment.loadModels()
        await environment.signOut()
        #expect(store.tokens == nil)
        #expect(settings.aiModelSlug == nil)
        #expect(environment.models.isEmpty)
        #expect(settings.aiModelsData == nil)
        #expect(!environment.isSignedIn)
    }

    @Test func selectedModel_signedOut_throwsNotSignedIn() async throws {
        let (environment, _, _) = try make(signedIn: false)
        await #expect(throws: ChatGPTError.notSignedIn) { try await environment.selectedModel() }
        #expect(transport.requests.isEmpty)
    }
}

/// A clock tests can move forward.
final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ start: Date) { value = start }
    var now: Date {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

struct AIStatusMessageTests {
    @Test func missingPlanPermissionIsDistinctFromOtherFailures() {
        let permission = AIStatusMessage.signInFailure(ChatGPTAuthError.planPermissionMissing)
        #expect(permission.isWarning)
        #expect(permission.text.contains("Plus") && permission.text.contains("Pro"))
        #expect(permission.text.contains("erlaube"))
        let failures: [ChatGPTAuthError] = [
            .network, .authorizationFailed("access_denied"),
            .tokenExchangeFailed(status: 401, code: nil), .tokenExchangeFailed(status: 403, code: "denied")
        ]
        for failure in failures {
            let message = AIStatusMessage.signInFailure(failure)
            #expect(message.isWarning)
            #expect(!message.text.contains("Plus") && !message.text.contains("Free"))
        }
        #expect(AIStatusMessage.signInFailure(ChatGPTAuthError.network).text.contains("Internetverbindung"))
    }

    @Test func cancelled_isGreyNotWarning() {
        #expect(AIStatusMessage.signInFailure(ChatGPTAuthError.cancelled) == AIStatusMessage(text: "Anmeldung abgebrochen.", isWarning: false))
    }

    @Test func portInUse_isWarningWithUserMessage() {
        let message = AIStatusMessage.signInFailure(ChatGPTAuthError.portInUse)
        #expect(message.isWarning)
        #expect(message.text.hasPrefix("Die Anmeldung braucht Port 1455"))
    }

    @Test func relativeListDate_todayYesterdayOlder() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 12))!
        let today = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 9, minute: 12))!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let older = calendar.date(byAdding: .day, value: -3, to: today)!
        #expect(AISettingsView.relative(today, now: now, calendar: calendar).hasPrefix("heute "))
        #expect(AISettingsView.relative(yesterday, now: now, calendar: calendar).hasPrefix("gestern "))
        #expect(!AISettingsView.relative(older, now: now, calendar: calendar).hasPrefix("heute"))
    }
}
