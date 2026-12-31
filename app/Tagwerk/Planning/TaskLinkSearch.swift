import Foundation
import TagwerkCore

struct TaskLinkSearch {
    private enum Term {
        case github(Int)
        case jira(String)
        case text(String)

        init(_ word: String) {
            if word.first == "#", word.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }),
               let number = Int(word.dropFirst()) {
                self = .github(number)
            } else if JiraRecord.validKey(word) {
                self = .jira(word)
            } else {
                self = .text(word)
            }
        }
    }

    private let terms: [Term]

    init(_ query: String) {
        terms = query.split { $0.isWhitespace || $0 == "·" }.map { Term(String($0)) }
    }

    var isEmpty: Bool { terms.isEmpty }

    func results(in tasks: [TaskItem], calendar: Calendar) -> [TaskItem] {
        let matches = tasks.filter { task in
            guard !task.isCompleted else { return false }
            guard !isEmpty else { return true }
            let fields = [task.title] + Self.pathComponents(for: task)
            return terms.allSatisfy { term in
                switch term {
                case .github(let number):
                    task.id.source == .github && task.issueNumber == number
                case .jira(let key):
                    task.jiraKey?.caseInsensitiveCompare(key) == .orderedSame
                case .text(let text):
                    fields.contains { $0.localizedStandardContains(text) }
                }
            }
        }
        return sortedTasks(matches, calendar: calendar)
    }

    static func pathComponents(for task: TaskItem) -> [String] {
        ([task.container.name] + task.subContainers.map(\.name)).filter { !$0.isEmpty }
    }
}
