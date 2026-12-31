import Foundation
import GitHubKit
import TagwerkCore

/// Only the counts are serialized. Local identity and membership are kept until the next transport check.
struct ChatProjectSummary: Equatable {
    private struct Container: Hashable {
        let source: TaskSource
        let id: String
        let isSubcontainer: Bool
    }

    private struct Fact: Equatable {
        let overdue: Bool?
        let waiting: Bool
        let minutes: Int?
    }

    private struct Match {
        let container: Container
        let due: PlanDay?
        let minutes: Int?
    }

    let query: ChatProjectQuery
    private let container: Container
    private let facts: [TaskID: Fact]

    init?(query: ChatProjectQuery, tasks: [TaskItem], today: PlanDay, waiting: (TaskID) -> Bool,
          canRead: (TaskItem, TaskContainer, Bool) -> Bool) {
        var match: Container?
        var rows: [TaskID: Fact] = [:]
        for task in tasks where !task.isCompleted {
            if let source = query.source, source != task.id.source { continue }
            for candidate in Self.matches(task, named: query.name, canRead: canRead) {
                guard match == nil || match == candidate.container else { return nil }
                match = candidate.container
                let overdue: Bool?
                if let due = candidate.due { overdue = due < today }
                else { overdue = task.id.source == .github ? nil : false }
                rows[task.id] = Fact(overdue: overdue, waiting: waiting(task.id), minutes: candidate.minutes)
            }
        }
        guard let match, !rows.isEmpty else { return nil }
        self.query = query
        self.container = match
        self.facts = rows
    }

    private static func matches(_ task: TaskItem, named name: String,
                                canRead: (TaskItem, TaskContainer, Bool) -> Bool) -> [Match] {
        func named(_ group: TaskContainer) -> Bool {
            !group.id.isEmpty && group.name.caseInsensitiveCompare(name) == .orderedSame
        }
        guard task.id.source == .github else {
            return ([task.container] + task.subContainers).enumerated().compactMap { index, group in
                guard named(group), canRead(task, group, index != 0) else { return nil }
                let id = Container(source: task.id.source, id: group.id, isSubcontainer: index != 0)
                return Match(container: id, due: task.due.map(PlanDay.init),
                             minutes: task.estimateMinutes.flatMap { $0 > 0 ? $0 : nil })
            }
        }

        // Statuses include read-only boards, in project number order. Never use global issue fields here.
        let repository = named(task.container) && canRead(task, task.container, false)
        var matches: [Match] = []
        var selected: [Match] = []
        for placement in task.statuses where !GitHubMapping.isDone(placement.current) {
            let group = TaskContainer(id: placement.subContainerID, name: placement.subContainerName, colorHex: nil)
            let isNamedBoard = named(group)
            guard !group.id.isEmpty, repository || isNamedBoard, canRead(task, group, true) else { continue }
            let id = Container(source: .github, id: group.id, isSubcontainer: true)
            let board = Match(container: id, due: placement.due.map(PlanDay.init),
                              minutes: placement.estimateMinutes.flatMap { $0 > 0 ? $0 : nil })
            if isNamedBoard { matches.append(board) }
            if repository { selected.append(board) }
        }
        if !selected.isEmpty {
            let id = Container(source: .github, id: task.container.id, isSubcontainer: false)
            matches.append(Match(container: id, due: selected.compactMap(\.due).min(),
                                 minutes: selected.lazy.compactMap(\.minutes).first))
        }
        return matches
    }

    private var basis: String {
        guard container.source == .github else { return "visible open tasks only" }
        return container.isSubcontainer
            ? "Visible open issues on the named GitHub project board only"
            : "Visible open GitHub repository issues counted once, earliest known date and first estimate by project number among selected open projects"
    }

    @MainActor
    var json: String {
        let estimates = facts.values.compactMap(\.minutes)
        var result: [String: Any] = [
            "basis": basis, "open": facts.count,
            "waiting": facts.values.filter(\.waiting).count,
            "without_estimate": facts.count - estimates.count
        ]
        let dueStates = facts.values.compactMap(\.overdue)
        if dueStates.count == facts.count {
            result["overdue"] = dueStates.filter { $0 }.count
        } else {
            result["overdue"] = NSNull()
        }
        if !estimates.isEmpty {
            var total = 0
            for value in estimates {
                let (next, overflow) = total.addingReportingOverflow(value)
                guard !overflow else { return AppTools.error("The sum of estimates is unavailable.") }
                total = next
            }
            result["estimated_minutes"] = total
        }
        return AppTools.json(result)
    }
}

extension AppTools {
    func projectSummary(_ query: ChatProjectQuery) -> ChatProjectSummary? {
        ChatProjectSummary(query: query, tasks: taskList.items, today: planning.today,
                           waiting: { taskList.waitingMarks[$0.key] != nil }) { task, group, child in
            let source = task.id.source
            guard taskList.manualSources.contains(source), taskList.sourceStates[source] == .loaded,
                  !taskList.loadingSources.contains(source), let provider = taskList.provider(for: source),
                  provider.isListed(task) else { return false }
            return summaryAccess(task, group, child)
        }
    }
}
