import AIKit
import Foundation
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

    private struct FakeLocalModel: AppleLanguageModelGenerating {
        let availability: AppleModelAvailability
        let reply: String

        func generate(instructions: String, prompt: String) async throws -> String {
            reply
        }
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

    @Test func fallsBackToLocalModelOnRecoverableNetworkErrorForTextRequests() async throws {
        let local = FakeLocalModel(availability: .available, reply: "```json\n{\"ok\":true}\n```")
        let responder = FallbackResponder(primary: FailingResponder(error: ChatGPTError.network, emitBeforeError: nil),
                                          local: local, isFallbackEnabled: { true })
        let result = try await Self.collect(responder.respond(
            model: "gpt-5",
            instructions: "Return JSON",
            input: [.user("Test")],
            tools: [],
            jsonSchema: (name: "test", schema: Data("{}".utf8))
        ))
        #expect(result == "{\"ok\":true}")
    }

    @Test func skipsFallbackWhenDisabledOrImagesOrToolsPresent() async {
        let local = FakeLocalModel(availability: .available, reply: "local")
        let disabled = FallbackResponder(primary: FailingResponder(error: ChatGPTError.network, emitBeforeError: nil),
                                         local: local, isFallbackEnabled: { false })
        await #expect(throws: ChatGPTError.self) {
            _ = try await Self.collect(disabled.respond(model: "gpt-5", instructions: "", input: [.user("Hi")], tools: [], jsonSchema: nil))
        }

        let enabled = FallbackResponder(primary: FailingResponder(error: ChatGPTError.network, emitBeforeError: nil),
                                        local: local, isFallbackEnabled: { true })
        await #expect(throws: ChatGPTError.self) {
            _ = try await Self.collect(enabled.respond(model: "gpt-5", instructions: "",
                                                       input: [.userImage(text: "Photo", jpeg: Data([1, 2]))],
                                                       tools: [], jsonSchema: nil))
        }

        let tool = ToolDefinition(name: "list_tasks", description: "List", parameters: Data("{}".utf8))
        await #expect(throws: ChatGPTError.self) {
            _ = try await Self.collect(enabled.respond(model: "gpt-5", instructions: "", input: [.user("Hi")],
                                                       tools: [tool], jsonSchema: nil))
        }
    }

    @Test func doesNotFallbackAfterPrimaryEmittedPartialOutput() async {
        let local = FakeLocalModel(availability: .available, reply: "local")
        let responder = FallbackResponder(primary: FailingResponder(error: ChatGPTError.network, emitBeforeError: "partial"),
                                          local: local, isFallbackEnabled: { true })
        await #expect(throws: ChatGPTError.self) {
            _ = try await Self.collect(responder.respond(model: "gpt-5", instructions: "", input: [.user("Hi")], tools: [], jsonSchema: nil))
        }
    }

    @Test func directLocalSlugRunsWithoutPrimaryWhenNotSignedIn() async throws {
        let local = FakeLocalModel(availability: .available,
                                   reply: #"{"title":"Steuerbescheid prüfen","summary":"Frist bis Freitag beachten.","due":null}"#)
        let responder = FallbackResponder(primary: FailingResponder(error: ChatGPTError.notSignedIn, emitBeforeError: nil),
                                          local: local, isFallbackEnabled: { true })
        let summarizer = MailSummarizer(responder: responder, model: { FallbackResponder.localModelSlug }, hasConsent: { true })
        let suggestion = try await summarizer.summarize(subject: "Steuerbescheid", senderName: "Finanzamt", body: "Bitte bis Freitag prüfen.")
        #expect(suggestion.title == "Steuerbescheid prüfen")
        #expect(suggestion.summary == "Frist bis Freitag beachten.")
    }

    @Test func extractJSONStripsMarkdownCodeFences() {
        #expect(FallbackResponder.extractJSON(from: "```json\n{\"a\":1}\n```") == "{\"a\":1}")
        #expect(FallbackResponder.extractJSON(from: "  {\"a\":1}  ") == "{\"a\":1}")
    }
}
