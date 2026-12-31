import AIKit
import Foundation
import FoundationModels

/// Thrown when a cloud request is blocked because cloud consent is missing or was revoked before sending.
struct CloudConsentDeniedError: Error, Equatable {}

/// Availability state of Apple's on-device Foundation Models.
enum AppleModelAvailability: Equatable, Sendable {
    case available
    case notEnabled
    case modelNotReady
    case deviceNotEligible
    case unavailable

    var statusText: String {
        switch self {
        case .available: String(localized: "verfügbar")
        case .notEnabled: String(localized: "Apple Intelligence deaktiviert")
        case .modelNotReady: String(localized: "Modell wird vorbereitet")
        case .deviceNotEligible: String(localized: "Gerät nicht unterstützt")
        case .unavailable: String(localized: "nicht verfügbar")
        }
    }

    var detailText: String {
        switch self {
        case .available:
            String(localized: "Das lokale Sprachmodell ist einsatzbereit. Eingaben bleiben vollständig auf deinem iPhone.")
        case .notEnabled:
            String(localized: "Aktiviere Apple Intelligence in den iOS-Einstellungen, um das lokale Fallback zu nutzen.")
        case .modelNotReady:
            String(localized: "Das lokale Sprachmodell wird von iOS noch heruntergeladen oder vorbereitet.")
        case .deviceNotEligible:
            String(localized: "Dieses Gerät unterstützt Apples lokale Sprachmodelle nicht.")
        case .unavailable:
            String(localized: "Das lokale Sprachmodell steht derzeit nicht zur Verfügung.")
        }
    }
}

/// Abstracts Apple's on-device `LanguageModelSession` for deterministic unit testing.
protocol AppleLanguageModelGenerating: Sendable {
    var availability: AppleModelAvailability { get }
    func generate(instructions: String, prompt: String) async throws -> String
    func generatePreview(instructions: String, prompt: String) async throws -> String
}

extension AppleLanguageModelGenerating {
    func generatePreview(instructions: String, prompt: String) async throws -> String {
        try await generate(instructions: instructions, prompt: prompt)
    }
}

@Generable
private struct AppleLocalPreview {
    var text: String
    var tasks: [String]
}

/// Deterministic stub for test hosts so unit and UI tests never contact the host's live system language model.
struct UnavailableAppleLanguageModel: AppleLanguageModelGenerating {
    var availability: AppleModelAvailability { .unavailable }

    func generate(instructions: String, prompt: String) async throws -> String {
        throw ChatGPTError.notSignedIn
    }
}

/// Live on-device adapter backed by Apple's `FoundationModels` framework.
struct SystemAppleLanguageModel: AppleLanguageModelGenerating {
    var availability: AppleModelAvailability {
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isActive { return .deviceNotEligible }
        #endif
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(.appleIntelligenceNotEnabled):
            return .notEnabled
        case .unavailable(.modelNotReady):
            return .modelNotReady
        case .unavailable(.deviceNotEligible):
            return .deviceNotEligible
        case .unavailable:
            return .unavailable
        }
    }

    func generate(instructions: String, prompt: String) async throws -> String {
        guard availability == .available else { throw ChatGPTError.notSignedIn }
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: prompt)
        return response.content
    }

    func generatePreview(instructions: String, prompt: String) async throws -> String {
        guard availability == .available else { throw LocalHelperError.unavailable }
        let session = LanguageModelSession(instructions: instructions)
        let reply: AppleLocalPreview
        do {
            reply = try await session.respond(to: prompt, generating: AppleLocalPreview.self).content
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize {
            throw LocalHelperError.contextExceeded
        }
        let data = try JSONSerialization.data(withJSONObject: ["text": reply.text, "tasks": reply.tasks])
        return String(decoding: data, as: UTF8.self)
    }
}

/// Strictly separates local-only on-device execution from cloud-authorized ChatGPT execution.
///
/// - Requests targeting `localModelSlug` NEVER touch `primary`, even if local availability drops.
/// - Requests targeting a cloud slug re-check `isCloudAuthorized()` immediately before contacting `primary`;
///   missing or revoked consent aborts with `CloudConsentDeniedError` without any network call.
/// - When an authorized cloud call fails before emitting output with a recoverable error, text-only tool-free
///   requests may fall back to the on-device Apple model if enabled and available.
final class FallbackResponder: ResponseStreaming, @unchecked Sendable {
    static let localModelSlug = "apple-foundation-local"

    private let primary: any ResponseStreaming
    private let local: any AppleLanguageModelGenerating
    private let isFallbackEnabled: @Sendable () async -> Bool
    private let isCloudAuthorized: @Sendable () async -> Bool

