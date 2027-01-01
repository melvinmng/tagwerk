import AIKit
import Foundation
import Observation

/// The ChatGPT side of the app: session, client, model choice and sign-in.
///
/// Nothing here contacts OpenAI on its own (design §8.4): the model list is loaded only when the
/// user opens the model page, plans or chats.
@MainActor
@Observable
final class AIEnvironment {
    /// The model list is fetched again after this age.
    static let modelListMaxAge: TimeInterval = 24 * 3600

    let sharing: ChatSharing
    let session: ChatGPTSessionStore
    let client: ChatGPTClient
    let localModel: any AppleLanguageModelGenerating
    private let settings: AppSettings
    @ObservationIgnored private let now: @Sendable () -> Date

    private(set) var isSignedIn = false
    private(set) var accountEmail: String?
    private(set) var pendingTokenDeletion: UUID?
    @ObservationIgnored private(set) var accountGeneration = 0
    private(set) var appleModelAvailability: AppleModelAvailability = .unavailable
    /// Selectable models in server order, from the last successful fetch.
    private(set) var models: [AIModel] = []
    private(set) var modelsFetchedAt: Date?
    /// Set when the chosen model disappeared and "Automatisch" took over; shown on the next call.
    var modelFallbackNotice = false

    init(session: ChatGPTSessionStore, client: ChatGPTClient, settings: AppSettings,
         localModel: any AppleLanguageModelGenerating = SystemAppleLanguageModel(),
         sharingDefaults: UserDefaults = .standard,
         now: @escaping @Sendable () -> Date = Date.init) {
        self.sharing = ChatSharing(defaults: sharingDefaults)
        self.session = session
        self.client = client
        self.localModel = localModel
        self.settings = settings
        self.now = now
        self.appleModelAvailability = localModel.availability
        self.models = settings.aiModelsData.flatMap { try? JSONDecoder().decode([AIModel].self, from: $0) } ?? []
        self.modelsFetchedAt = settings.aiModelsFetchedAt
    }

    var appleModelFallbackEnabled: Bool {
        get { settings.appleModelFallbackEnabled }
        set { settings.appleModelFallbackEnabled = newValue }
    }

    var hasLocalFallback: Bool {
        localModel.availability == .available && settings.appleModelFallbackEnabled
    }

    /// Creates a responder bound to a specific cloud consent gate. Without cloud consent, only the local Apple model
    /// can ever run and `client` is physically unreachable even if a keychain session exists.
    func makeHelperResponder(cloudConsent: @escaping @MainActor () -> Bool) -> FallbackResponder {
        FallbackResponder(
            primary: client,
            local: localModel,
            isFallbackEnabled: { [weak self] in
                await MainActor.run { self?.settings.appleModelFallbackEnabled ?? false }
            },
            isCloudAuthorized: {
                await MainActor.run { cloudConsent() }
            }
        )
    }

    /// Reads the sign-in state from the keychain; sends nothing.
    func refreshAccount() async {
        let generation = accountGeneration
        let state = await session.accountState
        guard generation == accountGeneration else { return }
        isSignedIn = state.signedIn
        accountEmail = state.email
        pendingTokenDeletion = state.pendingDeletion
        appleModelAvailability = localModel.availability
    }

    /// The model list, from the cache while it is younger than a day unless `force` is set.
    @discardableResult
    func loadModels(force: Bool = false) async throws -> [AIModel] {
        // Lists stored before reasoning levels were read count as outdated.
        if !force, !models.isEmpty, models.contains(where: { !$0.reasoningLevels.isEmpty }), let fetchedAt = modelsFetchedAt,
           now().timeIntervalSince(fetchedAt) < Self.modelListMaxAge {
            return models
        }
        let generation = accountGeneration
        let fresh = try await client.models()
        guard generation == accountGeneration else { throw ChatGPTError.notSignedIn }
        models = fresh
        modelsFetchedAt = now()
        settings.aiModelsData = try? JSONEncoder().encode(fresh)
        settings.aiModelsFetchedAt = modelsFetchedAt
        return fresh
    }

    /// The slug to use for a ChatGPT cloud call: the chosen model if it still exists, otherwise the first one ("Automatisch").
    func selectedModel() async throws -> String {
        guard await session.isSignedIn else { throw ChatGPTError.notSignedIn }
        let list: [AIModel]
        do {
            list = try await loadModels()
        } catch let error as ChatGPTError where !models.isEmpty && error != .invalidUser && error != .notSignedIn {
            // A stale list is better than no call at all.
            list = models
        }
        var chosen = list.first
        if let slug = settings.aiModelSlug {
            if let match = list.first(where: { $0.slug == slug }) {
                chosen = match
            } else {
                settings.aiModelSlug = nil
                modelFallbackNotice = true
            }
        }
        guard let model = chosen else { throw ChatGPTError.server(200, "no_models") }
        client.options.reasoningEffort = effectiveReasoning(for: model)
        return model.slug
    }

