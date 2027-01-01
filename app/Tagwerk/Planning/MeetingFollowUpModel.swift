import Foundation
import Observation
import TagwerkCore

@MainActor @Observable
final class MeetingFollowUpModel {
    typealias Step = ConfirmedTaskBatch.Step

    let store: MeetingFollowUpStore
    private let journal: any TaskBatchJournal
    private var environment: AppEnvironment { store.environment }

    var plan = MeetingFollowUpPlan()
    private(set) var receipt: MeetingFollowUpStore.Receipt?
    private(set) var record: TaskBatchRecord?
    private(set) var active: [UUID] = []
    private(set) var busy = false
    private(set) var loaded = false
    private(set) var failed = false
    private(set) var checkedStep: UUID?
    private(set) var matches: [TaskItem] = []

    init(store: MeetingFollowUpStore, journal: any TaskBatchJournal = DeviceTaskBatchJournal()) {
        self.store = store
        self.journal = journal
    }

    var progress: MeetingFollowUpProgress? {
        record.map { MeetingFollowUpProgress(completed: receipt?.completedAt != nil, record: $0) }
    }

    func open() {
        guard !busy else { return }
        failed = false
        do { try reload() }
        catch { failed = true }
    }

    /// Never fall back to a blank form if either the receipt or the journal is unreadable.
    private func reload() throws {
        loaded = false
        matches = []
        checkedStep = nil
        record = nil
        receipt = nil
        receipt = try store.receipt()
        if let receipt {
            plan = MeetingFollowUpPlan()
            if receipt.hasBatch {
                var restored = try environment.restoreTaskBatch(receipt.runID, journal: journal)
                if receipt.completedAt != nil {
                    let local = restored.batch.steps.filter { $0.target == .local }
                    guard local.count == receipt.links.count, local.allSatisfy({ step in
                        guard let link = receipt.links[step.id] else { return false }
                        return link == restored.reservations[step.id]?.taskID
                    }) else { throw TaskBatchError.mismatchedRecord }
                } else if receipt.pending != nil, receipt.noteID == nil, receipt.links.isEmpty {
                    let progress = MeetingFollowUpProgress(completed: false, record: restored)
                    restored = try progress.recoverLocalRetry(pendingRunID: receipt.runID, journal: journal)
                }
                record = restored
            }
        }
        loaded = true
    }

    /// Claim the tap synchronously, including the time spent validating destinations.
    @discardableResult
    func confirm() -> Task<Void, Never>? {
        guard receipt == nil else { return nil }
        let approved = plan
        return perform {
            let prepared = try self.store.confirm(approved, journal: self.journal)
            try self.reload()
            if let prepared, self.receipt?.completedAt == nil {
                try await self.finishLocal(prepared)
            }
        }
    }

    /// Clearing a deleted contact only revises the pending input. Completion still
    /// requires a separate approval of the remaining steps in the same run.
    @discardableResult
    func clearMissingContact(_ id: UUID) -> Task<Void, Never>? {
        guard let progress, !progress.localSelection.isEmpty, let pending = receipt?.pending,
              pending.friendID == id, store.isMissingContact(id) else { return nil }
        return perform {
            let runID = progress.record.batch.id
            guard try self.environment.restoreTaskBatch(runID, journal: self.journal) == progress.record
            else { throw TaskBatchError.unsafeRetry }
            try self.store.clearMissingContact(runID: runID, details: pending)
        }
    }

    @discardableResult
    func retryLocal() -> Task<Void, Never>? {
        guard let record, progress?.localSelection.isEmpty == false else { return nil }
        if let id = receipt?.pending?.friendID, store.contacts.label(for: id) == nil { return nil }
        return perform { try await self.finishLocal(record) }
    }

    private func finishLocal(_ approved: TaskBatchRecord) async throws {
        guard let pending = receipt?.pending, let progress, progress.record == approved,
              !progress.localSelection.isEmpty, store.available else { throw TaskBatchError.unsafeRetry }
        defer {
            if (try? store.receipt())?.completedAt != nil { store.publish(pending) }
        }
        let result = try await environment.resumeTaskBatch(approved.batch.id, confirmedSteps: progress.localSelection,
                                                           journal: journal, stageLocal: store.stage(approved, details: pending),
                                                           progress: update)
        if !result.retryableIDs.isDisjoint(with: progress.localSelection) { failed = true }
    }

    @discardableResult
    func send(_ step: Step) -> Task<Void, Never>? {
        guard let progress, progress.maySend(step) else { return nil }
        return perform {
            try self.check(step, against: progress)
            _ = try await self.environment.resumeTaskBatch(progress.record.batch.id, confirmedSteps: [step.id],
                                                            journal: self.journal, progress: self.update)
        }
    }

    /// Do not offer cached items before an explicit refresh of the original account.
    @discardableResult
    func refresh(_ step: Step) -> Task<Void, Never>? {
        guard let progress, progress.needsMatch(step) else { return nil }
        return perform {
            try self.check(step, against: progress)
            await self.environment.taskList.reload(only: [step.target.source])
            try self.check(step, against: progress)
            self.matches = progress.candidates(for: step, in: self.environment.taskList.items)
            self.checkedStep = step.id
        }
    }

    @discardableResult
    func match(_ item: TaskItem, to step: Step) -> Task<Void, Never>? {
        guard let progress, progress.needsMatch(step), checkedStep == step.id, matches.contains(item) else { return nil }
        return perform {
            try self.check(step, against: progress)
            _ = try self.environment.confirmTaskBatchMatch(item, stepID: step.id, in: progress.record.batch.id, journal: self.journal)
        }
    }

    private func check(_ step: Step, against progress: MeetingFollowUpProgress) throws {
        guard let current = try store.receipt(), current.runID == progress.record.batch.id,
              current.completedAt != nil, environment.canUseTaskBatchTarget(step),
              try environment.restoreTaskBatch(current.runID, journal: journal) == progress.record
        else { throw TaskBatchError.unsafeRetry }
    }

    private func update(_ value: ConfirmedTaskBatchService.Progress) {
        active = value.active
        record = value.record
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) -> Task<Void, Never>? {
        guard loaded, !busy else { return nil }
        busy = true
        failed = false
        checkedStep = nil
        matches = []
        return Task {
            defer { busy = false; active = [] }
            do {
                try await operation()
                if checkedStep == nil { try reload() }
            } catch TaskBatchError.checkpoint(let last) {
                record = last
                loaded = false
                failed = true
            } catch {
                try? reload()
                failed = true
            }
        }
    }
}
