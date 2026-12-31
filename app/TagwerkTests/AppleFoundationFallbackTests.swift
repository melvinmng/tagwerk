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
        private let beforeReply: @Sendable () async throws -> Void
        private let prompts = Mutex<[String]>([])
        var inputs: [String] { prompts.withLock { $0 } }
        private let state: Mutex<(availability: AppleModelAvailability, reply: String, calls: Int)>

        init(availability: AppleModelAvailability, reply: String,
             beforeReply: @escaping @Sendable () async throws -> Void = {}) {
            self.beforeReply = beforeReply
            state = Mutex((availability, reply, 0))
        }

        var availability: AppleModelAvailability {
            get { state.withLock { $0.availability } }
            set { state.withLock { $0.availability = newValue } }
        }

        var callCount: Int { state.withLock { $0.calls } }

        func generate(instructions: String, prompt: String) async throws -> String {
            prompts.withLock { $0.append(prompt) }
            let reply = state.withLock { value -> String in
                value.calls += 1
                return value.reply
            }
            try await beforeReply()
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

extension AppleFoundationFallbackTests {
    @Test func registeredChatToolsStayOutsideLocalPreviews() async throws {
        let env = try NoteLockSearchTests().environment
        let registry = ChatRegistry(owner: env.assistant, handler: env.assistant.tools)
        let definitions = registry.definitions
        let names = Set(definitions.map(\.name))
        #expect(names.contains("current_plan"))
        #expect(names.contains("create_task"))
        #expect(names.isDisjoint(with: LocalHelperTool.allCases.map(\.rawValue)))
        #expect(LocalHelperTool.allCases.count == 3)
        let spy = SpyAIHTTPTransport()
        let local = MutableLocalModel(availability: .available, reply: "unexpected")
        let ai = Self.makeSignedInAI(settings: env.settings, transport: spy, localModel: local)
        let responder = ai.makeHelperResponder(cloudConsent: { true })
        await #expect(throws: ChatGPTError.notSignedIn) {
            _ = try await Self.collect(responder.respond(model: FallbackResponder.localModelSlug, instructions: "",
                                                         input: [.user("Test")], tools: definitions, jsonSchema: nil))
        }
        #expect(local.callCount == 0)
        #expect(spy.requests.isEmpty)
    }

    @Test func localBrainDumpWritesOnlyConfirmedProposalsOnce() async throws {
        let rig = try NoteFieldModelTests()
        let settings = try AppSettings.current(in: rig.container.mainContext)
        let field = NoteFieldModel(store: rig.store, kind: .morning, day: rig.day)
        field.text = "Treffen planen und Raum buchen"
        field.flush()
        let local = MutableLocalModel(availability: .available, reply: #"{"text":"Treffen","tasks":["Raum buchen","Termin suchen"]}"#)
        let spy = SpyAIHTTPTransport()
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)
        let provider = FakeTaskProvider(source: .local)
        let remote = FakeTaskProvider(source: .github)
        let list = TaskListModel(providers: [remote, provider])
        let rejected = try LocalHelper(source: .brainDump(field), ai: ai)
        try await rejected.generate()
        rejected.cancel()
        #expect(throws: LocalHelperError.unavailable) { try rejected.confirmNote(in: rig.store) }
        let helper = try LocalHelper(source: .brainDump(field), ai: ai)
        try await helper.generate()
        #expect(helper.preview?.tasks.count == 2)
        #expect(rig.store.count == 1 && provider.createdDrafts.isEmpty)
        await #expect(throws: LocalHelperError.unavailable) { try await helper.confirmTask("Other", in: list) }
        try await helper.confirmTask("Raum buchen", in: list)
        await #expect(throws: LocalHelperError.unavailable) { try await helper.confirmTask("Raum buchen", in: list) }
        try helper.confirmNote(in: rig.store)
        #expect(throws: LocalHelperError.unavailable) { try helper.confirmNote(in: rig.store) }
        #expect(rig.store.count == 2 && field.localBrainDump == field.text)
        #expect(provider.createdDrafts.map(\.title) == ["Raum buchen"])
        #expect(remote.createdDrafts.isEmpty && remote.openTasksCalls == 0)
        #expect(spy.requests.isEmpty)
    }

    @Test func localBrainDumpChecksProtectionBeforeReadingAndBeforeConfirming() async throws {
        let rig = try NoteFieldModelTests()
        let settings = try AppSettings.current(in: rig.container.mainContext)
        let local = MutableLocalModel(availability: .available, reply: #"{"text":"Plan","tasks":[]}"#)
        let spy = SpyAIHTTPTransport()
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)
        let dream = NoteFieldModel(store: rig.store, kind: .dream, day: rig.day)
        dream.text = "Hidden"
        dream.flush()
        #expect(throws: LocalHelperError.unavailable) { try LocalHelper(source: .brainDump(dream), ai: ai) }
        let field = NoteFieldModel(store: rig.store, kind: .evening, day: rig.day)
        field.text = "Evening"
        field.flush()
        let id = try #require(field.noteID)
        settings.notesModuleEnabled = false
        #expect(throws: LocalHelperError.unavailable) { try LocalHelper(source: .brainDump(field), ai: ai) }
        settings.notesModuleEnabled = true
        let first = try LocalHelper(source: .brainDump(field), ai: ai)
        rig.store.setLocked([id], true)
        await #expect(throws: LocalHelperError.unavailable) { try await first.generate() }
        #expect(throws: LocalHelperError.unavailable) { try LocalHelper(source: .brainDump(field), ai: ai) }
        #expect(local.inputs.isEmpty)
        rig.store.setLocked([id], false)
        let second = try LocalHelper(source: .brainDump(field), ai: ai)
        try await second.generate()
        rig.store.setLocked([id], true)
        #expect(second.preview == nil)
        #expect(throws: LocalHelperError.unavailable) { try second.confirmNote(in: rig.store) }
        #expect(rig.store.count == 2 && local.inputs == ["Evening"])
        #expect(spy.requests.isEmpty)
    }

    @Test func localMailWithCloudConsentUsesOnlyRedactedMessageAndRequiresAcceptance() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.mailSummaryConsent = true
        let spy = SpyAIHTTPTransport()
        let local = MutableLocalModel(availability: .available, reply: #"{"text":"Bitte prüfen","tasks":[]}"#)
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)
        let summarizer = MailSummarizer(responder: ai.makeHelperResponder(cloudConsent: { true }),
                                        model: { "cloud" }, hasConsent: { true })
        let message = MailMessage(subject: "Review", senderName: "Sender", senderAddress: "sender@example.org",
                                  messageID: "tracking", bodyText: "Review for test@example.org")
        let mail = MailTaskModel(mail: message, summarizer: summarizer, hasConsent: { true },
                                 grantConsent: { Issue.record("Unexpected consent change") })
        let helper = try LocalHelper(source: .mail(mail), ai: ai)
        try await helper.generate()
        #expect(local.inputs == ["Review\nReview for [Adresse]"])
        #expect(mail.notes.isEmpty && !mail.showsConsent)
        try helper.confirmMail()
        #expect(mail.notes == "Bitte prüfen" && mail.title == "Review" && mail.due == nil)
        #expect(spy.requests.isEmpty)
    }

    @Test func localPreviewRejectsUnexpectedOutputOrUnavailableModelWithoutNetwork() async throws {
        let env = try NoteLockSearchTests().environment
        let mail = env.makeMailTaskModel(text: "Synthetic body")
        let spy = SpyAIHTTPTransport()
        for invalid in ["No JSON", #"{"text":" ","tasks":[]}"#, #"{"text":"x","tasks":["write"]}"#,
                        #"{"text":"x","tasks":[],"tool":"create_task"}"#, #"{"text":"password","tasks":[]}"#] {
            let local = MutableLocalModel(availability: .available, reply: invalid)
            let ai = Self.makeSignedInAI(settings: env.settings, transport: spy, localModel: local)
            let helper = try LocalHelper(source: .mail(mail), ai: ai)
            await #expect(throws: LocalHelperError.invalid) { try await helper.generate() }
            #expect(helper.preview == nil)
        }
        let local = MutableLocalModel(availability: .available, reply: "unexpected")
        let ai = Self.makeSignedInAI(settings: env.settings, transport: spy, localModel: local)
        let helper = try LocalHelper(source: .mail(mail), ai: ai)
        ai.appleModelFallbackEnabled = false
        await #expect(throws: LocalHelperError.unavailable) { try await helper.generate() }
        ai.appleModelFallbackEnabled = true
        local.availability = .modelNotReady
        #expect(throws: LocalHelperError.unavailable) { try LocalHelper(source: .mail(mail), ai: ai) }
        #expect(local.callCount == 0 && spy.requests.isEmpty && mail.notes.isEmpty)
    }

    @Test func localRefusalAndRevocationDuringGenerationDiscardTheReply() async throws {
        let rig = try NoteFieldModelTests()
        let field = NoteFieldModel(store: rig.store, kind: .morning, day: rig.day)
        field.text = "Review meeting"
        field.flush()
        let id = try #require(field.noteID)
        let settings = try AppSettings.current(in: rig.container.mainContext)
        let spy = SpyAIHTTPTransport()
        struct Refusal: Error {}
        let refused = MutableLocalModel(availability: .available, reply: "") { throw Refusal() }
        let first = try LocalHelper(source: .brainDump(field),
                                    ai: Self.makeSignedInAI(settings: settings, transport: spy, localModel: refused))
        await #expect(throws: Refusal.self) { try await first.generate() }
        #expect(first.preview == nil)
        let store = rig.store
        let local = MutableLocalModel(availability: .available, reply: #"{"text":"Meeting","tasks":[]}"#) {
            await store.setLocked([id], true)
        }
        let second = try LocalHelper(source: .brainDump(field),
                                     ai: Self.makeSignedInAI(settings: settings, transport: spy, localModel: local))
        await #expect(throws: LocalHelperError.unavailable) { try await second.generate() }
        #expect(second.preview == nil && local.callCount == 1 && spy.requests.isEmpty)
    }

    @Test func localDayUsesLoadedTotalsOnlyAndExpiresOnNavigation() async throws {
        let rig = try PlanningModelTests()
        let context = rig.container.mainContext
        let afternoon = rig.today.date(wallMinutes: 810, calendar: rig.calendar)
        rig.planStore.setOverride(.hours(WorkHours(startMinutes: 540, endMinutes: 1080)), on: rig.today)
        let model = PlanningModel(taskList: rig.taskList, calendarStore: rig.calendarStore, reminderStore: rig.accessStore,
                                  planStore: rig.planStore, efforts: RecurringEffortStore(context: context),
                                  blocks: rig.blocks, settings: rig.settings, marks: EventMarkStore(context: context),
                                  now: { afternoon }, calendar: rig.calendar)
        await rig.taskList.reload()
        await model.reload()
        let plan = try #require(model.days.first)
        let reservation = ExperimentPlan(kind: .buffer, question: "Private question", a: "Hold", b: "Normal",
                                         eligibility: "Lecture", metric: "Relaxed", low: "Low", high: "High",
                                         start: rig.today, weeks: 4, weekdays: [rig.today.weekday(in: rig.calendar)],
                                         lectureEnd: 900)
        let id = try model.experiments.start(reservation) { true }
        let capacity = model.localCapacity(plan)
        #expect(plan.capacity.remainingMinutes == 270)
        #expect(capacity.remainingMinutes == 240)
        #expect(capacity.freeMinutes > 240)
        let reads = rig.calendarStore.readCount
        let remoteReads = rig.github.openTasksCalls
        let spy = SpyAIHTTPTransport()
        let local = MutableLocalModel(availability: .available, reply: #"{"text":"Noch Zeit verfügbar","tasks":[]}"#)
        let ai = Self.makeSignedInAI(settings: rig.settings, transport: spy, localModel: local)
        let helper = try LocalHelper(source: .day(model, rig.today), ai: ai)
        try await helper.generate()
        let input = try #require(local.inputs.first)
        #expect(input.contains("remainingMinutes=240") && input.contains("2026-11-18"))
        #expect(input.contains("fullDayAvailableMinutes=\(capacity.availableMinutes)"))
        #expect(!input.contains("freeMinutes="))
        for marker in ["Private question", "Hold", "Normal", "Lecture", "Relaxed", "Low", "High"] {
            #expect(!input.contains(marker))
        }
        #expect(!input.contains("Fahrrad") && !input.contains("Login"))
        #expect(helper.preview?.text == "Noch Zeit verfügbar")
        #expect(throws: LocalHelperError.unavailable) { try helper.confirmMail() }
        try model.experiments.toggleRelease(id: id, on: rig.today)
        #expect(helper.preview == nil)
        let refreshed = try LocalHelper(source: .day(model, rig.today), ai: ai)
        try await refreshed.generate()
        #expect(local.inputs.last?.contains("remainingMinutes=270") == true)
        model.anchor = rig.today.adding(days: 1, calendar: rig.calendar)
        #expect(refreshed.preview == nil)
        #expect(helper.preview == nil)
        #expect(rig.calendarStore.readCount == reads && rig.github.openTasksCalls == remoteReads)
        #expect(rig.calendarStore.writes.isEmpty && spy.requests.isEmpty)
    }
}