    /// Strictly separates local-only execution from cloud-authorized ChatGPT execution.
    /// When `cloudConsent()` is false, this method NEVER checks the cloud session, NEVER fetches remote models
    /// and NEVER returns a cloud slug — even if a keychain session exists.
    func selectAuthorizedModel(cloudConsent: @escaping @MainActor () -> Bool, allowLocalFallback: Bool) async throws -> String {
        if !cloudConsent() {
            guard allowLocalFallback && hasLocalFallback else { throw CloudConsentDeniedError() }
            return FallbackResponder.localModelSlug
        }
        guard await session.isSignedIn else {
            guard allowLocalFallback && hasLocalFallback else { throw ChatGPTError.notSignedIn }
            return FallbackResponder.localModelSlug
        }
        guard cloudConsent() else { throw CloudConsentDeniedError() }
        let slug: String
        do {
            slug = try await selectedModel()
        } catch {
            if allowLocalFallback && hasLocalFallback && FallbackResponder.isRecoverableFallbackError(error) {
                return FallbackResponder.localModelSlug
            }
            throw error
        }
        guard cloudConsent() else { throw CloudConsentDeniedError() }
        return slug
    }

    /// The model the settings point to ("Automatisch": the first of the list), from the stored list.
    var currentModel: AIModel? {
        models.first { $0.slug == settings.aiModelSlug } ?? models.first
    }

    var selectedReasoning: String? {
        get { settings.aiReasoningEffort }
        set { settings.aiReasoningEffort = newValue }
    }

    /// The chosen effort if the model supports it; otherwise "Automatisch" (and the setting falls back).
    func effectiveReasoning(for model: AIModel) -> String? {
        guard let effort = settings.aiReasoningEffort else { return nil }
        guard model.reasoningLevels.contains(effort) else {
            settings.aiReasoningEffort = nil
            return nil
        }
        return effort
    }

    /// Name of an effort level in the app language.
    static func reasoningName(_ level: String) -> String {
        switch level {
        case "minimal": String(localized: "Minimal")
        case "low": String(localized: "Niedrig")
        case "medium": String(localized: "Mittel")
        case "high": String(localized: "Hoch")
        case "xhigh": String(localized: "Sehr hoch")
        case "max": String(localized: "Maximal")
        case "ultra": String(localized: "Ultra")
        default: level
        }
    }

    var selectedModelSlug: String? {
        get { settings.aiModelSlug }
        set { settings.aiModelSlug = newValue }
    }

    func signIn(authenticator: WebAuthenticating) async throws {
        try await ChatGPTLogin(session: session, authenticator: authenticator).signIn()
        accountGeneration += 1
        sharing.reset()
        await refreshAccount()
    }

    /// Deletes the tokens and forgets the model choice and list.
    func signOut() async {
        sharing.reset()
        accountGeneration += 1
        client.options.reasoningEffort = nil
        settings.aiModelSlug = nil
        settings.aiReasoningEffort = nil
        settings.aiModelsData = nil
        settings.aiModelsFetchedAt = nil
        models = []
        modelsFetchedAt = nil
        modelFallbackNotice = false
        isSignedIn = false
        accountEmail = nil
        await deleteTokens(retrying: nil)
    }

    func retryTokenDeletion(_ request: UUID) async {
        await deleteTokens(retrying: request)
    }

    private func deleteTokens(retrying request: UUID?) async {
        do {
            if let request {
                try await session.retryTokenDeletion(request)
            } else {
                try await session.signOut()
            }
        } catch {
            pendingTokenDeletion = await session.pendingTokenDeletion
            return
        }
        await refreshAccount()
    }
}

extension AIEnvironment {
    /// Production wiring: keychain session and URLSession transport. With `-TagwerkDemoAI` in the
    /// simulator, a signed-in demo session with scripted answers instead.
    static func make(settings: AppSettings, localModel: (any AppleLanguageModelGenerating)? = nil) -> AIEnvironment {
        let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil || UITestMode.isActive
        var resolvedLocal: any AppleLanguageModelGenerating = localModel
            ?? (isTestHost ? UnavailableAppleLanguageModel() : SystemAppleLanguageModel())
        #if DEBUG && targetEnvironment(simulator)
        if localModel == nil, UITestMode.isActive, ProcessInfo.processInfo.arguments.contains("-TagwerkLocalPreview") {
            resolvedLocal = DemoLocalPreview()
        }
        if ProcessInfo.processInfo.arguments.contains(DemoAITransport.launchArgument) {
            let transport = DemoAITransport()
            let store = InMemoryChatGPTCredentialStore(tokens: DemoAITransport.tokens, clientID: "demo")
            if UITestMode.isActive && ProcessInfo.processInfo.arguments.contains("-TagwerkFailChatGPTDeletion") {
                store.failNextDeletion()
            }
            let session = ChatGPTSessionStore(store: store, transport: transport)
            return AIEnvironment(session: session, client: ChatGPTClient(session: session, transport: transport),
                                 settings: settings, localModel: resolvedLocal)
        }
        #endif
        let transport = URLSessionAITransport()
        let session = ChatGPTSessionStore(store: KeychainChatGPTCredentialStore(), transport: transport)
        return AIEnvironment(session: session, client: ChatGPTClient(session: session, transport: transport),
                             settings: settings, localModel: resolvedLocal)
    }
}

extension AIEnvironment {
    func allowsLocalHelper(_ tool: LocalHelperTool) -> Bool {
        hasLocalFallback && (tool != .brainDump || settings.notesModuleEnabled != false)
    }
}
