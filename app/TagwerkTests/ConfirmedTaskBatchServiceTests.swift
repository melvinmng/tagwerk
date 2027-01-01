import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

/// Persist real encoded snapshots, including the intent that would survive a process exit.
@MainActor
final class TestTaskBatchJournal: TaskBatchJournal {
    enum Failure: Error { case storage }
    var data: Data?
    var failAt: Int?
    var saves = 0

    func load(_ batchID: UUID) throws -> TaskBatchRecord? {
        try data.map { try JSONDecoder().decode(TaskBatchRecord.self, from: $0) }
    }

    func save(_ record: TaskBatchRecord) throws {
        saves += 1
        if saves == failAt { throw Failure.storage }
        data = try JSONEncoder().encode(record)
    }
}

@MainActor
private final class BatchWriter: TaskBatchWriter {
    var unavailable: UUID?
    var failLocal = false
    var replies: [UUID: TaskBatchRecord.Outcome] = [:]
    var validated: [UUID] = []
    var local: [[TaskItem]] = []
    var external: [Step] = []
    var onValidate: (() throws -> Void)?
    var onWrite: (() async -> Void)?

    func validate(_ step: Step) async throws {
        validated.append(step.id)
        try onValidate?()
        if step.id == unavailable { throw TestTaskBatchJournal.Failure.storage }
    }

    func createLocal(_ steps: [Step], reservations: [UUID: TaskBatchRecord.Reservation]) async throws -> [TaskItem] {
        if failLocal { throw TestTaskBatchJournal.Failure.storage }
        let items = try steps.map { step in
            let reservation = try #require(reservations[step.id])
            return TaskItem(id: reservation.taskID, title: step.title,
                     notes: step.draft.notes, due: step.due, priority: step.priority, estimateMinutes: step.estimateMinutes,
                     isCompleted: false, container: TaskContainer(id: "local", name: "Local", colorHex: nil),
                     url: nil, version: "1", editableFields: [])
        }
        local.append(items)
        return items
    }

    func createExternal(_ step: Step) async -> TaskBatchRecord.Outcome {
        external.append(step)
        await onWrite?()
        return replies[step.id] ?? .created(id: TaskID(source: step.target.source, rawValue: step.id.uuidString), version: "1")
    }
}

@MainActor
private final class BatchLocalRows: TaskBatchLocalStorage {
    var stored = Set<UUID>()
    var removed: [[UUID]] = []
    var ineligible = Set<UUID>()

    func present(in record: TaskBatchRecord) throws -> Set<UUID> { stored }

    func undoable(in record: TaskBatchRecord) throws -> [UUID] {
        Array(stored.subtracting(ineligible))
    }

    func remove(_ stepIDs: [UUID], from record: TaskBatchRecord) throws {
        guard Set(stepIDs).isSubset(of: stored.subtracting(ineligible)) else { throw TaskBatchError.staleUndo }
        stored.subtract(stepIDs)
        removed.append(stepIDs)
    }
}

@MainActor
struct ConfirmedTaskBatchServiceTests {
    private typealias Step = ConfirmedTaskBatch.Step
    private let service = ConfirmedTaskBatchService()
    private let journal = TestTaskBatchJournal()
    private let writer = BatchWriter()
    private let calendar = Calendar(identifier: .gregorian)
    private let local = Step(id: UUID(), target: .local, title: "Agenda", notes: "Review", checklist: ["One", "Two"],
                             due: DueDate(year: 2028, month: 2, day: 29, hour: 10), estimateMinutes: 15, priority: .p2, load: .high)
    private let reminder = Step(id: UUID(), target: .reminders(listID: "work"), title: "Call", sourceAccountID: "source")
    private let github = Step(id: UUID(), target: .github(login: "viewer", repository: "team/demo", projectIDs: ["board"]),
                              title: "Issue", estimateMinutes: 45, priority: .p1, sourceAccountID: "node")
    private let jira = Step(id: UUID(), target: .jira(accountID: "viewer", projectID: "site:project:10", issueTypeID: "1",
                                                      priorityID: "2", parentKey: "APP-1", fields: ["field": "value"]),
                            title: "Follow-up", due: DueDate(year: 2027, month: 1, day: 4), load: .medium)

