import AIKit
import Foundation
import Testing
@testable import Tagwerk

@MainActor
struct LearningDraftTests {
    private struct Local: AppleLanguageModelGenerating {
        let availability: AppleModelAvailability
        func generate(instructions: String, prompt: String) async throws -> String {
            #expect(prompt == "Mars")
            return "Planet? == Mars"
        }
    }

    private struct NeverSend: ResponseStreaming {
        func respond(model: String, instructions: String, input: [InputItem], tools: [ToolDefinition],
                     jsonSchema: (name: String, schema: Data)?) -> AsyncThrowingStream<StreamEvent, Error> {
            Issue.record("Unexpected request")
            return AsyncThrowingStream { $0.finish() }
        }
    }

    @Test func localDraftsRemainEditableBeforeAcceptance() async throws {
        let request = LearningDraftRequest(passage: "Mars", language: "en", permitsRead: { true })
        var proposals = try await request.local(Local(availability: .available))
        #expect(proposals.count == 1)
        proposals[0].answer = "Venus"
        #expect(proposals[0].line == "Planet? == Venus")
        proposals[0].answer = "Venus\nX == Y"
        #expect(proposals[0].line == nil)
        await #expect(throws: LearningDraftRequest.Failure.denied) {
            try await request.local(Local(availability: .unavailable))
        }
    }

    @Test func rejectSensitiveInputAndRevocationBeforeSending() async {
        var allowed = true
        let revoked = LearningDraftRequest(passage: "Mars", language: "de") { allowed }
        await #expect(throws: LearningDraftRequest.Failure.denied) {
            try await revoked.cloud(select: { allowed = false; return "test" }, client: NeverSend())
        }
        let privateText = LearningDraftRequest(passage: "PIN: 1234", language: "de") { true }
        await #expect(throws: LearningDraftRequest.Failure.denied) {
            try await privateText.cloud(select: { Issue.record("Unexpected model selection"); return "test" },
                                        client: NeverSend())
        }
    }

    @Test func pdfSelectionNeverSelectsACloudModel() async throws {
        let request = LearningDraftRequest(passage: "Mars", language: "en", localOnly: true) { true }
        await #expect(throws: LearningDraftRequest.Failure.denied) {
            try await request.cloud(select: { Issue.record("Unexpected model selection"); return "test" },
                                    client: NeverSend())
        }
        let drafts = try await request.local(Local(availability: .available))
        #expect(drafts.first?.answer == "Mars")
    }

    @Test func rejectInvalidOrActiveContent() {
        for value in ["empty", "A == ", "A == B == C", "A == B\nA == C", "A == [click](https://example.org)",
                      "A == PIN: 1234", "A <> B == C"] {
            #expect(throws: LearningDraftRequest.Failure.invalid) { try LearningDraftRequest.validate(value) }
        }
    }
}
