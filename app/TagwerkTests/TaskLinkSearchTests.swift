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

    private func task(_ id: String, list: String, projects: [String] = []) -> TaskItem {
        TaskItem(
            id: TaskID(source: .github, rawValue: id), title: "Angebot prüfen",
            notes: nil, due: nil, priority: nil, estimateMinutes: nil, isCompleted: false,
            container: TaskContainer(id: list, name: list, colorHex: nil), url: nil, version: "1",
            editableFields: [], subContainers: projects.map { TaskContainer(id: $0, name: $0, colorHex: nil) }
        )
    }
}
