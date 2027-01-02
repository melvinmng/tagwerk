import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct ProjectStatusCondensationTests {
    private struct Device: AppleLanguageModelGenerating {
        let expected: String
        let answer: String
        var availability: AppleModelAvailability { .available }

        func generate(instructions: String, prompt: String) async throws -> String {
            #expect(prompt == expected)
            return answer
        }
    }

    private let preview = "Status update\n\nIn progress\n1 task\n\nUpcoming deadlines\nNo data"
    private let visible: Set<ProjectStatusDraft.Block> = [.inProgress, .deadlines]

    @Test func onlyVisibleSectionsCanBeAdopted() async throws {
        for answer in ["In progress", "Upcoming deadlines", "In progress\nUpcoming deadlines",
                       "Time spent during the period", "[Link](https://example.org)", ""] {
            let selected = try await ProjectStatusCondensation.select(from: preview, blocks: visible, language: .english,
                                                                      model: Device(expected: preview, answer: answer)) { true }
            switch answer {
            case "In progress": #expect(selected == [.inProgress])
            case "Upcoming deadlines": #expect(selected == [.deadlines])
            default: #expect(selected == nil)
            }
        }
    }

    @Test func accessIsCheckedBeforeGenerationAndBeforeReturning() async throws {
        let denied = try await ProjectStatusCondensation.select(from: preview, blocks: visible, language: .english,
                                                                model: Device(expected: "", answer: "In progress")) { false }
        #expect(denied == nil)
        var checks = 0
        let revoked = try await ProjectStatusCondensation.select(from: preview, blocks: visible, language: .english,
                                                                 model: Device(expected: preview, answer: "In progress")) {
            checks += 1
            return checks == 1
        }
        #expect(checks == 2)
        #expect(revoked == nil)
    }
}
