import Foundation
import Testing
@testable import Tagwerk

@MainActor
struct StudyQuestionTests {
    private static let result = "What is friction?\nHow does it affect motion?\nWhere is it useful?"

    private actor Local: AppleLanguageModelGenerating {
        nonisolated let availability: AppleModelAvailability
        private(set) var prompts: [String] = []
        private(set) var instructions: [String] = []
        let response: String
        let afterCall: @MainActor @Sendable () -> Void

        init(_ response: String, availability: AppleModelAvailability = .available,
             afterCall: @escaping @MainActor @Sendable () -> Void = {}) {
            self.response = response
            self.availability = availability
            self.afterCall = afterCall
        }

        func generate(instructions: String, prompt: String) async throws -> String {
            prompts.append(prompt)
            self.instructions.append(instructions)
            await afterCall()
            if instructions.contains("Extract the key concepts") { return "Chapter notes" }
            return response
        }
    }

    private final class Access { var allowed = true }

    @Test func unavailableOrRevokedAccessDoesNotReadThePDF() async {
        for available in [true, false] {
            let model = Local(Self.result, availability: available ? .available : .modelNotReady)
            let request = StudyQuestionRequest(model: model, language: "de") { !available }
            await #expect(throws: StudyQuestionRequest.Failure.unavailable) {
                try await request.questions { Issue.record("Unexpected document read."); return "" }
            }
            #expect(await model.prompts.isEmpty)
        }
    }

    @Test func revocationDuringReadOrGenerationDiscardsOutput() async {
        let access = Access()
        let model = Local(Self.result) { access.allowed = false }
        let request = StudyQuestionRequest(model: model, language: "de") { access.allowed }
        await #expect(throws: StudyQuestionRequest.Failure.unavailable) {
            try await request.questions { access.allowed = false; return "Text" }
        }
        #expect(await model.prompts.isEmpty)
        access.allowed = true
        await #expect(throws: StudyQuestionRequest.Failure.unavailable) {
            try await request.questions { "Text" }
        }
        #expect(await model.prompts == ["Text"])
    }

    @Test func cancelledReadNeverStartsGeneration() async {
        let model = Local(Self.result)
        let request = StudyQuestionRequest(model: model, language: "en") { true }
        let task = Task { @MainActor in
            try await request.questions {
                withUnsafeCurrentTask { $0?.cancel() }
                return "Chapter"
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await model.prompts.isEmpty)
    }

    @Test func screensEveryPageBeforeFirstCallAndRejectsSensitiveOutput() async {
        let model = Local("Who owns test@example.invalid?\nWhy?\nWhat?")
        let request = StudyQuestionRequest(model: model, language: "en") { true }
        for sample in ["pass\u{200B}word: test", "Pass-\nwort: test", "test@example.invalid",
                       "IBAN: example", "+49 1234 567890", "Bearer demo"] {
            await #expect(throws: StudyQuestionRequest.Failure.sensitive) {
                try await request.questions { String(repeating: "chapter ", count: 300) + sample }
            }
        }
        #expect(await model.prompts.isEmpty)
        await #expect(throws: StudyQuestionRequest.Failure.sensitive) {
            try await request.questions { "Public passage" }
        }
        #expect(await model.prompts == ["Public passage"])
    }

    @Test func allPassagesAreProcessedAndOnlyTheChosenLanguageIsRequested() async throws {
        let model = Local(Self.result)
        let request = StudyQuestionRequest(model: model, language: "de-DE") { true }
        let text = String(repeating: "Kapitel ", count: 601) + "Ende"
        let questions = try await request.questions { text }
        let prompts = await model.prompts
        #expect(prompts.dropLast().joined() == text)
        #expect(prompts.allSatisfy { $0.count <= 2400 })
        #expect(await model.instructions.allSatisfy { $0.contains("German") })
        #expect(questions.joined(separator: "\n") == Self.result)
    }

    @Test func validatesDistinctQuestionsAndRejectsExplanations() throws {
        for invalid in ["", "Why?\nWhere?", "Why?\nwhy?\nWhere?", "One\nTwo?\nThree?",
                        "One? Extra?\nTwo?\nThree?", "A?\nB?\nC?\nD?\nE?\nF?"] {
            #expect(throws: StudyQuestionRequest.Failure.invalidResponse) { try StudyQuestionRequest.validate(invalid) }
        }
        for count in 3...5 {
            let numbered = (1...count).map { "\($0). What is example \($0)?" }.joined(separator: "\n")
            let result = try StudyQuestionRequest.validate(numbered)
            #expect(result.count == count && result.first == "What is example 1?")
        }
    }
}
