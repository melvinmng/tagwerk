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
        let overdue: Bool
        let waiting: Bool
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
            // GitHub's editable subcontainers omit read-only boards. Statuses retain every visible placement.
            let children: [TaskContainer]
            if task.id.source == .github {
                children = task.statuses.compactMap { placement in
                    guard !GitHubMapping.isDone(placement.current) else { return nil }
                    return TaskContainer(id: placement.subContainerID, name: placement.subContainerName, colorHex: nil)
                }
                guard !children.isEmpty else { continue }
            } else {
                children = task.subContainers
            }
            for (index, group) in ([task.container] + children).enumerated() {
                guard group.name.caseInsensitiveCompare(query.name) == .orderedSame,
                      !group.id.isEmpty, canRead(task, group, index != 0) else { continue }
                let identity = Container(source: task.id.source, id: group.id, isSubcontainer: index != 0)
                guard match == nil || match == identity else { return nil }
                match = identity
                let minutes = task.estimateMinutes.flatMap { $0 > 0 ? $0 : nil }
                rows[task.id] = Fact(overdue: task.due.map { PlanDay($0) < today } ?? false,
                                     waiting: waiting(task.id), minutes: minutes)
            }
        }
        guard let match, !rows.isEmpty else { return nil }
        self.query = query
        self.container = match
        self.facts = rows
    }

    @MainActor
    var json: String {
        let estimates = facts.values.compactMap(\.minutes)
        var result: [String: Any] = [
            "basis": "visible open tasks only", "open": facts.count,
            "overdue": facts.values.filter(\.overdue).count,
            "waiting": facts.values.filter(\.waiting).count,
            "without_estimate": facts.count - estimates.count
        ]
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
            guard taskList.shownSources.contains(source), taskList.sourceStates[source] == .loaded,
                  !taskList.loadingSources.contains(source), let provider = taskList.provider(for: source),
                  provider.isListed(task) else { return false }
            return summaryAccess(task, group, child)
        }
    }
}
