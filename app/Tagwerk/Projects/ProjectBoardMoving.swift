import Foundation
import GitHubKit
import TagwerkCore

/// Why a card could not be moved (#355).
enum ProjectMoveFailure: Error, Equatable {
    case offline
    case notAllowed
    case cannotClose
    case cannotReopen
    /// Written half and not taken back: the issue is closed but still in its old column.
    case closedButNotMoved
    /// Written half and not taken back: the card is moved but the issue is still closed.
    case movedButStillClosed
    /// Any other reason; the text is the one GitHub or the task list gave, if there is one.
    case other(String?)
    /// A Jira write can have an uncertain outcome. Preserve the remedy given by that provider.
    case jira(String)

    /// Maps what the write paths throw to the reason the card shows.
    init(_ error: Error) {
        switch error {
        case let failure as ProjectMoveFailure: self = failure
        case TaskWriteError.offline: self = .offline
        case TaskWriteError.signedOut, TaskWriteError.accessDenied: self = .notAllowed
        case TaskWriteError.failed(let text): self = .other(text)
        case ProjectItemMoveError.closedButNotMoved: self = .closedButNotMoved
        case ProjectItemMoveError.movedButStillClosed: self = .movedButStillClosed
        case ProjectBoardMoveDenial.cannotClose: self = .cannotClose
        case ProjectBoardMoveDenial.cannotReopen: self = .cannotReopen
        case is ProjectBoardMoveDenial: self = .notAllowed
        case GitHubAPIError.network: self = .offline
        default: self = .other(nil)
        }
    }

    /// The move was written half: the project has to be read again to show what GitHub holds.
    var isHalfWritten: Bool { self == .closedButNotMoved || self == .movedButStillClosed }
}

/// How a checked move is written.
enum ProjectMoveRoute: Equatable {
    /// A field of an item of a GitHub Project and, for the Status field, the state of the issue.
    case gitHubItem(ProjectItemMove)
    case jira
    /// A reminder or a local task is completed.
    case complete(TaskID)
    /// A reminder or a local task is opened again.
    case reopen(TaskID)
}

extension ProjectBoardMove {
    /// The way to write the move for a project; `nil` when the combination has none (a repository, a project without a column field).
    func route(reference: ProjectProgressReference, layout: ProjectBoardLayout) -> ProjectMoveRoute? {
        switch (reference.kind, layout.kind) {
        case (.jira, .field): return .jira
        case (.gitHubProject, .field(let field)):
            guard let itemID = fact.projectItemID, case .option(let optionID) = to else { return nil }
            func value(_ id: String) -> ProjectItemMove.Value {
                field.kind == .iteration ? .iteration(id) : .singleSelectOption(id)
            }
            var previous: ProjectItemMove.Value?
            if let current = fact.values.first(where: { $0.fieldID == field.id })?.content {
                switch current {
                case .option(let id, _, _): previous = .singleSelectOption(id)
                case .iteration(let id, _): previous = .iteration(id)
                default: break
                }
            }
            let change: IssueStateChange? = switch stateChange {
            case .close?: .close
            case .reopen?: .reopen
            case nil: nil
            }
            // The workflow "Item reopened" of the project sets the start stage ("Ready") after a reopening (#355 follow-up).
            var workflowValue: ProjectItemMove.Value?
            if change == .reopen, field.isStatus, field.kind == .singleSelect,
               let start = GitHubMapping.startOption(in: field.options.map(\.name)),
               let startID = field.options.first(where: { $0.name == start })?.id {
                workflowValue = .singleSelectOption(startID)
            }
            return .gitHubItem(ProjectItemMove(projectID: reference.id, itemID: itemID, issueID: fact.id, fieldID: field.id,
                                               value: value(optionID), previous: previous, stateChange: change,
                                               workflowValue: workflowValue))
        case (.remindersList, .completion), (.local, .completion):
            let source: TaskSource = reference.kind == .remindersList ? .reminders : .local
            let id = TaskID(source: source, rawValue: fact.id)
            switch to {
            case .done: return .complete(id)
            case .open: return .reopen(id)
            default: return nil
            }
        default:
            return nil
        }
    }

    /// The entries of the activity log for a written move (rule 12): a change of the Status of the project and, when the state of the
    /// issue changed, its completion or reopening. Nothing for other column fields and for the completion layout (the task list logs
    /// those itself).
    func activityEntries(reference: ProjectProgressReference, layout: ProjectBoardLayout, at date: Date) -> [TaskActivityEntry] {
        guard case .field(let field) = layout.kind, field.isStatus, case .option(let toID) = to else { return [] }
        let taskKey = TaskID(source: .github, rawValue: fact.id).key
        func name(of key: ProjectBoardColumn.Key) -> String? {
            switch key {
            case .option(let id): field.options.first { $0.id == id }?.name
            case .unknown(let name): name
            case .noValue, .open, .done: nil
            }
        }
        func entry(_ kind: TaskActivityKind, from: String? = nil, to: String? = nil) -> TaskActivityEntry {
            TaskActivityEntry(kind: kind, taskKey: taskKey, title: fact.title, from: from, to: to, projectKeys: [reference.key],
                              occurredAt: date)
        }
        var entries = [entry(.statusChanged, from: name(of: from), to: name(of: .option(id: toID)))]
        switch stateChange {
        case .close?: entries.append(entry(.completed))
        case .reopen?: entries.append(entry(.reopened))
        case nil: break
        }
        return entries
    }
}