    init(primary: any ResponseStreaming,
         local: any AppleLanguageModelGenerating = SystemAppleLanguageModel(),
         isFallbackEnabled: @escaping @Sendable () async -> Bool,
         isCloudAuthorized: @escaping @Sendable () async -> Bool = { true }) {
        self.primary = primary
        self.local = local
        self.isFallbackEnabled = isFallbackEnabled
        self.isCloudAuthorized = isCloudAuthorized
    }

    /// Only pure text requests without tools or images can safely run on the on-device fallback.
    static func canHandleLocally(input: [InputItem], tools: [ToolDefinition]) -> Bool {
        guard tools.isEmpty else { return false }
        return input.allSatisfy { item in
            switch item {
            case .user, .assistant: return true
            case .userImage, .userImages, .functionCall, .functionOutput: return false
            }
        }
    }

    static func isRecoverableFallbackError(_ error: Error) -> Bool {
        guard let chatError = error as? ChatGPTError else { return false }
        switch chatError {
        case .network, .notSignedIn, .invalidUser, .usageLimit, .server:
            return true
        case .incomplete:
            return false
        }
    }

    /// Removes optional Markdown code fences around JSON output returned by local models.
    static func extractJSON(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        var lines = trimmed.components(separatedBy: .newlines)
        if !lines.isEmpty { lines.removeFirst() }
        if lines.last?.trimmingCharacters(in: .whitespacesAndNewlines) == "```" {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func respond(model: String, instructions: String, input: [InputItem], tools: [ToolDefinition],
                 jsonSchema: (name: String, schema: Data)?) -> AsyncThrowingStream<StreamEvent, Error> {
        let localEligible = Self.canHandleLocally(input: input, tools: tools)
        if model == Self.localModelSlug {
            return runLocalOnly(instructions: instructions, input: input, jsonSchema: jsonSchema, localEligible: localEligible)
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                // Re-verify cloud consent immediately before invoking the primary remote responder.
                guard await self.isCloudAuthorized() else {
                    continuation.finish(throwing: CloudConsentDeniedError())
                    return
                }
                var emittedAny = false
                do {
                    for try await event in self.primary.respond(model: model, instructions: instructions, input: input,
                                                                tools: tools, jsonSchema: jsonSchema) {
                        emittedAny = true
                        continuation.yield(event)
                    }
                    continuation.finish()
                } catch {
                    let fallbackEnabled = await self.isFallbackEnabled()
                    let canFallback = localEligible
                        && self.local.availability == .available
                        && fallbackEnabled
                    if !emittedAny, canFallback, Self.isRecoverableFallbackError(error), !Task.isCancelled {
                        do {
                            let output = try await self.executeLocal(instructions: instructions, input: input, jsonSchema: jsonSchema)
                            continuation.yield(.textDelta(output))
                            continuation.yield(.completed(usage: nil))
                            continuation.finish()
                        } catch {
                            continuation.finish(throwing: error)
                        }
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func runLocalOnly(instructions: String, input: [InputItem], jsonSchema: (name: String, schema: Data)?,
                              localEligible: Bool) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let enabled = await self.isFallbackEnabled()
                guard localEligible, enabled, self.local.availability == .available else {
                    continuation.finish(throwing: ChatGPTError.notSignedIn)
                    return
                }
                do {
                    let output = try await self.executeLocal(instructions: instructions, input: input, jsonSchema: jsonSchema)
                    continuation.yield(.textDelta(output))
                    continuation.yield(.completed(usage: nil))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func executeLocal(instructions: String, input: [InputItem], jsonSchema: (name: String, schema: Data)?) async throws -> String {
        let fullInstructions: String
        if let jsonSchema, let schemaText = String(data: jsonSchema.schema, encoding: .utf8) {
            fullInstructions = """
            \(instructions)

            Antworte ausschließlich mit einem gültigen JSON-Objekt ohne Erklärtext oder Markdown-Codeblock, das diesem Schema entspricht (\(jsonSchema.name)):
            \(schemaText)
            """
        } else {
            fullInstructions = instructions
        }
        let prompt = input.compactMap { item -> String? in
            switch item {
            case .user(let text): return text
            case .assistant(let text): return "Assistent: \(text)"
            default: return nil
            }
        }.joined(separator: "\n\n")
        let raw = try await local.generate(instructions: fullInstructions, prompt: prompt)
        return jsonSchema == nil ? raw : Self.extractJSON(from: raw)
    }
}