    private func run(_ batch: ConfirmedTaskBatch, _ request: ConfirmedTaskBatchService.Request = .start) async throws -> TaskBatchRecord {
        try await service.run(batch, request: request, journal: journal, writer: writer, calendar: calendar)
    }

    @Test func meetingApprovalCommitsOfflineAndDispatchesOnlyIndividuallyApprovedSteps() async throws {
        let issue = github
        var plan = MeetingFollowUpPlan()
        plan.steps = [issue, local, jira]
        plan.local.decisions = "Internal only"
        let initial = try #require(try plan.prepared(calendar: calendar))
        try journal.replace(initial, expecting: nil)
        let selection = MeetingFollowUpProgress(completed: false, record: initial).localSelection
        writer.unavailable = issue.id
        let saved = try await run(initial.batch, .resume(selection))
        #expect(writer.validated == [local.id] && writer.local.count == 1 && writer.external.isEmpty)
        #expect(saved.pendingIDs == [issue.id, jira.id])
        writer.unavailable = nil
        writer.replies[issue.id] = .unconfirmed
        let uncertain = try await run(saved.batch, .resume([issue.id]))
        #expect(MeetingFollowUpProgress(completed: true, record: uncertain).needsMatch(issue))
        await #expect(throws: TaskBatchError.unsafeRetry) { try await run(saved.batch, .resume([issue.id])) }
        writer.replies[jira.id] = .notCreated(.unavailable)
        let failed = try await run(saved.batch, .resume([jira.id]))
        #expect(failed.retryableIDs == [jira.id])
        writer.replies[jira.id] = .jiraCreated(key: "APP-7")
        let done = try await run(saved.batch, .resume([jira.id]))
        #expect(done.retryableIDs.isEmpty && done.pendingIDs.isEmpty)
        #expect(writer.external == [issue, jira, jira] && writer.local.count == 1)
    }

