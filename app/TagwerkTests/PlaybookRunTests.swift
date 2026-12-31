import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct PlaybookRunTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let day = PlanDay(year: 2027, month: 1, day: 4)
    private let local = PlaybookStep(title: "Outline", offsetDays: -1, movesToPreviousWorkday: true,
                                     estimateMinutes: 45, load: .high, priority: .p2, checklist: ["One", "Two"], note: "Notes")
    private let reminder = PlaybookStep(title: "Call", source: .reminders)
    private let github = PlaybookStep(title: "Publish", offsetDays: 2, source: .github)
    private let jira = PlaybookStep(title: "Review", source: .jira)
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let journal = PlaybookTestJournal()

    private var destinations: [UUID: PlaybookDestination] {
        [reminder.id: PlaybookDestination(target: .reminders(listID: "work"), name: "Work", sourceAccountID: "source-A"),
         github.id: PlaybookDestination(target: .github(login: "viewer", repository: "team/demo", projectIDs: ["board"]),
                                        name: "Release", sourceAccountID: "viewer-A"),
         jira.id: PlaybookDestination(target: .jira(accountID: "viewer", projectID: "site:project:10", issueTypeID: "1"),
                                      name: "Team", sourceAccountID: nil)]
    }

    private func review(_ template: PlaybookTemplate, previous: Set<UUID> = []) throws -> PlaybookReview {
        try PlaybookReview(template: template, target: day, calendar: calendar, excluded: [],
                           destinations: destinations, previous: previous)
    }

    @Test func freezesOnlySelectedFieldsWithAdjustedDueDatesAndConcreteDestinations() throws {
        let skipped = PlaybookStep(title: "Private", source: .jira)
        let template = PlaybookTemplate(title: "Release", steps: [github, skipped, local, reminder, jira],
                                        holidays: [PlanDay(year: 2027, month: 1, day: 1)])
        let proposal = try PlaybookReview(template: template, target: day, calendar: calendar, excluded: [skipped.id],
                                          destinations: destinations, previous: [])
        let steps = proposal.batch.steps
        #expect(steps.map(\.id) == [github.id, local.id, reminder.id, jira.id])
        #expect(steps.map(\.sourceAccountID) == ["viewer-A", nil, "source-A", nil])
        #expect(proposal.external == [github.id, reminder.id, jira.id])
        #expect(steps[0].draft.containerID == "team/demo" && steps[0].draft.subContainerIDs == ["board"])
        #expect(steps[0].draft.due == DueDate(year: 2027, month: 1, day: 6))
        #expect(steps[1].draft.due == DueDate(year: 2026, month: 12, day: 31))
        #expect(steps[1].draft.notes == "Notes\n\n- [ ] One\n- [ ] Two")
        #expect(steps[1].load == .high && steps[1].priority == .p2 && steps[1].draft.estimateMinutes == 45)
        #expect(steps[2].draft.containerID == "work")
        #expect(steps[3].draft.containerID == "site:project:10" && steps[3].draft.issueTypeID == "1")
    }

    @Test func unresolvedExternalSourceCannotSilentlyBecomeLocalAndEmptySelectionIsRejected() throws {
        let template = PlaybookTemplate(title: "Release", steps: [github])
        #expect(throws: TaskBatchError.unavailable(github.id)) {
            try PlaybookReview(template: template, target: day, calendar: calendar, excluded: [], destinations: [:], previous: [])
        }
        #expect(throws: TaskBatchError.invalidSelection) {
            try PlaybookReview(template: template, target: day, calendar: calendar, excluded: [github.id],
                               destinations: destinations, previous: [])
        }
        var invalid = reminder
        invalid.priority = .p5
        #expect(throws: TaskBatchError.invalidStep(reminder.id)) {
            try review(PlaybookTemplate(title: "Release", steps: [invalid]))
        }
    }

    @Test func missingAccountCannotBeApprovedOrInferredWhenReopeningAnOlderReceipt() async throws {
        for row in [reminder, github] {
            let destination = try #require(destinations[row.id])
            let template = PlaybookTemplate(title: "Release", steps: [row])
            for identity: String? in [nil, "", "  "] {
                let choice = PlaybookDestination(target: destination.target, name: destination.name, sourceAccountID: identity)
                #expect(throws: TaskBatchError.invalidStep(row.id)) {
                    try PlaybookReview(template: template, target: day, calendar: calendar, excluded: [],
                                       destinations: [row.id: choice], previous: [])
                }
            }

            var step = try #require(try review(template).batch.steps.first)
            step.sourceAccountID = nil
            let batch = ConfirmedTaskBatch(id: UUID(), steps: [step])
            let journal = TestTaskBatchJournal()
            let writer = PlaybookTestWriter()
            let service = ConfirmedTaskBatchService()
            for outcome: TaskBatchRecord.Outcome in [.pending, .notCreated(.unavailable)] {
                try journal.save(TaskBatchRecord(batch: batch, outcomes: [step.id: outcome]))
                let saved = try #require(try journal.load(batch.id))
                #expect(saved.isConsistent && !saved.canContinuePlaybook(with: [step.id]))
                await #expect(throws: TaskBatchError.invalidStep(step.id)) {
                    try await service.run(saved.batch, request: .resume([step.id]), journal: journal,
                                          writer: writer, calendar: calendar)
                }
                #expect(try journal.load(batch.id) == saved)
            }
            #expect(writer.calls.isEmpty)
            let item = TaskItem(id: TaskID(source: row.source, rawValue: "existing"), title: row.title, notes: nil,
                                due: step.due, priority: step.priority, estimateMinutes: step.estimateMinutes, isCompleted: false,
                                container: TaskContainer(id: try #require(step.draft.containerID), name: "Team", colorHex: nil),
                                url: nil, version: "1", editableFields: [])
            let unknown = TaskBatchRecord(batch: batch, outcomes: [step.id: .unconfirmed])
            try journal.save(unknown)
            #expect(unknown.playbookMatches(for: step, among: [item]).isEmpty)
            #expect(throws: TaskBatchError.invalidMatch) {
                try service.confirmMatch(item, stepID: step.id, in: batch.id, journal: journal)
            }
            #expect(try journal.load(batch.id) == unknown)
        }
    }

    @Test func approvalRequiresEveryExternalReleaseAndSurvivesReopeningWithoutTaskContentInLinks() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let template = PlaybookTemplate(title: "Release", steps: [local, reminder, github, jira])
        let first = try review(template)
        let history = PlaybookHistory(directory: directory)
        #expect(throws: TaskBatchError.invalidSelection) {
            try history.confirm(first, released: [reminder.id, jira.id], at: Date(), journal: journal)
        }
        #expect(try history.runs().isEmpty && journal.records.isEmpty)
        let approved = try history.confirm(first, released: first.external, at: Date(), journal: journal)
        #expect(approved.pendingIDs == Set(template.steps.map(\.id)))
        #expect(try journal.load(first.id) == approved)
        let reopened = PlaybookHistory(directory: directory)
        #expect(try reopened.previous(templateID: template.id, target: day).map(\.id) == [first.id])
        #expect(try reopened.previous(templateID: UUID(), target: day).isEmpty)
        #expect(try reopened.previous(templateID: template.id, target: day.adding(days: 1, calendar: calendar)).isEmpty)
        let file = directory.appendingPathComponent(first.id.uuidString + ".run")
        let bytes = try Data(contentsOf: file)
        for text in ["Outline", "Notes", "Release", "team/demo", "viewer", "source-A", "viewer-A"] {
            #expect(bytes.range(of: Data(text.utf8)) == nil)
        }
        #expect(throws: TaskBatchError.mismatchedRecord) {
            try reopened.confirm(first, released: first.external, at: Date(), journal: journal)
        }
        #expect(throws: TaskBatchError.mismatchedRecord) {
            try reopened.confirm(review(template), released: first.external, at: Date(), journal: journal)
        }
        let next = try review(template, previous: [first.id])
        journal.records[first.id]?.outcomes[github.id] = .unconfirmed
        #expect(throws: TaskBatchError.unsafeRetry) {
            try reopened.confirm(next, released: next.external, at: Date(), journal: journal)
        }
        journal.records[first.id] = nil
        #expect(throws: TaskBatchError.unsafeRetry) {
            try reopened.confirm(next, released: next.external, at: Date(), journal: journal)
        }
        try Data([0]).write(to: file)
        #expect(throws: (any Error).self) { try reopened.runs() }
    }

    @Test func pendingApprovalRunsOnceAndOnlyTheRejectedStepCanBeRetried() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let proposal = try review(PlaybookTemplate(title: "Release", steps: [reminder, github, jira]))
        let history = PlaybookHistory(directory: directory)
        let saved = try history.confirm(proposal, released: proposal.external, at: Date(), journal: journal)
        let writer = PlaybookTestWriter()
        let service = ConfirmedTaskBatchService()
        let result = try await service.run(saved.batch, request: .resume(saved.pendingIDs), journal: journal,
                                           writer: writer, calendar: calendar)
        #expect(writer.calls == [reminder.id, github.id, jira.id])
        #expect(result.playbookCreatedCount == 1)
        #expect(result.canContinuePlaybook(with: [reminder.id]))
        #expect(!result.canContinuePlaybook(with: [github.id]))
        #expect(!result.canContinuePlaybook(with: [jira.id]))
        #expect(!result.canContinuePlaybook(with: []))
        let retry = try await service.run(saved.batch, request: .resume([reminder.id]), journal: journal,
                                          writer: writer, calendar: calendar)
        #expect(writer.calls == [reminder.id, github.id, jira.id, reminder.id])
        #expect(retry.playbookCreatedCount == 2)
        #expect(retry.retryableIDs.isEmpty && retry.pendingIDs.isEmpty)
        let reopened = try #require(try journal.load(saved.batch.id))
        #expect(reopened == retry)
        #expect(!reopened.canContinuePlaybook(with: [reminder.id]))
    }

    @Test func localGroupCannotBeSplitOrSkippedAndUndoDisablesContinuation() throws {
        let second = PlaybookStep(title: "Second")
        let batch = try review(PlaybookTemplate(title: "Release", steps: [local, second, github])).batch
        var record = TaskBatchRecord(batch: batch, outcomes: [local.id: .notCreated(.localSave),
                                                             second.id: .notCreated(.localSave), github.id: .pending])
        #expect(record.playbookLocalGroup == [local.id, second.id])
        #expect(!record.canContinuePlaybook(with: [github.id]))
        #expect(!record.canContinuePlaybook(with: [local.id]))
        #expect(record.canContinuePlaybook(with: [local.id, second.id]))
        #expect(record.canContinuePlaybook(with: [local.id, second.id, github.id]))
        record.outcomes[second.id] = .undone
        #expect(!record.canContinuePlaybook(with: [local.id, github.id]))
    }

    @Test func matchingPreservesAmbiguityAndExcludesOtherProjectsKeysAndExistingReceipts() throws {
        let other = PlaybookStep(title: github.title, source: .github)
        var choices = destinations
        choices[other.id] = choices[github.id]
        let template = PlaybookTemplate(title: "Release", steps: [github, jira, other])
        let batch = try PlaybookReview(template: template, target: day, calendar: calendar, excluded: [],
                                       destinations: choices, previous: []).batch
        var record = TaskBatchRecord(batch: batch, outcomes: [github.id: .unconfirmed, jira.id: .jiraCreated(key: "APP-7"),
                                                             other.id: .unconfirmed])
        func item(_ source: TaskSource, _ id: String, _ container: String, _ title: String) -> TaskItem {
            TaskItem(id: TaskID(source: source, rawValue: id), title: title, notes: nil, due: nil, priority: nil,
                     estimateMinutes: nil, isCompleted: false, container: TaskContainer(id: container, name: "Team", colorHex: nil),
                     url: URL(string: "https://example.invalid/" + id), version: "1", editableFields: [])
        }
        let first = item(.github, "1", "team/demo", "Publish")
        let second = item(.github, "2", "team/demo", "Publish")
        let ticket = item(.jira, "APP-7", "site:project:10", "Review")
        let items = [first, second, ticket, item(.github, "3", "team/other", "Publish"),
                     item(.jira, "APP-8", "site:project:10", "Review"), item(.github, "4", "team/demo", "Other")]
        #expect(record.playbookMatches(for: batch.steps[0], among: items) == [first, second])
        #expect(record.playbookMatches(for: batch.steps[1], among: items) == [ticket])
        record.outcomes[github.id] = .created(id: first.id, version: "1")
        #expect(record.playbookMatches(for: batch.steps[0], among: items).isEmpty)
        #expect(record.playbookMatches(for: batch.steps[2], among: items) == [second])
    }
}

@MainActor
private final class PlaybookTestJournal: TaskBatchJournal {
    var records: [UUID: TaskBatchRecord] = [:]
    func load(_ batchID: UUID) throws -> TaskBatchRecord? { records[batchID] }
    func save(_ record: TaskBatchRecord) throws { records[record.batch.id] = record }
}

@MainActor
private final class PlaybookTestWriter: TaskBatchWriter {
    var calls: [UUID] = []

    func validate(_ step: Step) async throws {}

    func createLocal(_ steps: [Step], reservations: [UUID: TaskBatchRecord.Reservation]) async throws -> [TaskItem] {
        throw TaskBatchError.invalidSelection
    }

    func createExternal(_ step: Step) async -> TaskBatchRecord.Outcome {
        calls.append(step.id)
        switch step.target {
        case .reminders where calls.count == 1: return .notCreated(.rejected)
        case .reminders: return .created(id: TaskID(source: .reminders, rawValue: "saved"), version: "1")
        case .github: return .unconfirmed
        case .jira: return .jiraCreated(key: "APP-7")
        case .local: return .unconfirmed
        }
    }
}
