import Foundation
import GitHubKit
import TagwerkCore

/// Only explicitly typed action fields can enter the task journal. There is deliberately
/// no calendar event, briefing or existing note in the input to this projection.
struct MeetingFollowUpPlan: Equatable {
    struct Waiting: Codable, Equatable {
        var person: String
        var day: PlanDay
    }

    struct LocalDetails: Codable, Equatable {
        var decisions = ""
        var friendID: UUID?
        var waiting: [UUID: Waiting] = [:]
    }

    let id = UUID()
    var local = LocalDetails()
    var steps: [ConfirmedTaskBatch.Step] = []

    var hasContent: Bool {
        !steps.isEmpty || local.friendID != nil || !local.decisions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Avoid persisting pasted addresses while allowing standalone GitHub mentions.
    static func hasAddress(_ text: String) -> Bool {
        text.precomposedStringWithCompatibilityMapping.range(of: #"[^\s<>@]+@[^\s<>@]+"#, options: .regularExpression) != nil
    }

    var containsAddress: Bool {
        if Self.hasAddress(local.decisions) || local.waiting.values.contains(where: { Self.hasAddress($0.person) }) { return true }
        return steps.contains { step in
            let draft = step.draft
            return [draft.title, draft.notes, draft.parentKey].compactMap { $0 }.contains(where: Self.hasAddress)
                || draft.creationFields.values.contains(where: Self.hasAddress)
        }
    }

    /// The batch writer applies the same due date to every selected project.
    static func supportsGitHubDueDate(projectIDs: [String], in catalog: GitHubCatalog?) -> Bool {
        guard let catalog, !projectIDs.isEmpty else { return false }
        return projectIDs.allSatisfy { id in
            guard let project = catalog.projects.first(where: { $0.id == id }) else { return false }
            return project.canWrite && project.field(named: GitHubMapping.dueField) != nil
        }
    }

    func prepared(calendar: Calendar, gitHubCatalog: @autoclosure () -> GitHubCatalog? = nil) throws -> TaskBatchRecord? {
        let localIDs = Set(steps.filter { $0.target == .local }.map(\.id))
        guard hasContent, !containsAddress, Set(steps.map(\.id)).count == steps.count,
              Set(local.waiting.keys).isSubset(of: localIDs),
              local.waiting.values.allSatisfy({ PlanDay(date: $0.day.startDate(in: calendar), calendar: calendar) == $0.day })
        else { throw TaskBatchError.invalidSelection }
        guard !steps.isEmpty else { return nil }
        var outcomes: [UUID: TaskBatchRecord.Outcome] = [:]
        for step in steps {
            guard step.isValid(calendar: calendar) else { throw TaskBatchError.invalidStep(step.id) }
            if case .github(_, _, let projects) = step.target, step.due != nil,
               !Self.supportsGitHubDueDate(projectIDs: projects, in: gitHubCatalog()) {
                throw TaskBatchError.invalidStep(step.id)
            }
            switch step.target {
            case .reminders, .github:
                guard step.sourceAccountID?.isEmpty == false else { throw TaskBatchError.invalidStep(step.id) }
            case .local, .jira: break
            }
            outcomes[step.id] = .pending
        }
        return TaskBatchRecord(batch: ConfirmedTaskBatch(id: id, steps: steps), outcomes: outcomes)
    }
}

/// A local transaction is indivisible. A subsequent approval always covers exactly one
/// external draft, even if other rows happen to be eligible at the same time.
struct MeetingFollowUpProgress: Equatable {
    let completed: Bool
    let record: TaskBatchRecord

    /// Call immediately after restore has checked every reservation against fresh local rows.
    /// Only a still-pending receipt in the same transaction proves these tasks never committed.
    @MainActor
    func recoverLocalRetry(pendingRunID: UUID, journal: any TaskBatchJournal) throws -> TaskBatchRecord {
        guard !completed, record.batch.id == pendingRunID, record.isConsistent,
              !record.reservations.isEmpty, record.batch.steps.allSatisfy({ step in
                  if step.target != .local { return record.outcomes[step.id] == .pending }
                  return record.reservations[step.id] != nil && record.outcomes[step.id] == .unconfirmed
              }) else { return record }
        var recovered = record
        for id in record.reservations.keys { recovered.outcomes[id] = .notCreated(.localSave) }
        try journal.replace(recovered, expecting: record)
        return recovered
    }

    var localSelection: Set<UUID> {
        let local = Set(record.batch.steps.filter { $0.target == .local }.map(\.id))
        guard !completed, local.isSubset(of: record.pendingIDs.union(record.retryableIDs)) else { return [] }
        return local
    }

    func maySend(_ step: ConfirmedTaskBatch.Step) -> Bool {
        guard completed, step.target != .local, record.batch.steps.contains(step),
              record.pendingIDs.contains(step.id) || record.retryableIDs.contains(step.id) else { return false }
        return record.batch.steps.allSatisfy { action in
            guard action.target == .local else { return true }
            if case .created = record.outcomes[action.id] { return true }
            return false
        }
    }

    func needsMatch(_ step: ConfirmedTaskBatch.Step) -> Bool {
        guard completed, step.target != .local, record.batch.steps.contains(step) else { return false }
        switch record.outcomes[step.id] {
        case .unconfirmed, .jiraCreated: return true
        default: return false
        }
    }

    func candidates(for step: ConfirmedTaskBatch.Step, in items: [TaskItem]) -> [TaskItem] {
        guard needsMatch(step) else { return [] }
        let used = Set(record.outcomes.values.compactMap { outcome -> TaskID? in
            if case .created(let id, _, _) = outcome { return id }
            return nil
        })
        return items.filter { item in
            guard !used.contains(item.id), item.id.source == step.target.source,
                  item.container.id == step.draft.containerID, item.title == step.title else { return false }
            if case .jiraCreated(let key) = record.outcomes[step.id] {
                return item.jiraKey == key || item.id.rawValue.split(separator: ":").last.map(String.init) == key
            }
            return true
        }
    }
}