    @Test func validatesEverythingBeforeOneLocalCommitThenWritesInOrder() async throws {
        let other = Step(id: UUID(), target: .local, title: "Summary")
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [reminder, local, github, other, jira])
        var events: [[UUID]] = []
        let result = try await service.run(batch, journal: journal, writer: writer, calendar: calendar) { progress in
            #expect(writer.validated == batch.steps.map(\.id))
            #expect((try? journal.load(batch.id)) == progress.record)
            #expect(progress.active.allSatisfy { progress.record.outcomes[$0] == .unconfirmed })
            events.append(progress.active)
        }
        #expect(events == [[local.id, other.id], [], [reminder.id], [], [github.id], [], [jira.id], []])
        #expect(writer.local.count == 1)
        let item = try #require(writer.local.first?.first)
        #expect(item.notes == "Review\n\n- [ ] One\n- [ ] Two")
        #expect(item.due == local.due && item.priority == .p2 && item.estimateMinutes == 15)
        #expect(writer.external == [reminder, github, jira])
        #expect(reminder.draft.containerID == "work")
        #expect(github.draft.containerID == "team/demo" && github.draft.subContainerIDs == ["board"])
        #expect(github.draft.estimateMinutes == 45 && github.draft.priority == .p1)
        #expect(jira.draft.issueTypeID == "1" && jira.draft.parentKey == "APP-1" && jira.draft.priorityID == "2")
        #expect(jira.draft.creationFields == ["field": "value"] && jira.draft.due == jira.due)
        #expect(result.pendingIDs.isEmpty && result.retryableIDs.isEmpty)
        #expect(try journal.load(batch.id) == result)
    }

    @Test func invalidSelectionOrUnavailableLastTargetCreatesNothing() async throws {
        for steps in [[], [local, local]] {
            await #expect(throws: TaskBatchError.invalidSelection) {
                try await run(ConfirmedTaskBatch(id: UUID(), steps: steps))
            }
        }
        for invalid in [
            Step(id: UUID(), target: .local, title: "   "),
            Step(id: UUID(), target: .local, title: "X", checklist: ["\n"]),
            Step(id: UUID(), target: .local, title: "X", due: DueDate(year: 2027, month: 2, day: 29)),
            Step(id: UUID(), target: .local, title: "X", estimateMinutes: 0),
            Step(id: UUID(), target: .local, title: "X", estimateMinutes: .max),
            Step(id: UUID(), target: reminder.target, title: "X", priority: .p5, sourceAccountID: reminder.sourceAccountID),
            Step(id: UUID(), target: github.target, title: "X", due: local.due, sourceAccountID: github.sourceAccountID),
            Step(id: UUID(), target: .github(login: "me", repository: "a/b", projectIDs: []), title: "X", priority: .p1,
                 sourceAccountID: "node"),
            Step(id: UUID(), target: jira.target, title: "X", priority: .p2)
        ] {
            await #expect(throws: TaskBatchError.invalidStep(invalid.id)) {
                try await run(ConfirmedTaskBatch(id: UUID(), steps: [local, invalid]))
            }
        }
        #expect(writer.validated.isEmpty)
        writer.unavailable = jira.id
        await #expect(throws: TaskBatchError.unavailable(jira.id)) {
            try await run(ConfirmedTaskBatch(id: UUID(), steps: [local, reminder, jira]))
        }
        #expect(writer.local.isEmpty && writer.external.isEmpty && journal.saves == 0)
    }

    @Test func retryAfterRestorationExcludesSuccessUncertaintyAndAcceptedJiraPost() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, github, reminder, jira])
        writer.replies = [github.id: .unconfirmed, reminder.id: .notCreated(.rejected), jira.id: .jiraCreated(key: "APP-43")]
        let first = try await run(batch)
        #expect(first.retryableIDs == [reminder.id])
        #expect(try await run(batch) == first)
        for id in [local.id, github.id, jira.id, UUID()] {
            await #expect(throws: TaskBatchError.unsafeRetry) { try await run(batch, .resume([id, reminder.id])) }
        }
        writer.replies = [:]
        let restored = try await ConfirmedTaskBatchService().run(batch, request: .resume(first.retryableIDs),
                                                                journal: journal, writer: writer, calendar: calendar)
        #expect(restored.retryableIDs.isEmpty)
        #expect(restored.outcomes[jira.id] == .jiraCreated(key: "APP-43"))
        #expect(restored.outcomes[github.id] == .unconfirmed)
        #expect(writer.local.count == 1 && writer.external == [github, reminder, jira, reminder])
        #expect(writer.validated == batch.steps.map(\.id) + [reminder.id])
    }

    @Test func interruptedMeetingRollbackRequiresPendingReceiptAndAllReservationsMissing() async throws {
        let second = Step(id: UUID(), target: .local, title: "Second")
        var plan = MeetingFollowUpPlan()
        plan.steps = [local, second, jira]
        let intent = try #require(try plan.prepared(calendar: calendar))
        try journal.replace(intent, expecting: nil)
        writer.failLocal = true
        journal.failAt = 3
        await #expect(throws: TaskBatchError.self) { try await run(intent.batch, .resume([local.id, second.id])) }
        let rows = BatchLocalRows()
        let interrupted = try service.restore(plan.id, journal: journal, local: rows)
        #expect(interrupted.retryableIDs.isEmpty && interrupted.reservations.count == 2)
        func recover(_ record: TaskBatchRecord, completed: Bool = false, id: UUID) throws -> TaskBatchRecord {
            try MeetingFollowUpProgress(completed: completed, record: record).recoverLocalRetry(pendingRunID: id, journal: journal)
        }
        #expect(try recover(interrupted, completed: true, id: plan.id) == interrupted)
        #expect(try recover(interrupted, id: UUID()) == interrupted)
        var uncertain = interrupted
        uncertain.outcomes[jira.id] = .unconfirmed
        #expect(try recover(uncertain, id: plan.id) == uncertain)
        rows.stored = [second.id]
        let partial = try service.restore(plan.id, journal: journal, local: rows)
        #expect(try recover(partial, id: plan.id) == partial)
        #expect(throws: TaskBatchError.self) { try recover(interrupted, id: plan.id) }
        try journal.replace(interrupted, expecting: partial)
        rows.stored = []
        let restored = try service.restore(plan.id, journal: journal, local: rows)
        let recovered = try recover(restored, id: plan.id)
        #expect(recovered.retryableIDs == [local.id, second.id] && recovered.pendingIDs == [jira.id])
        #expect(writer.local.isEmpty && writer.external.isEmpty)
        writer.failLocal = false
        let saved = try await run(intent.batch, .resume(recovered.retryableIDs))
        #expect(saved.pendingIDs == [jira.id] && writer.local.count == 1 && writer.external.isEmpty)
        await #expect(throws: TaskBatchError.unsafeRetry) { try await run(intent.batch, .resume(recovered.retryableIDs)) }
    }

    @Test func localFailureBlocksExternalWritesAndRequiresTheWholeGroup() async throws {
        let another = Step(id: UUID(), target: .local, title: "Other")
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, github, another])
        writer.failLocal = true
        let first = try await run(batch)
        #expect(first.retryableIDs == [local.id, another.id] && first.pendingIDs == [github.id])
        #expect(writer.external.isEmpty)
        await #expect(throws: TaskBatchError.unsafeRetry) { try await run(batch, .resume([github.id])) }
        await #expect(throws: TaskBatchError.unsafeRetry) { try await run(batch, .resume([local.id])) }
        writer.failLocal = false
        let final = try await run(batch, .resume(first.pendingIDs.union(first.retryableIDs)))
        #expect(final.pendingIDs.isEmpty && final.retryableIDs.isEmpty)
        #expect(writer.local.count == 1 && writer.external == [github])
    }

    @Test func concurrentTapAndChangedPayloadCannotDuplicateAWrite() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [github])
        writer.onWrite = {
            await #expect(throws: TaskBatchError.busy) { try await run(batch) }
        }
        _ = try await run(batch)
        var changed = github
        changed.notes = "Edited after confirmation"
        await #expect(throws: TaskBatchError.mismatchedRecord) {
            try await run(ConfirmedTaskBatch(id: batch.id, steps: [changed]))
        }
        #expect(writer.external == [github] && !service.isRunning)
    }

    @Test func lostCheckpointStopsBeforeNextWriteAndRestoresConservatively() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [github, jira])
        journal.failAt = 1
        await #expect(throws: TaskBatchError.self) { try await run(batch) }
        #expect(writer.external.isEmpty)
        journal.failAt = 3
        do {
            _ = try await run(batch)
            Issue.record("Expected a journal write failure")
        } catch TaskBatchError.checkpoint(let latest) {
            guard case .created = latest.outcomes[github.id] else { Issue.record("Missing receipt"); return }
        }
        let saved = try #require(try journal.load(batch.id))
        #expect(saved.outcomes[github.id] == .unconfirmed && saved.pendingIDs == [jira.id])
        await #expect(throws: TaskBatchError.unsafeRetry) { try await run(batch, .resume([github.id])) }
        _ = try await run(batch, .resume([jira.id]))
        #expect(writer.external == [github, jira])
    }

    @Test func missingOrUnreadableJournalNeverStartsAReplacementRun() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [github])
        await #expect(throws: TaskBatchError.unsafeRetry) { try await run(batch, .resume([github.id])) }
        journal.data = Data("invalid".utf8)
        await #expect(throws: DecodingError.self) { try await run(batch) }
        #expect(writer.validated.isEmpty && writer.external.isEmpty)
    }

    @Test func aWarningDoesNotTurnAnAcceptedTaskIntoARetry() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [reminder, github])
        let id = TaskID(source: .reminders, rawValue: "work-1")
        writer.replies[reminder.id] = .created(id: id, version: "1", warnings: [.loadNotSaved])
        writer.replies[github.id] = .created(id: id, version: "1")
        let result = try await run(batch)
        #expect(result.outcomes[reminder.id] == writer.replies[reminder.id])
        #expect(result.outcomes[github.id] == .unconfirmed)
        #expect(result.retryableIDs.isEmpty && result.pendingIDs.isEmpty)
        #expect(try journal.load(batch.id) == result)
    }

    @Test func cancellationPreservesReturnedReceiptAndLeavesLaterStepsPending() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [reminder, github])
        writer.onWrite = { withUnsafeCurrentTask { $0?.cancel() } }
        let result = try await Task { try await run(batch) }.value
        #expect(result.pendingIDs == [github.id] && writer.external == [reminder])
        guard case .created = result.outcomes[reminder.id] else { Issue.record("Missing receipt"); return }
    }

    @Test func undoPreparationOnlyIncludesUnchangedOpenLocalTasks() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, reminder, github, jira])
        let result = try await run(batch)
        var item = try #require(writer.local.first?.first)
        let id = item.id
        #expect(result.localUndoCandidates(current: [id: item], loads: [id: .high]) == [id])
        #expect(result.localUndoCandidates(current: [id: item], loads: [:]).isEmpty)
        item.version = "2"
        #expect(result.localUndoCandidates(current: [id: item], loads: [id: .high]).isEmpty)
        item.version = "1"
        item.isCompleted = true
        #expect(result.localUndoCandidates(current: [id: item], loads: [id: .high]).isEmpty)
    }

    @Test func anotherWindowCheckpointingDuringPreflightPreventsDispatch() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [github])
        let existing = TaskBatchRecord(batch: batch, outcomes: [github.id: .unconfirmed])
        writer.onValidate = { try journal.save(existing) }
        await #expect(throws: TaskBatchError.self) { try await run(batch) }
        #expect(writer.external.isEmpty)
        #expect(try journal.load(batch.id) == existing)
    }

    @Test func anUnrecognizedOrMissingReceiptCannotBeRecreatedByRestoration() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [reminder])
        let rows = BatchLocalRows()
        #expect(throws: TaskBatchError.missingRecord) {
            try service.restore(batch.id, journal: journal, local: rows)
        }
        try journal.save(TaskBatchRecord(batch: batch, outcomes: [reminder.id: .undone]))
        #expect(throws: TaskBatchError.mismatchedRecord) {
            try service.restore(batch.id, journal: journal, local: rows)
        }
        #expect(writer.external.isEmpty && rows.removed.isEmpty)
    }

    @Test func restartRecognizesLocalCommitWithoutRepeatingIt() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, github])
        let rows = BatchLocalRows()
        journal.failAt = 2
        await #expect(throws: TaskBatchError.self) { try await run(batch) }
        let relaunched = ConfirmedTaskBatchService()
        let unresolved = try relaunched.restore(batch.id, journal: journal, local: rows)
        #expect(unresolved.outcomes[local.id] == .unconfirmed)
        await #expect(throws: TaskBatchError.unsafeRetry) { try await run(batch, .resume([local.id])) }
        rows.stored = [local.id]
        let restored = try relaunched.restore(batch.id, journal: journal, local: rows)
        let item = try #require(writer.local.first?.first)
        #expect(restored.outcomes[local.id] == .created(id: item.id, version: "1"))
        #expect(restored.pendingIDs == [github.id] && writer.external.isEmpty)
        _ = try await relaunched.run(batch, request: .resume([github.id]), journal: journal, writer: writer, calendar: calendar)
        #expect(writer.local.count == 1 && writer.external == [github])
    }

    @Test func stalePreviewOrFailedIntentCannotRemoveAnything() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, reminder])
        let original = try await run(batch)
        let rows = BatchLocalRows()
        rows.stored = [local.id, reminder.id]
        let preview = try service.previewUndo(batch.id, journal: journal, local: rows)
        #expect(preview.steps == [local] && rows.removed.isEmpty)
        journal.failAt = journal.saves + 1
        #expect(throws: TestTaskBatchJournal.Failure.storage) {
            try service.undoConfirmed(preview, journal: journal, local: rows)
        }
        rows.ineligible = [local.id]
        #expect(throws: TaskBatchError.staleUndo) {
            try service.undoConfirmed(preview, journal: journal, local: rows)
        }
        #expect(try journal.load(batch.id) == original)
        #expect(rows.removed.isEmpty)
    }

    @Test func lostUndoReceiptRecoversWithoutReplayingDeletionOrExternalWork() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local, jira, github])
        let rows = BatchLocalRows()
        rows.stored = [local.id]
        writer.replies[jira.id] = .notCreated(.unavailable)
        let original = try await run(batch)
        let preview = try service.previewUndo(batch.id, journal: journal, local: rows)
        journal.failAt = journal.saves + 2
        #expect(throws: TaskBatchError.self) { try service.undoConfirmed(preview, journal: journal, local: rows) }
        let relaunched = ConfirmedTaskBatchService()
        let final = try relaunched.restore(batch.id, journal: journal, local: rows)
        #expect(final.outcomes[local.id] == .undone && final.undoInProgress.isEmpty)
        #expect(final.outcomes[github.id] == original.outcomes[github.id])
        #expect(final.retryableIDs.isEmpty)
        #expect(throws: TaskBatchError.staleUndo) { try relaunched.undoConfirmed(preview, journal: journal, local: rows) }
        await #expect(throws: TaskBatchError.unsafeRetry) { try await run(batch, .resume([jira.id])) }
        #expect(rows.removed == [[local.id]] && writer.external == [jira, github])
    }

    @Test func interruptedUndoWithAllRowsStillPresentRequiresNewConfirmation() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [local])
        let original = try await run(batch)
        var interrupted = original
        interrupted.undoInProgress = [local.id]
        try journal.save(interrupted)
        let rows = BatchLocalRows()
        rows.stored = [local.id]
        let relaunched = ConfirmedTaskBatchService()
        #expect(try relaunched.restore(batch.id, journal: journal, local: rows) == original)
        #expect(rows.removed.isEmpty && rows.stored == [local.id])
    }

    @Test func onlyAnExplicitMatchingReceiptResolvesAnUnknownExternalWrite() async throws {
        let batch = ConfirmedTaskBatch(id: UUID(), steps: [github, jira])
        writer.replies = [github.id: .unconfirmed, jira.id: .jiraCreated(key: "APP-43")]
        _ = try await run(batch)
        var issue = TaskItem(id: TaskID(source: .github, rawValue: "node"), title: github.title, notes: nil,
                             due: nil, priority: nil, estimateMinutes: nil, isCompleted: false,
                             container: TaskContainer(id: "other/demo", name: "Other", colorHex: nil),
                             url: nil, version: "7", editableFields: [])
        #expect(throws: TaskBatchError.invalidMatch) {
            try service.confirmMatch(issue, stepID: github.id, in: batch.id, journal: journal)
        }
        issue.container = TaskContainer(id: "team/demo", name: "Demo", colorHex: nil)
        let matched = try service.confirmMatch(issue, stepID: github.id, in: batch.id, journal: journal)
        #expect(matched.outcomes[github.id] == .created(id: issue.id, version: "7", warnings: [.fieldsNotConfirmed]))
        #expect(matched.outcomes[jira.id] == .jiraCreated(key: "APP-43"))
        #expect(matched.retryableIDs.isEmpty && writer.external == [github, jira])
    }
}
