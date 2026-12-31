import Foundation
import TagwerkCore

/// One authoritative journal for confirmed batches. Read the latest value on every invocation. Replace it
/// atomically before returning from save. A read error must throw, never masquerade as a new run.
@MainActor
protocol TaskBatchJournal {
    func load(_ batchID: UUID) throws -> TaskBatchRecord?
    func save(_ record: TaskBatchRecord) throws
}

extension TaskBatchJournal {
    /// Compare and replace synchronously on the main actor. Another window may have
    /// checkpointed this batch while preflight or a source request was suspended.
    func replace(_ record: TaskBatchRecord, expecting previous: TaskBatchRecord?) throws {
        guard record.isConsistent, try load(record.batch.id) == previous else { throw TaskBatchError.mismatchedRecord }
        try save(record)
    }
}

@MainActor
protocol TaskBatchWriter {
    typealias Step = ConfirmedTaskBatch.Step

    /// Read-only preflight. Recheck access at the write boundary after any suspension.
    func validate(_ step: Step) async throws
    /// Return items in input order after one commit. Throw only if no local task was saved.
    func createLocal(_ steps: [Step], reservations: [UUID: TaskBatchRecord.Reservation]) async throws -> [TaskItem]
    /// Once the source may have accepted a write, never return notCreated.
    func createExternal(_ step: Step) async -> TaskBatchRecord.Outcome
}

enum TaskBatchError: Error, Equatable {
    case busy, invalidSelection, invalidStep(UUID), unavailable(UUID), mismatchedRecord, unsafeRetry
    /// Preserve the most recent result for recovery even if the journal still has the intent.
    case checkpoint(TaskBatchRecord)
    case missingRecord, staleUndo, pendingChanges, invalidMatch
}

@MainActor
final class ConfirmedTaskBatchService {
    enum Request {
        case start
        /// Explicit selection only. Pending steps have never been attempted.
        case resume(Set<UUID>)
    }

    struct Progress {
        let record: TaskBatchRecord
        /// Empty after a result is saved. A local transaction has one or more active steps.
        let active: [UUID]
    }

    private(set) var isRunning = false
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) { self.now = now }

    /// Deletion hooks may synchronously notify observers. Keep recovery from reentering
    /// between the SwiftData commit and the final undo checkpoint.
    func whileUndoing<T>(_ operation: () throws -> T) throws -> T {
        guard !isRunning else { throw TaskBatchError.busy }
        isRunning = true
        defer { isRunning = false }
        return try operation()
    }

    /// Use the instance owned by TaskListModel for both meeting and playbook actions.
    /// Preflight the entire selection, commit the local group first, then write one external
    /// task at a time in preview order. A failed local transaction blocks external effects.
    func run(_ batch: ConfirmedTaskBatch, request: Request = .start, journal: any TaskBatchJournal,
             writer: any TaskBatchWriter, calendar: Calendar,
             progress: (Progress) -> Void = { _ in }) async throws -> TaskBatchRecord {
        guard !isRunning else { throw TaskBatchError.busy }
        isRunning = true
        defer { isRunning = false }

        let ids = Set(batch.steps.map(\.id))
        guard !ids.isEmpty, ids.count == batch.steps.count else { throw TaskBatchError.invalidSelection }
        var record: TaskBatchRecord
        let selected: [ConfirmedTaskBatch.Step]
        var persisted = try journal.load(batch.id)
        if let saved = persisted {
            guard saved.batch == batch, saved.isConsistent else { throw TaskBatchError.mismatchedRecord }
            guard case .resume(let wanted) = request else { return saved }
            let eligible = saved.pendingIDs.union(saved.retryableIDs)
            let local = Set(batch.steps.filter { $0.target == .local }.map(\.id))
            guard !wanted.isEmpty, wanted.isSubset(of: eligible),
                  local.isSubset(of: wanted) || local.allSatisfy({ id in
                      if case .created(let task, _, _) = saved.outcomes[id] { return task.source == .local }
                      return false
                  }) else { throw TaskBatchError.unsafeRetry }
            record = saved
            selected = batch.steps.filter { wanted.contains($0.id) }
        } else {
            guard case .start = request else { throw TaskBatchError.unsafeRetry }
            record = TaskBatchRecord(batch: batch, outcomes: Dictionary(uniqueKeysWithValues: ids.map { ($0, .pending) }))
            selected = batch.steps
        }

        for step in selected where !step.isValid(calendar: calendar) { throw TaskBatchError.invalidStep(step.id) }
        for step in selected {
            try Task.checkCancellation()
            do { try await writer.validate(step) }
            catch {
                try Task.checkCancellation()
                throw TaskBatchError.unavailable(step.id)
            }
        }

        func checkpoint(active: [UUID] = []) throws {
            var next = record
            for id in active { next.outcomes[id] = .unconfirmed }
            do { try journal.replace(next, expecting: persisted) }
            catch { throw TaskBatchError.checkpoint(record) }
            persisted = next
            record = next
            progress(Progress(record: record, active: active))
        }

        try Task.checkCancellation()
        let local = selected.filter { $0.target == .local }
        if !local.isEmpty {
            for step in local {
                record.reservations[step.id] = TaskBatchRecord.Reservation(id: UUID(), date: now())
            }
            try checkpoint(active: local.map(\.id))
            let items: [TaskItem]
            do { items = try await writer.createLocal(local, reservations: record.reservations) }
            catch {
                for step in local { record.outcomes[step.id] = .notCreated(.localSave) }
                try checkpoint()
                return record
            }
            guard items.count == local.count,
                  zip(local, items).allSatisfy({ record.reservations[$0.0.id]?.taskID == $0.1.id }) else {
                try checkpoint()
                return record
            }
            for (step, item) in zip(local, items) {
                record.outcomes[step.id] = .created(id: item.id, version: item.version)
            }
            try checkpoint()
        }

        for step in selected where step.target != .local {
            if Task.isCancelled { break }
            try checkpoint(active: [step.id])
            let outcome = await writer.createExternal(step)
            switch outcome {
            case .created(let id, _, _) where id.source != step.target.source || id.rawValue.isEmpty:
                record.outcomes[step.id] = .unconfirmed
            case .pending:
                record.outcomes[step.id] = .unconfirmed
            default:
                record.outcomes[step.id] = outcome
            }
            try checkpoint()
        }
        return record
    }
}
