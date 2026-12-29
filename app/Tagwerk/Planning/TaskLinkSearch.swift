import Foundation
import TagwerkCore

struct TaskLinkSearch {
    private let terms: [String]

    init(_ query: String) {
        terms = query.split { $0.isWhitespace || $0 == "·" }.map(String.init)
    }

    var isEmpty: Bool { terms.isEmpty }

    func results(in tasks: [TaskItem], calendar: Calendar) -> [TaskItem] {
        let matches = tasks.filter { task in
            guard !task.isCompleted else { return false }
            guard !isEmpty else { return true }
            let fields = [task.title] + Self.pathComponents(for: task)
            return terms.allSatisfy { term in
                fields.contains { $0.localizedStandardContains(term) }
            }
        }
        return sortedTasks(matches, calendar: calendar)
    }

    static func pathComponents(for task: TaskItem) -> [String] {
        ([task.container.name] + task.subContainers.map(\.name)).filter { !$0.isEmpty }
    }
}
