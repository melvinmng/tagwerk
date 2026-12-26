import Foundation
import GitHubKit
import RemindersKit
import TagwerkCore

/// Turns what the sources deliver into the items the project progress counts.
extension ProjectBoardLayout {
    /// A board that shows open and done and takes no moves: what is known before a project was loaded, and the layout of a repository.
    static let readOnlyCompletion = ProjectBoardLayout(kind: .completion, canMove: false)
}

enum ProjectFactsMapping {
    /// A GitHub issue. `loadedTaskKeys` are the tasks Tagwerk has loaded (`TaskID.key`); only those can be opened in the editor.
    /// `priorityOptionIDs` are the options of the field "Priority" of the project, most important first; the rank of an item is the
    /// position of its option. Without them (or for an option that is not in the list) the number of "P1" to "P5" gives the rank.
    static func fact(_ record: ProjectItemRecord, loadedTaskKeys: Set<String>, priorityOptionIDs: [String] = []) -> ProjectItemFact {
        let taskKey = TaskID(source: .github, rawValue: record.issueID).key
        return ProjectItemFact(
            id: record.issueID, title: record.title, number: record.number, createdAt: record.createdAt, closedAt: record.closedAt,
            state: record.state, due: record.due, status: record.status, assignees: record.assignees, url: record.url,
            openBlockedByCount: record.openBlockedByCount, openBlockingCount: record.openBlockingCount,
            taskKey: loadedTaskKeys.contains(taskKey) ? taskKey : nil, estimateMinutes: record.estimateMinutes,
            projectItemID: record.itemID, isArchived: record.isArchived,
            priorityRank: priorityRank(of: record, optionIDs: priorityOptionIDs),
            values: record.fieldValues.map(cardValue), repository: record.repository, labels: record.labels,
            milestone: record.milestone, issueType: record.issueType,
            parent: record.parentNumber.flatMap { number in record.parentTitle.map { ProjectIssueLink(number: number, title: $0) } },
            subIssues: record.subIssuesTotal.flatMap { total in
                record.subIssuesCompleted.map { ProjectSubIssueProgress(total: total, completed: $0) }
            },
            linkedPullRequests: record.linkedPullRequests, canClose: record.viewerCanClose, canReopen: record.viewerCanReopen)
    }

    /// Rank of the priority of an item, smaller is more important; 1 is the first option of the field.
    private static func priorityRank(of record: ProjectItemRecord, optionIDs: [String]) -> Int? {
        if let optionID = record.priorityOptionID, let index = optionIDs.firstIndex(of: optionID) { return index + 1 }
        return record.priority.flatMap(GitHubMapping.priority(fromOption:))?.rawValue
    }

    /// A field value of the project. A colour name that GitHub adds later has no entry and is dropped (the option keeps its name).
    private static func cardValue(_ record: ProjectItemFieldRecord) -> ProjectCardValue {
        let content: ProjectCardValue.Content
        switch record.content {
        case .option(let id, let name, let color):
            content = .option(id: id, name: name, color: color.flatMap { ProjectOptionColor(rawValue: $0.lowercased()) })
        case .iteration(let id, let title): content = .iteration(id: id, title: title)
        case .number(let number): content = .number(number)
        case .date(let date): content = .date(date)
        case .text(let text): content = .text(text)
        }
        return ProjectCardValue(fieldID: record.fieldID, content: content)
    }

    // MARK: Board layout (#355)

    /// The card fields of the layouts without a view: assignees (GitHub only), due date, estimate.
    static func defaultCardFields(assignees: Bool) -> [ProjectBoardCardField] {
        (assignees ? [ProjectBoardCardField(kind: .assignees, name: "Assignees")] : [])
            + [ProjectBoardCardField(kind: .due, name: GitHubMapping.dueField), ProjectBoardCardField(kind: .estimate, name: "Estimate")]
    }

    /// The layout "Erledigung" (open and done) of a source without a column field.
    static func completionLayout(for kind: ProjectProgressReference.Kind, canMove: Bool) -> ProjectBoardLayout {
        ProjectBoardLayout(kind: .completion, canMove: canMove,
                           cardFields: defaultCardFields(assignees: kind == .gitHubProject || kind == .gitHubRepository))
    }

    /// The options of the field "Priority" of a project, most important first (the order of GitHub).
    static func priorityOptionIDs(_ config: ProjectBoardConfig) -> [String] {
        config.fields.first { $0.name == GitHubMapping.priorityField && $0.dataType == fieldTypeSingleSelect }?.options.map(\.id) ?? []
    }

    private static let fieldTypeSingleSelect = "SINGLE_SELECT"
    private static let fieldTypeIteration = "ITERATION"

    /// The layout of the board of a GitHub project (rules 2 and 14): the first board view with its column field and visible fields.
    /// The column field of the view, or the field "Status" when the view has none (or none that can be columns), makes the layout
    /// "Feld"; without a usable field the project shows open and done and takes no moves.
    static func layout(_ config: ProjectBoardConfig) -> ProjectBoardLayout {
        let view = config.boardView
        let columnCandidates = [view?.columnFieldID.flatMap(config.field(id:)),
                                config.fields.first { $0.name == GitHubMapping.statusField && $0.dataType == fieldTypeSingleSelect }]
        guard let field = columnCandidates.compactMap({ $0 }).first(where: {
            $0.dataType == fieldTypeSingleSelect || $0.dataType == fieldTypeIteration
        }) else {
            return completionLayout(for: .gitHubProject, canMove: false)
        }
        let column = ProjectBoardColumnField(
            id: field.id, name: field.name, kind: field.dataType == fieldTypeIteration ? .iteration : .singleSelect,
            isStatus: field.name == GitHubMapping.statusField && field.dataType == fieldTypeSingleSelect,
            options: field.options.map { option in
                ProjectBoardOption(id: option.id, name: option.name, color: option.color.flatMap { ProjectOptionColor(rawValue: $0.lowercased()) })
            })
        let cardFields = view.map { cardFields(of: $0, in: config, excluding: field.id) } ?? defaultCardFields(assignees: true)
        return ProjectBoardLayout(kind: .field(column), canMove: config.canWrite, cardFields: cardFields, viewName: view?.name)
    }

