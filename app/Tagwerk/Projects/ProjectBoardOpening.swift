import Foundation
import TagwerkCore

/// What a tap on a card of the board opens (rule 16). The decision is a pure function of the card and of what Tagwerk has, so it can be
/// tested without the view.
enum ProjectBoardOpening {
    enum Action: Equatable {
        /// The task is loaded in Tagwerk: the editor opens at once.
        case openLoaded
        /// The task is read from its source and opens in the editor; when that does not work (offline, gone) the link opens, if there is one.
        case fetch(TaskID, fallback: URL?)
        /// The issue opens on GitHub.
        case openURL(URL)
    }

    /// 1. A task Tagwerk has loaded opens in the editor.
    /// 2. A completed card, and a card without a link, is read from its source and opens in the editor too, where it can be reopened:
    ///    reminders and local tasks by their task key, GitHub issues by their node ID (a completed issue is not in the task list, so the
    ///    fact has no task key; the issue is the same one `GitHubMapping` gives the `TaskID`).
    /// 3. Any other card with a link opens it on GitHub.
    /// `nil` when there is none of these.
    static func action(for fact: ProjectItemFact, kind: ProjectProgressReference.Kind, hasLoadedTask: Bool,
                       hasProvider: (TaskSource) -> Bool) -> Action? {
        if hasLoadedTask { return .openLoaded }
        if let id = fetchableID(of: fact, kind: kind), hasProvider(id.source), kind == .jira || fact.state != .open || fact.url == nil {
            return .fetch(id, fallback: fact.url)
        }
        if let url = fact.url { return .openURL(url) }
        return nil
    }

    /// The task whose source can be asked for the card: a GitHub issue only once it is completed, because an open one that Tagwerk has not
    /// loaded is not one of the user's tasks (it opens on GitHub).
    private static func fetchableID(of fact: ProjectItemFact, kind: ProjectProgressReference.Kind) -> TaskID? {
        switch kind {
        case .jira: TaskID(source: .jira, rawValue: fact.id)
        case .gitHubProject, .gitHubRepository:
            fact.state == .open ? nil : TaskID(source: .github, rawValue: fact.id)
        case .remindersList, .local:
            fact.taskKey.flatMap { TaskID(key: $0) }
        }
    }
}

/// One pending editor request per project screen, including the time spent loading containers.
struct ProjectTaskOpening {
    enum Request: Equatable {
        case loaded(TaskItem)
        case fetch(TaskID, fallback: URL?)

        @MainActor
        func resolve(read: @MainActor (TaskID) async throws -> TaskItem?) async -> Outcome {
            switch self {
            case .loaded(let item):
                return .edit(item)
            case .fetch(let id, let fallback):
                if let item = try? await read(id) { return .edit(item) }
                if let fallback { return .link(fallback) }
                return .failed(id)
            }
        }
    }

    enum Outcome: Equatable {
        case edit(TaskItem)
        case link(URL)
        case failed(TaskID)
    }

    private(set) var pending: Request?

    mutating func begin(_ request: Request) {
        guard pending == nil else { return }
        pending = request
    }

    mutating func finish() {
        pending = nil
    }
}
