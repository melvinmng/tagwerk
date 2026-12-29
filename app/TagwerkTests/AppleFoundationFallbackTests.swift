import AIKit
import Foundation
import SwiftData
import Synchronization
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct AppleFoundationFallbackTests {
    private struct FailingResponder: ResponseStreaming {
        let error: Error
        let emitBeforeError: String?

        func respond(model: String, instructions: String, input: [InputItem], tools: [ToolDefinition],
                     jsonSchema: (name: String, schema: Data)?) -> AsyncThrowingStream<StreamEvent, Error> {
            AsyncThrowingStream { continuation in
                if let emitBeforeError {
                    continuation.yield(.textDelta(emitBeforeError))
                }
                continuation.finish(throwing: error)
            }
        }
    }

    private final class MutableLocalModel: AppleLanguageModelGenerating, @unchecked Sendable {
        private let state: Mutex<(availability: AppleModelAvailability, reply: String, calls: Int)>

        init(availability: AppleModelAvailability, reply: String) {
            state = Mutex((availability, reply, 0))
        }

        var availability: AppleModelAvailability {
            get { state.withLock { $0.availability } }
            set { state.withLock { $0.availability = newValue } }
        }

        var callCount: Int { state.withLock { $0.calls } }

        func generate(instructions: String, prompt: String) async throws -> String {
            let reply = state.withLock { value -> String in
                value.calls += 1
                return value.reply
            }
            return reply
        }
    }

    private final class SpyAIHTTPTransport: AIHTTPTransport, @unchecked Sendable {
        private let recorded = Mutex<[URLRequest]>([])
        private let onData: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

        init(onData: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) = { request in
            let response = HTTPURLResponse(url: request.url ?? URL(string: "https://api.openai.com/v1/models")!,
                                           statusCode: 200, httpVersion: nil, headerFields: nil)!
            let body = Data(#"{"models":[{"slug":"gpt-5","display_name":"GPT-5","visibility":"list","supported_reasoning_levels":[{"effort":"medium"}]}]}"#.utf8)
            return (body, response)
        }) {
            self.onData = onData
        }

        var requests: [URLRequest] { recorded.withLock { $0 } }

        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            recorded.withLock { $0.append(request) }
            return try await onData(request)
        }

        func lines(for request: URLRequest) async throws -> (AsyncThrowingStream<String, Error>, HTTPURLResponse) {
            recorded.withLock { $0.append(request) }
            let response = HTTPURLResponse(url: request.url ?? URL(string: "https://api.openai.com/v1/responses")!,
                                           statusCode: 200, httpVersion: nil, headerFields: nil)!
            let stream = AsyncThrowingStream<String, Error> { continuation in
                continuation.yield(#"data: {"type":"response.output_text.delta","delta":"{\"title\":\"Cloud\",\"summary\":\"Cloud\",\"due\":null}"}"#)
                continuation.yield(#"data: {"type":"response.completed"}"#)
                continuation.finish()
            }
            return (stream, response)
        }
    }

    private final class SpyPageFetcher: PageFetching, @unchecked Sendable {
        private let count = Mutex(0)
        var fetchCount: Int { count.withLock { $0 } }

        func fetch(_ url: URL) async throws -> Data {
            count.withLock { $0 += 1 }
            return Data("<html><body>Rezept</body></html>".utf8)
        }
    }

    private static func makeSignedInAI(settings: AppSettings, transport: SpyAIHTTPTransport,
                                       localModel: any AppleLanguageModelGenerating) -> AIEnvironment {
        let tokens = ChatGPTTokens(accessToken: "valid-token", refreshToken: "refresh-token", idToken: nil,
                                   expiresAt: Date().addingTimeInterval(3600), clientID: "client-id", accountID: nil,
                                   subject: "fixture", scopes: ["chatgpt.tokens.use.direct"])
        let store = InMemoryChatGPTCredentialStore(tokens: tokens, clientID: "client-id")
        let session = ChatGPTSessionStore(store: store, transport: transport)
        let client = ChatGPTClient(session: session, transport: transport)
        return AIEnvironment(session: session, client: client, settings: settings, localModel: localModel)
    }

    private static func collect(_ stream: AsyncThrowingStream<StreamEvent, Error>) async throws -> String {
        var text = ""
        var completed = false
        for try await event in stream {
            switch event {
            case .textDelta(let delta): text += delta
            case .completed: completed = true
            case .functionCall: break
            }
        }
        #expect(completed)
        return text
    }

    // MARK: Strict isolation between local-only and cloud-authorized paths (QA Point 1)

    @Test func staleCachedSignedOutWithLiveKeychainSessionAndNoConsentNeverContactsCloud() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.mailSummaryConsent = false
        settings.appleModelFallbackEnabled = true

        let spy = SpyAIHTTPTransport()
        let local = MutableLocalModel(availability: .available,
                                      reply: #"{"title":"Lokal geprüft","summary":"Nur auf dem Gerät.","due":null}"#)
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)

        // Cached `ai.isSignedIn` starts `false` while live keychain `session.isSignedIn` is `true`!
        #expect(!ai.isSignedIn)
        #expect(await ai.session.isSignedIn)

        let summarizer = MailSummarizer(
            responder: ai.makeHelperResponder(cloudConsent: { settings.mailSummaryConsent }),
            model: { try await ai.selectAuthorizedModel(cloudConsent: { settings.mailSummaryConsent }, allowLocalFallback: true) },
            hasConsent: { settings.mailSummaryConsent },
            allowsLocalOnly: { ai.hasLocalFallback }
        )

        let suggestion = try await summarizer.summarize(subject: "Rechnung", senderName: "Max", body: "Bitte zahlen.")
        #expect(suggestion.title == "Lokal geprüft")
        #expect(local.callCount == 1)
        #expect(spy.requests.isEmpty)
    }

    @Test func staleCachedSignedOutWithNoConsentAndLocalDisabledRejectsWithoutCloudCalls() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.mailSummaryConsent = false
        settings.appleModelFallbackEnabled = false

        let spy = SpyAIHTTPTransport()
        let local = MutableLocalModel(availability: .available, reply: "{}")
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)
        #expect(!ai.isSignedIn)
        #expect(await ai.session.isSignedIn)

        let summarizer = MailSummarizer(
            responder: ai.makeHelperResponder(cloudConsent: { settings.mailSummaryConsent }),
            model: { try await ai.selectAuthorizedModel(cloudConsent: { settings.mailSummaryConsent }, allowLocalFallback: true) },
            hasConsent: { settings.mailSummaryConsent },
            allowsLocalOnly: { ai.hasLocalFallback }
        )

        await #expect(throws: MailSummarizer.Failure.consentMissing) {
            _ = try await summarizer.summarize(subject: "Rechnung", senderName: "Max", body: "Bitte zahlen.")
        }
        #expect(local.callCount == 0)
        #expect(spy.requests.isEmpty)
    }

    @Test func consentRevokedDuringAwaitAbortsBeforePrimarySend() async throws {
        @MainActor final class SettingsHolder {
            let settings: AppSettings
            init(_ settings: AppSettings) { self.settings = settings }
            func revoke() { settings.mailSummaryConsent = false }
        }
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.mailSummaryConsent = true
        settings.appleModelFallbackEnabled = true
        let holder = SettingsHolder(settings)

        let spy = SpyAIHTTPTransport { request in
            // Revoke consent mid-flight while `loadModels()` is awaiting the network.
            await holder.revoke()
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let body = Data(#"{"models":[{"slug":"gpt-5","display_name":"GPT-5","visibility":"list","supported_reasoning_levels":[]}]}"#.utf8)
            return (body, response)
        }
        let local = MutableLocalModel(availability: .available, reply: "{}")
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)

        let summarizer = MailSummarizer(
            responder: ai.makeHelperResponder(cloudConsent: { settings.mailSummaryConsent }),
            model: { try await ai.selectAuthorizedModel(cloudConsent: { settings.mailSummaryConsent }, allowLocalFallback: true) },
            hasConsent: { settings.mailSummaryConsent },
            allowsLocalOnly: { ai.hasLocalFallback }
        )

        await #expect(throws: MailSummarizer.Failure.consentMissing) {
            _ = try await summarizer.summarize(subject: "Vertraulich", senderName: nil, body: "Privat")
        }
        // No `/v1/responses` call may ever have been dispatched after revocation.
        #expect(!spy.requests.contains { $0.url?.path.contains("responses") == true })
        #expect(local.callCount == 0)
    }

    @Test func recipeLinkAndPhotosAndMealPhotosWithoutConsentNeverFetchOrContactCloud() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.shoppingRecipeConsent = false
        settings.mealEstimationConsent = false
        settings.appleModelFallbackEnabled = true

        let spy = SpyAIHTTPTransport()
        let pageSpy = SpyPageFetcher()
        let local = MutableLocalModel(availability: .available, reply: "{}")
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)

        let importer = RecipeImporter(
            responder: ai.makeHelperResponder(cloudConsent: { settings.shoppingRecipeConsent }),
            model: { try await ai.selectAuthorizedModel(cloudConsent: { settings.shoppingRecipeConsent }, allowLocalFallback: true) },
            hasConsent: { settings.shoppingRecipeConsent },
            allowsLocalOnly: { ai.hasLocalFallback },
            fetcher: pageSpy
        )

        await #expect(throws: RecipeImporter.Failure.consentMissing) {
            _ = try await importer.read(.link(URL(string: "https://example.com/recipe")!),
                                        language: .german, categoryNames: [], openItemKeys: [])
        }
        await #expect(throws: RecipeImporter.Failure.consentMissing) {
            _ = try await importer.read(.photos([Data([1, 2, 3])]),
                                        language: .german, categoryNames: [], openItemKeys: [])
        }

        let mealEstimator = MealEstimator(
            responder: ai.makeHelperResponder(cloudConsent: { settings.mealEstimationConsent }),
            model: { try await ai.selectAuthorizedModel(cloudConsent: { settings.mealEstimationConsent }, allowLocalFallback: true) },
            hasConsent: { settings.mealEstimationConsent },
            allowsLocalOnly: { ai.hasLocalFallback }
        )
        await #expect(throws: MealEstimator.Failure.consentMissing) {
            _ = try await mealEstimator.estimate(text: "Salat", jpeg: Data([1, 2, 3]))
        }

        #expect(pageSpy.fetchCount == 0)
        #expect(spy.requests.isEmpty)
        #expect(local.callCount == 0)
    }

    @Test func localAvailabilityDroppingMidFlightNeverFallsOverToCloud() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.mailSummaryConsent = false
        settings.appleModelFallbackEnabled = true

        let spy = SpyAIHTTPTransport()
        let local = MutableLocalModel(availability: .available, reply: "{}")
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)
        let responder = ai.makeHelperResponder(cloudConsent: { settings.mailSummaryConsent })

        let slug = try await ai.selectAuthorizedModel(cloudConsent: { settings.mailSummaryConsent }, allowLocalFallback: true)
        #expect(slug == FallbackResponder.localModelSlug)

        // Availability drops before execution.
        local.availability = .unavailable
        await #expect(throws: ChatGPTError.notSignedIn) {
            _ = try await Self.collect(responder.respond(model: slug, instructions: "", input: [.user("Test")], tools: [], jsonSchema: nil))
        }
        #expect(spy.requests.isEmpty)
    }

    @Test func toolAndImageRequestsWithoutCloudConsentNeverContactCloud() async {
        let spy = SpyAIHTTPTransport()
        let tokens = ChatGPTTokens(accessToken: "valid", refreshToken: "refresh", idToken: nil,
                                   expiresAt: Date().addingTimeInterval(3600), clientID: "cid", accountID: nil,
                                   subject: "fixture", scopes: ["chatgpt.tokens.use.direct"])
        let session = ChatGPTSessionStore(store: InMemoryChatGPTCredentialStore(tokens: tokens, clientID: "cid"), transport: spy)
        let client = ChatGPTClient(session: session, transport: spy)
        let local = MutableLocalModel(availability: .available, reply: "local")
        let responder = FallbackResponder(primary: client, local: local,
                                          isFallbackEnabled: { true }, isCloudAuthorized: { false })
        let tool = ToolDefinition(name: "list_tasks", description: "List", parameters: Data("{}".utf8))

        await #expect(throws: CloudConsentDeniedError.self) {
            _ = try await Self.collect(responder.respond(model: "gpt-5", instructions: "", input: [.user("Hi")], tools: [tool], jsonSchema: nil))
        }
        await #expect(throws: CloudConsentDeniedError.self) {
            _ = try await Self.collect(responder.respond(model: "gpt-5", instructions: "",
                                                         input: [.userImage(text: "Photo", jpeg: Data([1, 2]))],
                                                         tools: [], jsonSchema: nil))
        }
        #expect(spy.requests.isEmpty)
        #expect(local.callCount == 0)
    }

    // MARK: Core fallback behavior

    @Test func fallsBackToLocalModelOnRecoverableNetworkErrorForAuthorizedTextRequests() async throws {
        let local = MutableLocalModel(availability: .available, reply: "```json\n{\"ok\":true}\n```")
        let responder = FallbackResponder(primary: FailingResponder(error: ChatGPTError.network, emitBeforeError: nil),
                                          local: local, isFallbackEnabled: { true }, isCloudAuthorized: { true })
        let result = try await Self.collect(responder.respond(
            model: "gpt-5",
            instructions: "Return JSON",
            input: [.user("Test")],
            tools: [],
            jsonSchema: (name: "test", schema: Data("{}".utf8))
        ))
        #expect(result == "{\"ok\":true}")
    }

    @Test func doesNotFallbackAfterPrimaryEmittedPartialOutput() async {
        let local = MutableLocalModel(availability: .available, reply: "local")
        let responder = FallbackResponder(primary: FailingResponder(error: ChatGPTError.network, emitBeforeError: "partial"),
                                          local: local, isFallbackEnabled: { true }, isCloudAuthorized: { true })
        await #expect(throws: ChatGPTError.self) {
            _ = try await Self.collect(responder.respond(model: "gpt-5", instructions: "", input: [.user("Hi")], tools: [], jsonSchema: nil))
        }
    }

    @Test func extractJSONStripsMarkdownCodeFences() {
        #expect(FallbackResponder.extractJSON(from: "```json\n{\"a\":1}\n```") == "{\"a\":1}")
        #expect(FallbackResponder.extractJSON(from: "  {\"a\":1}  ") == "{\"a\":1}")
    }
}