extension AppleFoundationFallbackTests {
    @Test(arguments: ["Besprechung vorbereiten", "Prepare meeting"])
    func localBrainDumpPreservesLongInputAndEveryAction(action: String) async throws {
        let rig = try NoteFieldModelTests()
        let settings = try AppSettings.current(in: rig.container.mainContext)
        let field = NoteFieldModel(store: rig.store, kind: .morning, day: rig.day)
        let titles = (1...9).map { "\(action) \($0)" } + [String(repeating: action + " ", count: 10) + "10"]
        let note = String(repeating: action + "\n", count: 800) + "Ende / End"
        field.text = note + "\n" + titles.joined(separator: "\n")
        field.flush()
        let data = try JSONSerialization.data(withJSONObject: ["text": note, "tasks": titles])
        let local = MutableLocalModel(availability: .available, reply: String(decoding: data, as: UTF8.self))
        let spy = SpyAIHTTPTransport()
        let ai = Self.makeSignedInAI(settings: settings, transport: spy, localModel: local)
        let helper = try LocalHelper(source: .brainDump(field), ai: ai)
        try await helper.generate()
        #expect(local.inputs == [field.text])
        #expect(helper.preview?.text == note)
        #expect(helper.preview?.tasks == titles)
        let provider = FakeTaskProvider(source: .local)
        let list = TaskListModel(providers: [provider])
        let last = try #require(titles.last)
        try await helper.confirmTask(last, in: list)
        #expect(provider.createdDrafts.map(\.title) == [last])
        #expect(spy.requests.isEmpty)
    }

    @Test func longMailReachesModelIntactAndContextFailureDoesNotFallBack() async throws {
        let env = try NoteLockSearchTests().environment
        env.settings.mailSummaryConsent = true
        let text = "Team\n" + String(repeating: "Änderung / Update\n", count: 800) + "Final request"
        let mail = env.makeMailTaskModel(text: text)
        mail.editNotes("Original")
        let spy = SpyAIHTTPTransport()
        let local = MutableLocalModel(availability: .available, reply: "") { throw LocalHelperError.contextExceeded }
        let ai = Self.makeSignedInAI(settings: env.settings, transport: spy, localModel: local)
        let helper = try LocalHelper(source: .mail(mail), ai: ai)
        await #expect(throws: LocalHelperError.contextExceeded) { try await helper.generate() }
        #expect(local.inputs == ["Team\n" + text])
        #expect(helper.preview == nil && mail.notes == "Original")
        #expect(spy.requests.isEmpty)
    }
}
