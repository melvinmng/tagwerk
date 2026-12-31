import Foundation
import TagwerkCore

/// Only SwiftData tasks participate. A fresh read determines which reserved inserts committed
/// and which of their rows may still be removed. Removal must either commit all rows or throw.
@MainActor
protocol TaskBatchLocalStorage {
    func present(in record: TaskBatchRecord) throws -> Set<UUID>
    func undoable(in record: TaskBatchRecord) throws -> [UUID]
    func remove(_ stepIDs: [UUID], from record: TaskBatchRecord) throws
}

struct TaskBatchUndoPreview {
    fileprivate let record: TaskBatchRecord
    let steps: [ConfirmedTaskBatch.Step]

    var batchID: UUID { record.batch.id }
}

extension ConfirmedTaskBatchService {
    private func snapshot(_ id: UUID, journal: any TaskBatchJournal) throws -> TaskBatchRecord {
        guard !isRunning else { throw TaskBatchError.busy }
        guard let record = try journal.load(id) else { throw TaskBatchError.missingRecord }
        guard record.batch.id == id, record.isConsistent else { throw TaskBatchError.mismatchedRecord }
        return record
    }

    /// Reconcile local commits, including an interruption between the database and file writes.
    /// No source requests or automatic retries. Missing local inserts remain unconfirmed since
    /// an independently deleted task cannot be distinguished from an interrupted insertion.
    func restore(_ id: UUID, journal: any TaskBatchJournal, local: any TaskBatchLocalStorage) throws -> TaskBatchRecord {
        let saved = try snapshot(id, journal: journal)
        let uncertain = Set(saved.reservations.keys.filter { saved.outcomes[$0] == .unconfirmed })
        guard !uncertain.isEmpty || !saved.undoInProgress.isEmpty else { return saved }

        let present = try local.present(in: saved)
        var record = saved
        if !saved.undoInProgress.isEmpty {
            let remaining = saved.undoInProgress.intersection(present)
            guard remaining.isEmpty || remaining == saved.undoInProgress else { throw TaskBatchError.staleUndo }
            if remaining.isEmpty {
                for step in saved.undoInProgress { record.outcomes[step] = .undone }
            }
            record.undoInProgress = []
        }
        for step in uncertain.intersection(present) {
            guard let reservation = saved.reservations[step] else { throw TaskBatchError.mismatchedRecord }
            // LocalTask starts at revision 1. Never adopt a later edit as the undo baseline.
            record.outcomes[step] = .created(id: reservation.taskID, version: "1")
        }
        if record != saved { try journal.replace(record, expecting: saved) }
        return record
    }

    func previewUndo(_ id: UUID, journal: any TaskBatchJournal,
                     local: any TaskBatchLocalStorage) throws -> TaskBatchUndoPreview {
        let record = try restore(id, journal: journal, local: local)
        let eligible = Set(try local.undoable(in: record))
        let steps = record.batch.steps.reversed().filter { step in
            guard step.target == .local, case .created = record.outcomes[step.id] else { return false }
            return eligible.contains(step.id)
        }
        return TaskBatchUndoPreview(record: record, steps: steps)
    }

    /// Accept only a preview shown to and explicitly confirmed by the user. Persist intent
    /// before touching SwiftData. An interrupted or failed transaction never runs on restore.
    func undoConfirmed(_ preview: TaskBatchUndoPreview, journal: any TaskBatchJournal,
                       local: any TaskBatchLocalStorage) throws -> TaskBatchRecord {
        let original = try snapshot(preview.batchID, journal: journal)
        guard !preview.steps.isEmpty, original == preview.record else { throw TaskBatchError.staleUndo }
        let steps = preview.steps.map(\.id)
        var intent = original
        intent.undoInProgress = Set(steps)
        try journal.replace(intent, expecting: original)
        do {
            try whileUndoing { try local.remove(steps, from: original) }
        } catch {
            // If clearing the intent fails too, restore will reconcile the database on next open.
            try journal.replace(original, expecting: intent)
            throw error
        }
        var result = original
        for id in steps { result.outcomes[id] = .undone }
        do { try journal.replace(result, expecting: intent) }
        catch { throw TaskBatchError.checkpoint(result) }
        return result
    }

    /// Record the user's explicit match to a live item. A missing search result can never
    /// authorize another POST. The app verifies the current provider and account before entry.
    func confirmMatch(_ item: TaskItem, stepID: UUID, in batchID: UUID,
                      journal: any TaskBatchJournal) throws -> TaskBatchRecord {
        let original = try snapshot(batchID, journal: journal)
        guard let step = original.batch.steps.first(where: { $0.id == stepID }),
              step.hasAccountBinding, step.target != .local, step.target.source == item.id.source,
              step.draft.containerID == item.container.id, item.title == step.title else {
            throw TaskBatchError.invalidMatch
        }
        switch original.outcomes[stepID] {
        case .unconfirmed: break
        case .jiraCreated(let key):
            guard item.jiraKey == key || item.id.rawValue.split(separator: ":").last.map(String.init) == key
            else { throw TaskBatchError.invalidMatch }
        default: throw TaskBatchError.invalidMatch
        }
        var record = original
        var warnings: Set<TaskBatchRecord.Warning> = [.fieldsNotConfirmed]
        if step.load != nil { warnings.insert(.loadNotSaved) }
        record.outcomes[stepID] = .created(id: item.id, version: item.version, warnings: warnings)
        try journal.replace(record, expecting: original)
        return record
    }
}
