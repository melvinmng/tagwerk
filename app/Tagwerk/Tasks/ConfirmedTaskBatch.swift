import Foundation
import TagwerkCore

/// The immutable selection approved in a meeting review or playbook preview. Keep the same IDs
/// across taps, retries and restoration. Only the displayed task fields leave this device.
struct ConfirmedTaskBatch: Codable, Equatable, Sendable {
    let id: UUID
    let steps: [Step]

    enum Target: Codable, Equatable, Sendable {
        case local
        case reminders(listID: String)
        case github(login: String, repository: String, projectIDs: [String])
        case jira(accountID: String, projectID: String, issueTypeID: String, priorityID: String? = nil,
                  parentKey: String? = nil, fields: [String: String] = [:])

        var source: TaskSource {
            switch self {
            case .local: .local
            case .reminders: .reminders
            case .github: .github
            case .jira: .jira
            }
        }
    }

    struct Step: Codable, Equatable, Identifiable, Sendable {
        let id: UUID
        let target: Target
        let title: String
        var notes: String?
        var checklist: [String] = []
        var due: DueDate?
        var estimateMinutes: Int?
        var priority: Priority?
        var load: CognitiveLoad?
        /// Optional for decoding older receipts. Never infer a missing identity from the current session.
        var sourceAccountID: String?

        var hasAccountBinding: Bool {
            switch target {
            case .reminders, .github:
                sourceAccountID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            case .local, .jira:
                true
            }
        }

        /// Use this same projection for preview and creation. Checkboxes are plain task notes
        /// on sources without native checklist support. Load stays in the local planning store.
        var draft: TaskDraft {
            let boxes = checklist.map { "- [ ] " + $0 }.joined(separator: "\n")
            let body = [notes, boxes].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            var draft = TaskDraft(title: title, notes: body.isEmpty ? nil : body, due: due,
                                  priority: priority, estimateMinutes: estimateMinutes)
            switch target {
            case .local: break
            case .reminders(let listID): draft.containerID = listID
            case .github(_, let repository, let projects):
                draft.containerID = repository
                draft.subContainerIDs = projects
            case .jira(_, let project, let type, let priorityID, let parent, let fields):
                draft.containerID = project
                draft.issueTypeID = type
                draft.priorityID = priorityID
                draft.parentKey = parent
                draft.creationFields = fields
            }
            return draft
        }

        func isValid(calendar: Calendar) -> Bool {
            func filled(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard hasAccountBinding, filled(title), !title.contains(where: \.isNewline),
                  (1...EstimateHours.maximumMinutes).contains(estimateMinutes ?? 1),
                  checklist.allSatisfy({ filled($0) && !$0.contains(where: \.isNewline) }) else { return false }
            if let due {
                guard (1...9999).contains(due.year), (1...12).contains(due.month), (1...31).contains(due.day),
                      (0...23).contains(due.hour ?? 0), (0...59).contains(due.minute ?? 0),
                      !target.source.isRemote || !due.hasTime,
                      DueDate(date: due.startDate(in: calendar), includeTime: due.hasTime, calendar: calendar) == due
                else { return false }
            }
            switch target {
            case .local: return true
            case .reminders(let list): return filled(list) && priority != .p5
            case .github(let login, let repository, let projects):
                let parts = repository.components(separatedBy: "/")
                return filled(login) && parts.count == 2 && parts.allSatisfy(filled)
                    && Set(projects).count == projects.count && projects.allSatisfy(filled)
                    && (!projects.isEmpty || (due == nil && estimateMinutes == nil && priority == nil))
            case .jira(let account, let project, let type, let priorityID, _, _):
                return filled(account) && filled(project) && filled(type) && title.count <= 255
                    && (priorityID == nil || priority == nil)
            }
        }
    }
}

/// The encrypted device journal binds receipts to the exact approved selection. Never put
/// a record or checkpoint error in telemetry, logs, cloud sync or a shareable export.
struct TaskBatchRecord: Codable, Equatable, Sendable {
    let batch: ConfirmedTaskBatch
    var outcomes: [UUID: Outcome]

    /// Persist before any local insert. The same identity and date on task and rating allow
    /// recovery between the SwiftData commit and the next file replacement.
    struct Reservation: Codable, Equatable, Sendable {
        let id: UUID
        let date: Date
        var taskID: TaskID { TaskID(source: .local, rawValue: id.uuidString) }
    }
    var reservations: [UUID: Reservation] = [:]
    var undoInProgress: Set<UUID> = []

    enum Outcome: Codable, Equatable, Sendable {
        case pending
        case undone
        /// Also the durable intent before a write. After interruption it requires reconciliation.
        case unconfirmed
        case notCreated(Failure)
        case created(id: TaskID, version: String, warnings: Set<Warning> = [])
        /// Jira accepted the POST but could not read back the item and its stable ID.
        case jiraCreated(key: String)
    }

    enum Failure: String, Codable, Sendable { case unavailable, localSave, rejected }
    enum Warning: String, Codable, Sendable { case loadNotSaved, fieldsNotConfirmed }

    var isConsistent: Bool {
        let steps = Set(batch.steps.map(\.id))
        let local = Set(batch.steps.filter { $0.target == .local }.map(\.id))
        guard !steps.isEmpty, batch.steps.count == steps.count, Set(outcomes.keys) == steps,
              Set(reservations.keys).isSubset(of: local), Set(reservations.values.map(\.id)).count == reservations.count,
              undoInProgress.isSubset(of: local) else { return false }
        var created = Set<TaskID>()
        for step in batch.steps {
            guard let outcome = outcomes[step.id] else { return false }
            if undoInProgress.contains(step.id) {
                guard case .created = outcome else { return false }
            }
            switch outcome {
            case .created(let id, _, _):
                guard id.source == step.target.source, !id.rawValue.isEmpty, created.insert(id).inserted else { return false }
                if step.target == .local && reservations[step.id]?.taskID != id { return false }
            case .jiraCreated(let key):
                guard step.target.source == .jira, !key.isEmpty else { return false }
            case .undone:
                guard step.target == .local, reservations[step.id] != nil else { return false }
            case .pending, .unconfirmed, .notCreated: break
            }
        }
        return true
    }

    var canResume: Bool {
        undoInProgress.isEmpty && !outcomes.values.contains(.undone)
            && !reservations.keys.contains { outcomes[$0] == .unconfirmed }
    }

    var retryableIDs: Set<UUID> {
        guard canResume else { return [] }
        return Set(outcomes.compactMap { id, outcome in
            if case .notCreated = outcome { return id }
            return nil
        })
    }

    var pendingIDs: Set<UUID> {
        guard canResume else { return [] }
        return Set(outcomes.compactMap { $0.value == .pending ? $0.key : nil })
    }

    /// Preparation only. Re-read records, ratings and related data inside the future undo
    /// transaction before deleting anything. Never offer an external deletion or issue closure.
    func localUndoCandidates(current: [TaskID: TaskItem], loads: [TaskID: CognitiveLoad]) -> [TaskID] {
        batch.steps.reversed().compactMap { step in
            guard step.target == .local, case .created(let id, let version, _) = outcomes[step.id],
                  id.source == .local, !version.isEmpty, let item = current[id], item.id == id,
                  item.version == version, !item.isCompleted, item.recurrence == nil,
                  item.title == step.title, item.notes == step.draft.notes, item.due == step.due,
                  item.priority == step.priority, item.estimateMinutes == step.estimateMinutes,
                  loads[id] == step.load else { return nil }
            return id
        }
    }
}
