import Foundation
import GitHubKit
import TagwerkCore
import Testing
@testable import Tagwerk

struct MeetingFollowUpPlanTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let local = ConfirmedTaskBatch.Step(id: UUID(), target: .local, title: "Budget")
    private let github = ConfirmedTaskBatch.Step(id: UUID(), target: .github(login: "demo", repository: "team/demo", projectIDs: []),
                                                 title: "Review", notes: "Public detail", sourceAccountID: "node-1")
    private let jira = ConfirmedTaskBatch.Step(id: UUID(), target: .jira(accountID: "user", projectID: "cloud:project:1", issueTypeID: "2"),
                                               title: "Update")
    private let reminder = ConfirmedTaskBatch.Step(id: UUID(), target: .reminders(listID: "list"), title: "Call",
                                                   sourceAccountID: "source-1")

    @Test func receiptSeparatesCalendarsSeriesAndOriginalDatesDespiteIdenticalDisplayedStarts() {
        func key(_ id: String, _ external: String?, _ calendar: String = "office") -> String {
            let event = CalendarEvent(id: id, externalID: external, calendarID: calendar, title: "Test",
                                      start: .distantPast, end: .distantFuture, isAllDay: false, url: nil, isBusy: true, version: "1")
            return MeetingFollowUpIdentity.key(event)
        }
        let original = key("series|100", "stable")
        #expect(key("exception#office|100", "stable") == original)
        #expect(key("series|101", "stable") != original)
        #expect(key("series|100", "stable", "other") != original)
        #expect(key("series|100", "different") != original)
        #expect(key("series#office|100", nil) == key("series|100", ""))
        #expect(key("stable|100", nil) != original)
        #expect(key("single", "stable") == "6:officesingle")
        #expect(key("single", "stable") != key("another", "stable"))
    }

    @Test func namesakeChoicesIncludeTheirCircleAndExcludeAmbiguousOrPrivateLabels() {
        typealias Person = MeetingFollowUpContacts.Person
        let first = Person(id: UUID(), name: "Jo Winter", circle: "Friends", paused: false)
        let second = Person(id: UUID(), name: "Jo Winter", circle: "Close friends", paused: false)
        let contacts = MeetingFollowUpContacts([
            first, second, Person(id: UUID(), name: "Jo Winter", circle: "Friends", paused: true),
            Person(id: UUID(), name: "jo＠example.invalid", circle: "Friends", paused: false)
        ])
        #expect(!contacts.hasAmbiguity && contacts.choices.map(\.id) == [first.id, second.id])
        #expect(contacts.label(for: first.id) == "Jo Winter · Friends")
        #expect(contacts.label(for: second.id) == "Jo Winter · Close friends")
        let duplicate = Person(id: UUID(), name: "JO  WINTER", circle: "Friends", paused: false)
        let ambiguous = MeetingFollowUpContacts([first, second, duplicate])
        #expect(ambiguous.hasAmbiguity && ambiguous.choices.map(\.id) == [second.id])
        #expect(ambiguous.label(for: first.id) == nil)
        #expect(MeetingFollowUpContacts([first, first]).choices.isEmpty)
    }

    @Test func dueDateRequiresEverySelectedGitHubProjectToSupportIt() throws {
        let due = ProjectField(id: "date", name: GitHubMapping.dueField, options: [:])
        let catalog = GitHubCatalog(repositories: ["team/demo"], projects: [
            ProjectInfo(id: "A", number: 1, title: "A", fields: [due]),
            ProjectInfo(id: "B", number: 2, title: "B", fields: []),
            ProjectInfo(id: "C", number: 3, title: "C", fields: [due], canWrite: false)
        ], fetchedAt: .now)
        for projects in [[], ["A"], ["B"], ["A", "B"], ["C"], ["missing"]] {
            var step = ConfirmedTaskBatch.Step(id: UUID(), target: .github(login: "demo", repository: "team/demo", projectIDs: projects),
                                               title: "Review", sourceAccountID: "node-1")
            var plan = MeetingFollowUpPlan()
            plan.steps = [step]
            if projects == ["B"] {
                #expect(try plan.prepared(calendar: calendar, gitHubCatalog: catalog)?.batch.steps == [step])
            }
            step.due = DueDate(year: 2027, month: 3, day: 1)
            plan.steps = [step]
            if projects == ["A"] {
                #expect(try plan.prepared(calendar: calendar, gitHubCatalog: catalog)?.batch.steps == [step])
            } else {
                #expect(throws: TaskBatchError.invalidStep(step.id)) {
                    try plan.prepared(calendar: calendar, gitHubCatalog: catalog)
                }
            }
        }
    }

    @Test func pureDecisionsNeedNoJournalAndBlankFormsCannotCommit() throws {
        var plan = MeetingFollowUpPlan()
        plan.local.decisions = "   \n "
        #expect(throws: TaskBatchError.invalidSelection) { try plan.prepared(calendar: calendar) }
        plan.local.decisions = "Keep the current process"
        #expect(try plan.prepared(calendar: calendar) == nil)
    }

    @Test func projectionContainsNoDecisionsContactOrWaitingDetails() throws {
        var plan = MeetingFollowUpPlan()
        plan.local.decisions = "Internal decision"
        plan.local.friendID = UUID()
        plan.local.waiting[local.id] = .init(person: "Private name", day: PlanDay(year: 2027, month: 1, day: 4))
        plan.steps = [github, local, jira, reminder]
        let record = try #require(try plan.prepared(calendar: calendar))
        #expect(record.isConsistent && record.batch.steps == plan.steps)
        #expect(record.pendingIDs == Set(plan.steps.map(\.id)))
        let encoded = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        #expect(!encoded.contains("Internal decision") && !encoded.contains("Private name"))
        #expect(!encoded.contains(try #require(plan.local.friendID).uuidString))
        #expect(github.draft.notes == "Public detail")
        #expect(try plan.prepared(calendar: calendar) == record)
    }

    @Test func invalidMarkersAddressesAndMissingIdentitiesFailClosed() throws {
        var plan = MeetingFollowUpPlan()
        plan.steps = [github, github]
        #expect(throws: TaskBatchError.invalidSelection) { try plan.prepared(calendar: calendar) }
        plan.steps = [github]
        plan.local.waiting[github.id] = .init(person: "Jo", day: PlanDay(year: 2027, month: 3, day: 1))
        #expect(throws: TaskBatchError.invalidSelection) { try plan.prepared(calendar: calendar) }
        plan.local.waiting = [:]
        for var step in [github, reminder] {
            step.sourceAccountID = nil
            plan.steps = [step]
            #expect(throws: TaskBatchError.invalidStep(step.id)) { try plan.prepared(calendar: calendar) }
        }
        #expect(!MeetingFollowUpPlan.hasAddress("Ask @demo for a review"))
        #expect(MeetingFollowUpPlan.hasAddress("Jo <a＠example.invalid>"))
        plan.steps = [.init(id: UUID(), target: .local, title: "Check", notes: "a@example.invalid")]
        #expect(throws: TaskBatchError.invalidSelection) { try plan.prepared(calendar: calendar) }
    }

    @Test func localRetryIsIndivisibleAndExternalApprovalIsPerStep() throws {
        var plan = MeetingFollowUpPlan()
        let other = ConfirmedTaskBatch.Step(id: UUID(), target: .local, title: "Second")
        plan.steps = [local, other, github, jira, reminder]
        var record = try #require(try plan.prepared(calendar: calendar))
        record.outcomes[local.id] = .notCreated(.localSave)
        let first = MeetingFollowUpProgress(completed: false, record: record)
        #expect(first.localSelection == [local.id, other.id])
        #expect(!first.maySend(github))
        record.outcomes[other.id] = .unconfirmed
        #expect(MeetingFollowUpProgress(completed: false, record: record).localSelection.isEmpty)
        #expect(!MeetingFollowUpProgress(completed: true, record: record).maySend(github))
        for step in [local, other] {
            let reservation = TaskBatchRecord.Reservation(id: UUID(), date: .now)
            record.reservations[step.id] = reservation
            record.outcomes[step.id] = .created(id: reservation.taskID, version: "1")
        }
        record.outcomes[github.id] = .unconfirmed
        record.outcomes[jira.id] = .jiraCreated(key: "APP-1")
        record.outcomes[reminder.id] = .notCreated(.rejected)
        #expect(record.isConsistent)
        let next = MeetingFollowUpProgress(completed: true, record: record)
        #expect(next.localSelection.isEmpty && next.maySend(reminder))
        #expect(!next.maySend(github) && !next.maySend(jira) && !next.maySend(local))
        #expect(next.needsMatch(github) && next.needsMatch(jira) && !next.needsMatch(reminder))
        var changed = reminder
        changed.sourceAccountID = "different"
        #expect(!next.maySend(changed))
    }

    @Test func manualMatchChecksDestinationKeyAndExistingReceipts() throws {
        var plan = MeetingFollowUpPlan()
        plan.steps = [jira, github]
        var record = try #require(try plan.prepared(calendar: calendar))
        record.outcomes[jira.id] = .jiraCreated(key: "APP-1")
        record.outcomes[github.id] = .unconfirmed
        func item(_ step: ConfirmedTaskBatch.Step, _ key: String, container: String) -> TaskItem {
            TaskItem(id: TaskID(source: step.target.source, rawValue: key), title: step.title, notes: nil,
                     due: nil, priority: nil, estimateMinutes: nil, isCompleted: false,
                     container: TaskContainer(id: container, name: "Test", colorHex: nil),
                     url: URL(string: "https://example.invalid/" + key), version: "1", editableFields: [])
        }
        let issue = item(jira, "APP-1", container: "cloud:project:1")
        let wrong = item(jira, "APP-2", container: "cloud:project:1")
        let result = item(github, "1", container: "team/demo")
        let items = [issue, wrong, result, item(github, "2", container: "other/demo")]
        let pending = MeetingFollowUpProgress(completed: true, record: record)
        #expect(pending.candidates(for: jira, in: items) == [issue])
        #expect(pending.candidates(for: github, in: items) == [result])
        record.outcomes[github.id] = .created(id: result.id, version: "1")
        let matched = MeetingFollowUpProgress(completed: true, record: record)
        #expect(!matched.maySend(github) && matched.candidates(for: github, in: items).isEmpty)
    }
}
