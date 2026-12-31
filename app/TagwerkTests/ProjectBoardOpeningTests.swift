import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// What a tap on a card of the board opens (rule 16): the editor for loaded and completed tasks, GitHub for the other issues.
struct ProjectBoardOpeningTests {
    private let issueURL = URL(string: "https://github.com/beispiel/app/issues/1")
    private let everySource: (TaskSource) -> Bool = { _ in true }

    private func issue(_ state: ProjectItemState, taskKey: String? = nil, url: URL? = URL(string: "https://github.com/beispiel/app/issues/1")) -> ProjectItemFact {
        ProjectItemFact(id: "I_1", title: "Issue", number: 1, state: state, url: url, taskKey: taskKey)
    }

    private func action(_ fact: ProjectItemFact, kind: ProjectProgressReference.Kind = .gitHubProject, loaded: Bool = false,
                        hasProvider: (TaskSource) -> Bool) -> ProjectBoardOpening.Action? {
        ProjectBoardOpening.action(for: fact, kind: kind, hasLoadedTask: loaded, hasProvider: hasProvider)
    }

    @Test func loadedTask_opensInTheEditor() {
        #expect(action(issue(.open, taskKey: "github:I_1"), loaded: true, hasProvider: everySource) == .openLoaded)
    }

    @Test(arguments: [ProjectItemState.completed, .closedNotPlanned])
    func completedGitHubIssue_isReadAndOpensInTheEditorWithTheLinkAsFallback(state: ProjectItemState) {
        let expected = ProjectBoardOpening.Action.fetch(TaskID(source: .github, rawValue: "I_1"), fallback: issueURL)
        #expect(action(issue(state), hasProvider: everySource) == expected)
        #expect(action(issue(state), kind: .gitHubRepository, hasProvider: everySource) == expected)
    }

    @Test func completedGitHubIssue_withoutGitHubProvider_opensTheLink() {
        #expect(action(issue(.completed), hasProvider: { $0 != .github }) == .openURL(issueURL!))
    }

    @Test func completedGitHubIssue_withoutProviderAndLink_opensNothing() {
        #expect(action(issue(.completed, url: nil), hasProvider: { _ in false }) == nil)
    }

    @Test func openGitHubIssueThatIsNotLoaded_opensOnGitHub() {
        #expect(action(issue(.open), hasProvider: everySource) == .openURL(issueURL!))
        #expect(action(issue(.open, taskKey: "github:I_1"), hasProvider: everySource) == .openURL(issueURL!))
    }

    @Test func completedReminderWithoutLink_isReadFromItsSource() {
        let fact = ProjectItemFact(id: "r1", title: "R", state: .completed, taskKey: "reminders:r1")
        #expect(action(fact, kind: .remindersList, hasProvider: everySource)
                == .fetch(TaskID(source: .reminders, rawValue: "r1"), fallback: nil))
        #expect(action(fact, kind: .remindersList, hasProvider: { _ in false }) == nil)
    }

    @Test func completedLocalTask_isReadFromItsSource() {
        let fact = ProjectItemFact(id: "l1", title: "L", state: .completed, taskKey: "local:l1")
        #expect(action(fact, kind: .local, hasProvider: everySource) == .fetch(TaskID(source: .local, rawValue: "l1"), fallback: nil))
    }

    @Test func cardWithoutTaskKeyAndLink_opensNothing() {
        #expect(action(ProjectItemFact(id: "x", title: "X"), kind: .local, hasProvider: everySource) == nil)
    }
}

@MainActor
struct ProjectTaskOpeningTests {
    private let id = TaskID(source: .reminders, rawValue: "r1")
    private var item: TaskItem {
        TaskItem(id: id, title: "Test", notes: nil, due: nil, priority: nil, estimateMinutes: nil, isCompleted: true,
                 container: TaskContainer(id: "list", name: "List", colorHex: nil), url: nil, version: "1", editableFields: [])
    }

    @Test(arguments: [false, true])
    func failedReadWithoutLinkCanRetryTheSameTask(throwsError: Bool) async throws {
        var opening = ProjectTaskOpening()
        opening.begin(.fetch(id, fallback: nil))
        let request = try #require(opening.pending)
        let outcome = await request.resolve { _ in
            if throwsError { throw URLError(.notConnectedToInternet) }
            return nil
        }
        opening.finish()
        guard case .failed(let failedID) = outcome else {
            Issue.record("Expected a retryable failure")
            return
        }
        opening.begin(.fetch(failedID, fallback: nil))
        let retry = try #require(opening.pending)
        let result = await retry.resolve { requestedID in
            #expect(requestedID == id)
            return item
        }
        #expect(result == .edit(item))
    }

    @Test func linkIsOnlyUsedWhenReadingFails() async throws {
        let url = try #require(URL(string: "https://example.org/1"))
        let request = ProjectTaskOpening.Request.fetch(id, fallback: url)
        let missing = await request.resolve { _ in nil }
        let offline = await request.resolve { _ in throw URLError(.notConnectedToInternet) }
        let found = await request.resolve { _ in item }
        #expect(missing == .link(url))
        #expect(offline == .link(url))
        #expect(found == .edit(item))
    }

    @Test func tapsCannotReplaceAnOpeningUntilItFinishes() async throws {
        var opening = ProjectTaskOpening()
        opening.begin(.fetch(id, fallback: nil))
        opening.begin(.fetch(id, fallback: nil))
        opening.begin(.loaded(item))
        #expect(opening.pending == .fetch(id, fallback: nil))
        opening.finish()
        opening.begin(.loaded(item))
        opening.begin(.fetch(id, fallback: nil))
        let request = try #require(opening.pending)
        let result = await request.resolve { _ in
            Issue.record("An already loaded task must not be fetched")
            return nil
        }
        #expect(result == .edit(item))
    }
}
