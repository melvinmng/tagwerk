import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The invented GitHub issues of the UI test mode: they are taken from the cards of "Beispiel-Projekt", complete and reopen like the
/// issues of a connected account, and the board follows them.
@MainActor
struct DemoGitHubIssuesTests {
    private let project = ProjectProgressReference(kind: .gitHubProject, id: "PVT_demo_tagwerk", title: "Beispiel-Projekt")
    private let now = testNow()

    private func make() -> (issues: DemoGitHubIssues, sources: ProjectProgressSources) {
        let now = self.now
        let issues = DemoGitHubIssues(now: { now })
        return (issues, .demo(now: { now }, gitHubIssues: issues))
    }

    private func cards(_ sources: ProjectProgressSources) async throws -> [ProjectItemFact] {
        try await sources.facts(project).facts
    }

    private func card(_ title: String, in facts: [ProjectItemFact]) throws -> ProjectItemFact {
        try #require(facts.first { $0.title == title }, "no card \(title)")
    }

    @Test func everyCardOfTheProjectHasAnIssueWithTheSameNodeIDTitleAndNumber() async throws {
        let (issues, sources) = make()
        let facts = try await cards(sources)
        #expect(!facts.isEmpty)
        for fact in facts {
            let item = try #require(issues.task(rawValue: fact.id), "no issue for the card \(fact.title)")
            #expect(item.id == TaskID(source: .github, rawValue: fact.id))
            #expect(item.title == fact.title)
            #expect(item.url?.lastPathComponent == fact.number.map { String($0) })
            #expect(item.isCompleted == (fact.state != .open))
        }
    }

    @Test func theTaskListSeesOnlyTheOpenIssuesOfTheUser() async throws {
        let (issues, sources) = make()
        _ = try await cards(sources)
        let titles = issues.openTasks().map(\.title)
        #expect(titles.contains("Sprachmodell wechseln"))
        #expect(!titles.contains("Strichcode-Scan"), "a completed issue is not a task of the list")
        #expect(!titles.contains("Widget-Größen prüfen"), "an issue that is not assigned to the user is only on the board")
        #expect(issues.openTasks().allSatisfy { $0.assignees?.contains(DemoGitHubIssues.login) == true })
    }

    @Test func cardsOfLoadedTasksHaveTheirTaskKeyAndEveryCardHasItsLink() async throws {
        let (_, sources) = make()
        let facts = try await cards(sources)
        let open = try card("Sprachmodell wechseln", in: facts)
        #expect(open.taskKey == "github:t8")
        #expect(open.url?.absoluteString == "https://github.com/melvinmng/tagwerk-beispiel/issues/301")
        let completed = try card("Strichcode-Scan", in: facts)
        #expect(completed.taskKey == nil)
        #expect(completed.url != nil)
        #expect(try card("Widget-Größen prüfen", in: facts).taskKey == nil)
    }

    @Test func aTapOnACompletedCardIsReadFromTheGitHubSource() async throws {
        let (_, sources) = make()
        let completed = try card("Strichcode-Scan", in: try await cards(sources))
        let action = ProjectBoardOpening.action(for: completed, kind: .gitHubProject, hasLoadedTask: false, hasProvider: { $0 == .github })
        #expect(action == .fetch(TaskID(source: .github, rawValue: "t1"), fallback: completed.url))
    }

    @Test func completingAnIssueClosesItsCardInDone_andReopeningPutsItBackInReady() async throws {
        let (issues, sources) = make()
        let provider = DemoGitHubTaskProvider(issues: issues)
        let id = TaskID(source: .github, rawValue: "t8")
        let layout = try await sources.facts(project).layout

        var edit = TaskEdit()
        edit.isCompleted = .set(true)
        let completed = try await provider.apply(edit, to: id, expectedVersion: "1")
        #expect(completed.isCompleted)
        var closed = try card("Sprachmodell wechseln", in: try await cards(sources))
        #expect(closed.state == .completed)
        #expect(closed.status == "Done")
        #expect(closed.closedAt == now)
        #expect(ProjectBoardRules.key(of: closed, layout: layout) == .option(id: "O_done"))
        #expect(closed.taskKey == nil, "a completed issue leaves the task list")
        #expect(try await provider.openTasks().contains { $0.id == id } == false)

        edit.isCompleted = .set(false)
        let reopened = try await provider.apply(edit, to: id, expectedVersion: completed.version)
        #expect(!reopened.isCompleted)
        closed = try card("Sprachmodell wechseln", in: try await cards(sources))
        #expect(closed.state == .open)
        #expect(closed.closedAt == nil)
        #expect(ProjectBoardRules.key(of: closed, layout: layout) == .option(id: "O_ready"))
        #expect(closed.taskKey == "github:t8")
    }

    @Test func reopeningACompletedCardMovesItOutOfDone() async throws {
        let (issues, sources) = make()
        let provider = DemoGitHubTaskProvider(issues: issues)
        let layout = try await sources.facts(project).layout
        var edit = TaskEdit()
        edit.isCompleted = .set(false)
        _ = try await provider.apply(edit, to: TaskID(source: .github, rawValue: "t1"), expectedVersion: nil)
        let reopenedCard = try card("Strichcode-Scan", in: try await cards(sources))
        #expect(reopenedCard.state == .open)
        #expect(ProjectBoardRules.key(of: reopenedCard, layout: layout) == .option(id: "O_ready"))
    }

    @Test func aStaleWriteConflicts_andAnUnknownIssueIsNotFound() async throws {
        let (issues, sources) = make()
        _ = try await cards(sources)
        let provider = DemoGitHubTaskProvider(issues: issues)
        var edit = TaskEdit()
        edit.title = .set("Neu")
        _ = try await provider.apply(edit, to: TaskID(source: .github, rawValue: "t8"), expectedVersion: "1")
        await #expect(throws: TaskWriteError.self) {
            _ = try await provider.apply(edit, to: TaskID(source: .github, rawValue: "t8"), expectedVersion: "1")
        }
        await #expect(throws: TaskWriteError.notFound) {
            _ = try await provider.apply(edit, to: TaskID(source: .github, rawValue: "missing"), expectedVersion: nil)
        }
    }

    @Test func aMoveOnTheBoardIntoDoneClosesTheIssue() async throws {
        let (issues, sources) = make()
        let load = try await sources.facts(project)
        let fact = try card("Sprachmodell wechseln", in: load.facts)
        let move = try ProjectBoardRules.move(fact, to: .option(id: "O_done"), layout: load.layout)
        try await sources.move(project, move, load.layout)
        #expect(issues.task(rawValue: "t8")?.isCompleted == true)
    }

    @Test func withoutIssuesTheDemoCardsStayAsTheyWere() async throws {
        let facts = try await ProjectProgressSources.demo(now: { testNow() }).facts(project).facts
        #expect(facts.allSatisfy { $0.taskKey == nil && $0.url == nil })
    }
}
