import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct TaskLinkSearchTests {
    private let calendar = Calendar(identifier: .gregorian)

    @Test func combinesTitleListAndSubprojectToFindTheRightTask() {
        let target = task("1", list: "Studium", projects: ["Methoden", "Übungen"])
        let otherList = task("2", list: "Arbeit", projects: ["Übungen"])
        let otherProject = task("3", list: "Studium", projects: ["Berichte"])
        let tasks = [target, otherList, otherProject]

        #expect(TaskLinkSearch("PRÜFEN").results(in: tasks, calendar: calendar).count == 3)
        #expect(TaskLinkSearch("Arbeit").results(in: tasks, calendar: calendar) == [otherList])
        #expect(TaskLinkSearch("Berichte").results(in: tasks, calendar: calendar) == [otherProject])
        #expect(TaskLinkSearch("  ubungen · STUDIUM\tangebot ").results(in: tasks, calendar: calendar) == [target])
        #expect(TaskLinkSearch("Studium Angebot unbekannt").results(in: tasks, calendar: calendar).isEmpty)
    }

    @Test func preservesDefaultOrderAndAlwaysExcludesCompletedTasks() {
        var earlier = task("1", list: "Studium")
        earlier.due = DueDate(year: 2026, month: 12, day: 30)
        let later = task("2", list: "Studium")
        var completed = task("3", list: "Studium")
        completed.isCompleted = true
        let tasks = [later, completed, earlier]

        #expect(TaskLinkSearch("").results(in: tasks, calendar: calendar) == [earlier, later])
        #expect(TaskLinkSearch(" \t ").results(in: tasks, calendar: calendar) == [earlier, later])
        #expect(TaskLinkSearch("Studium prüfen").results(in: tasks, calendar: calendar) == [earlier, later])
    }

    @Test func matchesExactGitHubNumberAcrossRepositoriesAndCombinesItWithThePath() {
        var first = task("a", list: "demo/app", projects: ["Übungen"])
        first.url = URL(string: "https://github.com/demo/app/issues/42")
        var second = task("b", list: "demo/web")
        second.url = URL(string: "https://github.com/demo/web/issues/42")
        var longer = task("c", list: "demo/app")
        longer.url = URL(string: "https://github.com/demo/app/issues/420")
        longer.title = "Siehe #420"
        var completed = task("d", list: "demo/archive")
        completed.url = URL(string: "https://github.com/demo/archive/issues/42")
        completed.isCompleted = true
        var reminder = task("e", list: "Privat", source: .reminders)
        reminder.url = first.url
        let tasks = [first, second, longer, completed, reminder]

        #expect(Set(TaskLinkSearch("#42").results(in: tasks, calendar: calendar)) == [first, second])
        #expect(TaskLinkSearch("demo/web #42").results(in: tasks, calendar: calendar) == [second])
        #expect(TaskLinkSearch(" #42 · UBUNGEN prüfen ").results(in: tasks, calendar: calendar) == [first])
        #expect(TaskLinkSearch("#4").results(in: tasks, calendar: calendar).isEmpty)
    }

    @Test func matchesFullJiraKeyIgnoringCaseWithoutMatchingLongerKeysInText() {
        var target = task("1", list: "Entwicklung", source: .jira)
        target.url = URL(string: "https://example.invalid/browse/ABC-7")
        var longer = task("2", list: "Entwicklung", source: .jira)
        longer.url = URL(string: "https://example.invalid/browse/ABC-70")
        longer.title = "ABC-70 prüfen"
        var completed = task("3", list: "Archiv", source: .jira)
        completed.url = target.url
        completed.isCompleted = true
        let tasks = [longer, completed, target]

        #expect(TaskLinkSearch("abc-7").results(in: tasks, calendar: calendar) == [target])
        #expect(TaskLinkSearch("entwicklung ABC-7 angebot").results(in: tasks, calendar: calendar) == [target])
        #expect(TaskLinkSearch("ABC-70").results(in: tasks, calendar: calendar) == [longer])
        #expect(TaskLinkSearch("ABC-7 Archiv").results(in: tasks, calendar: calendar).isEmpty)
    }

    private func task(_ id: String, list: String, projects: [String] = [], source: TaskSource = .github) -> TaskItem {
        TaskItem(
            id: TaskID(source: source, rawValue: id), title: "Angebot prüfen",
            notes: nil, due: nil, priority: nil, estimateMinutes: nil, isCompleted: false,
            container: TaskContainer(id: list, name: list, colorHex: nil), url: nil, version: "1",
            editableFields: [], subContainers: projects.map { TaskContainer(id: $0, name: $0, colorHex: nil) }
        )
    }
}