    /// The visible fields of a view in its order, without the title and the column field. A type that has no counterpart on an issue
    /// or no readable value is dropped.
    private static func cardFields(of view: ProjectBoardConfig.View, in config: ProjectBoardConfig, excluding columnFieldID: String)
        -> [ProjectBoardCardField] {
        view.fieldIDs.compactMap { id -> ProjectBoardCardField? in
            guard id != columnFieldID, let field = config.field(id: id) else { return nil }
            func card(_ kind: ProjectBoardCardField.Kind) -> ProjectBoardCardField {
                ProjectBoardCardField(kind: kind, name: field.name, fieldID: kind == .value ? field.id : nil)
            }
            if field.name == GitHubMapping.dueField && field.dataType == "DATE" { return card(.due) }
            if field.name == GitHubMapping.estimateHoursField || field.name == GitHubMapping.estimateDaysField { return card(.estimate) }
            switch field.dataType {
            case "ASSIGNEES": return card(.assignees)
            case "REPOSITORY": return card(.repository)
            case "LABELS": return card(.labels)
            case "MILESTONE": return card(.milestone)
            case "ISSUE_TYPE": return card(.issueType)
            case "PARENT_ISSUE": return card(.parentIssue)
            case "SUB_ISSUES_PROGRESS": return card(.subIssuesProgress)
            case "LINKED_PULL_REQUESTS": return card(.linkedPullRequests)
            case "SINGLE_SELECT", "ITERATION", "NUMBER", "TEXT", "DATE": return card(.value)
            default: return nil
            }
        }
    }

    /// A reminder. Completing a repeating reminder in the Reminders app moves it on, so it counts as one open item.
    /// `estimateMinutes` is the estimate set in Tagwerk (EventKit has no such field).
    static func fact(_ record: ReminderRecord, estimateMinutes: Int? = nil) -> ProjectItemFact {
        ProjectItemFact(id: record.id, title: record.title, createdAt: record.createdAt,
                        closedAt: record.isCompleted ? record.completedAt : nil, state: record.isCompleted ? .completed : .open,
                        due: record.due, taskKey: TaskID(source: .reminders, rawValue: record.id).key,
                        estimateMinutes: estimateMinutes, priorityRank: record.ekPriority > 0 ? record.ekPriority : nil)
    }

    /// A local task. Tasks completed before the weekly review stored the time have no completion date.
    static func fact(_ task: LocalTask) -> ProjectItemFact {
        ProjectItemFact(id: task.id.uuidString, title: task.title, createdAt: task.createdAt,
                        closedAt: task.isCompleted ? task.completedAt : nil, state: task.isCompleted ? .completed : .open,
                        due: task.due, taskKey: TaskID(source: .local, rawValue: task.id.uuidString).key,
                        estimateMinutes: task.estimateMinutes, priorityRank: task.priority?.rawValue)
    }

    /// The task (`TaskID.key`) whose records belong to the item, open or closed. `taskKey` of a GitHub item is set only while Tagwerk has
    /// the issue loaded (to open the editor), but the focus time, the blocks and the activity log of an issue that was completed stay
    /// in the records, so the key is built from the issue ID, the same ID `GitHubMapping` gives the `TaskID`.
    static func recordKey(of kind: ProjectProgressReference.Kind, _ fact: ProjectItemFact) -> String? {
        switch kind {
        case .jira: TaskID(source: .jira, rawValue: fact.id).key
        case .gitHubProject, .gitHubRepository: TaskID(source: .github, rawValue: fact.id).key
        case .remindersList, .local: fact.taskKey
        }
    }

    /// The tasks whose time belongs to the project: every item, open or closed.
    static func timeKeys(of kind: ProjectProgressReference.Kind, facts: [ProjectItemFact]) -> Set<String> {
        Set(facts.compactMap { recordKey(of: kind, $0) })
    }

    /// When each closed item of the project was completed or closed, by task key.
    static func closedDates(of kind: ProjectProgressReference.Kind, facts: [ProjectItemFact]) -> [String: Date] {
        var dates: [String: Date] = [:]
        for fact in facts {
            if let key = recordKey(of: kind, fact), let closedAt = fact.closedAt { dates[key] = closedAt }
        }
        return dates
    }

    /// The reason a failed GitHub request is shown with.
    static func failure(_ error: Error) -> ProjectLoadFailure {
        guard let error = error as? GitHubAPIError else { return .other }
        switch error {
        case .network: return .offline
        case .http(let status): return status == 403 || status == 429 ? .rateLimited : .other
        case .graphQL(let message): return message.localizedCaseInsensitiveContains("rate limit") ? .rateLimited : .other
        case .decoding, .invalidRepository: return .other
        }
    }
}
