import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct TaskEditorModelTests {
    let item = makeTask("Login-Fehler beheben", source: .reminders, version: "1")
    let provider: FakeTaskProvider

    init() {
        provider = FakeTaskProvider(source: .reminders, tasks: [item])
    }

    @Test func inboxCloseRequiresAnExplicitSaveAndSendsOnlyTheSelectedReason() async {
        var issue = makeTask("Example", source: .github, version: "7")
        issue.due = DueDate(year: 2027, month: 1, day: 1)
        let github = FakeTaskProvider(source: .github, tasks: [issue])
        let model = TaskEditorModel(item: issue, provider: github, inboxIntent: .close(.notPlanned))
        #expect(model.hasChanges && model.draft.isCompleted)
        #expect(github.appliedEdits.isEmpty)
        #expect(await model.save())
        let edit = github.appliedEdits.first?.edit
        #expect(github.appliedEdits.count == 1)
        #expect(edit?.isCompleted == .set(true))
        #expect(edit?.gitHubCloseReason == .notPlanned)
        #expect(edit?.due == .unchanged)
        #expect(github.appliedEdits.first?.expectedVersion == "7")
        issue.canToggleCompletion = false
        let readOnly = TaskEditorModel(item: issue, provider: github, inboxIntent: .close(.completed))
        #expect(!readOnly.hasChanges)
    }

    @Test func confirmedChipsAdvanceOnlyTheLabelBaselineAndPreserveLocalEdits() {
        var open = makeTask("Title", source: .github, version: "1")
        open.labels = ["A"]
        let model = TaskEditorModel(item: open, provider: FakeTaskProvider(source: .github, tasks: [open]))
        model.draft.notes = "Pending"
        var confirmed = open
        confirmed.labels = ["B", "C"]
        confirmed.version = "3"
        model.updateIssueLabels(from: confirmed)
        #expect(model.original.labels == ["B", "C"])
        #expect(model.draft.labels == ["B", "C"])
        #expect(model.draft.notes == "Pending")
        #expect(model.original.version == "3")
        #expect(model.conflict == nil)
        #expect(TaskEdit.diff(from: model.original, to: model.draft).labels.isUnchanged)
        confirmed.labels = []
        confirmed.title = "Changed elsewhere"
        confirmed.version = "4"
        model.updateIssueLabels(from: confirmed)
        #expect(model.draft.labels == [])
        #expect(model.draft.notes == "Pending")
        #expect(model.original.version == "3")
        #expect(model.conflict == confirmed)
        #expect(model.refreshed == confirmed)
    }

    @Test func save_unchangedDraft_doesNotCallProvider() async {
        let model = TaskEditorModel(item: item, provider: provider)
        #expect(await model.save())
        #expect(provider.appliedEdits.isEmpty)
    }

    @Test func completedTaskOutsideTheListCanBeReopenedInTheEditor() async {
        var done = makeTask("Erledigte Aufgabe", source: .reminders, version: "5")
        done.isCompleted = true
        provider.tasks.append(done)
        let model = TaskEditorModel(item: done, provider: provider)
        model.draft.isCompleted = false
        #expect(await model.save())
        #expect(model.saved?.isCompleted == false)
        #expect(provider.appliedEdits.last?.edit.isCompleted == .set(false))
        #expect(provider.appliedEdits.last?.expectedVersion == "5")
    }

    @Test func save_changedTitle_sendsOnlyTitle() async {
        let model = TaskEditorModel(item: item, provider: provider)
        model.draft.title = "Neu"
        #expect(await model.save())

        var expected = TaskEdit()
        expected.title = .set("Neu")
        #expect(provider.appliedEdits.first?.edit == expected)
        #expect(provider.appliedEdits.first?.expectedVersion == "1")
        #expect(model.saved?.title == "Neu")
    }

    @Test func save_conflict_setsConflictAndKeepsDraft() async {
        var external = item
        external.title = "Extern"
        external.version = "2"
        provider.conflictOnNextApply = external
        let model = TaskEditorModel(item: item, provider: provider)
        model.draft.priority = .p1

        #expect(await model.save() == false)
        #expect(model.conflict?.title == "Extern")
        #expect(model.draft.priority == .p1)
        #expect(model.saved == nil)
    }

    @Test func reloadFromSource_replacesDraftAndClearsConflict() async {
        var external = item
        external.title = "Extern"
        external.version = "2"
        provider.conflictOnNextApply = external
        let model = TaskEditorModel(item: item, provider: provider)
        model.draft.priority = .p1
        _ = await model.save()

        await model.reloadFromSource()

        #expect(model.conflict == nil)
        #expect(model.draft.title == "Extern")
        #expect(model.draft.priority == nil)
        #expect(model.original.version == "2")
    }

    @Test func saveAnyway_sendsOwnChangesWithNilVersion() async {
        var external = item
        external.title = "Extern"
        external.version = "2"
        provider.conflictOnNextApply = external
        let model = TaskEditorModel(item: item, provider: provider)
        model.draft.priority = .p1
        _ = await model.save()

        #expect(await model.saveAnyway())

        var expected = TaskEdit()
        expected.priority = .set(.p1)
        let last = provider.appliedEdits.last
        #expect(last?.edit == expected)
        #expect(last?.expectedVersion == nil)
        #expect(model.saved?.title == "Extern")
        #expect(model.saved?.priority == .p1)
    }

    @Test func save_failure_setsErrorMessage() async {
        provider.applyError = .failed("Netzwerkfehler")
        let model = TaskEditorModel(item: item, provider: provider)
        model.draft.title = "Neu"
        #expect(await model.save() == false)
        #expect(model.errorMessage == "Netzwerkfehler")
    }

    @Test func isVisible_hidesFieldsNotEditable() {
        let model = TaskEditorModel(item: item, provider: provider)
        #expect(model.isVisible(.title))
        #expect(model.isVisible(.priority))
        #expect(!model.isVisible(.estimate))
        #expect(!model.isVisible(.container))
    }

    @Test func editor_multiProject_defaultsToAllProjects() async {
        var multi = item
        multi.subContainers = [TaskContainer(id: "PVT_1", name: "App", colorHex: nil), TaskContainer(id: "PVT_2", name: "Studium", colorHex: nil)]
        provider.tasks = [multi]
        let model = TaskEditorModel(item: multi, provider: provider)
        #expect(model.targetProjects == ["PVT_1", "PVT_2"])
        model.draft.priority = .p1
        _ = await model.save()
        #expect(provider.appliedEdits.last?.edit.targetSubContainerIDs == nil)
    }

    @Test func editor_multiProject_restrictedTarget_isSent() async {
        var multi = item
        multi.subContainers = [TaskContainer(id: "PVT_1", name: "App", colorHex: nil), TaskContainer(id: "PVT_2", name: "Studium", colorHex: nil)]
        provider.tasks = [multi]
        let model = TaskEditorModel(item: multi, provider: provider)
        model.targetProjects = ["PVT_2"]
        model.draft.priority = .p1
        _ = await model.save()
        #expect(provider.appliedEdits.last?.edit.targetSubContainerIDs == ["PVT_2"])
    }

    @Test func editor_commentRequiresExplicitDiscardWithoutBecomingATaskEdit() async {
        let issue = makeTask("Issue", source: .github)
        let source = FakeTaskProvider(source: .github, tasks: [issue])
        var posted: [String] = []
        let model = TaskEditorModel(item: issue, provider: source, addComment: { _, text, _ in
            posted.append(text)
            return nil
        })
        model.comment = " \n\t "
        await model.postComment()
        #expect(!model.hasUnsentComment)
        #expect(await model.save())

        model.comment = "  Entwurf\n"
        #expect(model.hasUnsentComment && !model.hasChanges)
        #expect(await model.save() == false)
        model.draft.title = "Neu"
        #expect(await model.save() == false)
        #expect(source.appliedEdits.isEmpty)
        #expect(model.comment == "  Entwurf\n")

        #expect(await model.save(discardingComment: true))
        #expect(source.appliedEdits.count == 1)
        #expect(model.saved?.title == "Neu")
        #expect(!model.hasUnsentComment && !model.commentSent)
        #expect(posted.isEmpty)
    }

    @Test func editor_conflictRequiresFreshConsentAndReloadKeepsComment() async {
        let issue = makeTask("Issue", source: .github)
        let source = FakeTaskProvider(source: .github, tasks: [issue])
        var current = issue
        current.version = "2"
        current.title = "Extern"
        source.conflictOnNextApply = current
        let model = TaskEditorModel(item: issue, provider: source, addComment: { _, _, _ in
            Issue.record("Conflict resolution must not post a comment")
            return nil
        })
        model.draft.title = "Neu"
        model.comment = "Entwurf"
        #expect(await model.save(discardingComment: true) == false)
        #expect(model.conflict == current && model.comment == "Entwurf")
        #expect(await model.saveAnyway() == false)
        #expect(source.appliedEdits.count == 1)
        source.applyError = .failed("Offline")
        #expect(await model.saveAnyway(discardingComment: true) == false)
        #expect(model.hasUnsentComment && model.draft.title == "Neu")
        await model.reloadFromSource()
        #expect(model.draft.title == "Extern")
        #expect(model.comment == "Entwurf" && model.hasUnsentComment)
    }

    @Test func editor_failedCommentRetainsTextAndReportsLocally() async {
        let issue = makeTask("Issue", source: .github)
        let source = FakeTaskProvider(source: .github, tasks: [issue])
        var attempts = 0
        let model = TaskEditorModel(item: issue, provider: source, addComment: { _, _, _ in
            attempts += 1
            throw TaskWriteError.accessDenied
        })
        model.comment = "Entwurf"
        await model.postComment()
        #expect(model.comment == "Entwurf" && model.hasUnsentComment)
        #expect(model.commentError != nil && !model.commentSent)
        #expect(model.errorMessage == nil)
        #expect(await model.save() == false)
        #expect(attempts == 1)
        model.comment = "Neu"
        #expect(model.commentError == nil)
    }

    @Test func editor_postInProgressPreventsSavingOrSendingTwice() async {
        let issue = makeTask("Issue", source: .github)
        let source = FakeTaskProvider(source: .github, tasks: [issue])
        let gate = Gate()
        var attempts = 0
        let model = TaskEditorModel(item: issue, provider: source, addComment: { _, _, _ in
            attempts += 1
            if attempts == 1 { await gate.wait() }
            return nil
        })
        model.comment = "Erste Fassung"
        let posting = Task { await model.postComment() }
        await gate.waitUntilEntered()
        #expect(model.isPostingComment)
        #expect(await model.save(discardingComment: true) == false)
        await model.postComment()
        model.comment = "Zweite Fassung"
        gate.open()
        await posting.value
        #expect(attempts == 1)
        #expect(model.comment == "Zweite Fassung" && model.hasUnsentComment)
        #expect(!model.commentSent)
    }

    @Test func editor_postComment_callsProvider() async {
        var posted: [(TaskID, String, String)] = []
        let model = TaskEditorModel(item: item, provider: provider, addComment: { posted.append(($0, $1, $2)); return nil })
        model.comment = "  Erledigt bis Freitag  "
        await model.postComment()
        #expect(model.commentSent)
        #expect(posted.count == 1)
        #expect(posted.first?.1 == "Erledigt bis Freitag")
        #expect(posted.first?.2 == "1")
        #expect(model.comment.isEmpty)
        #expect(!model.hasUnsentComment)
        #expect(await model.save())
        #expect(model.canComment)
        #expect(model.refreshed == nil)
    }

    @Test func editor_postComment_adoptsNewVersionForNextSave() async {
        var fresh = item
        fresh.version = "after-comment"
        let model = TaskEditorModel(item: item, provider: provider, addComment: { _, _, _ in fresh })
        model.comment = "Notiz"
        await model.postComment()
        #expect(model.refreshed?.version == "after-comment")
        model.draft.title = "Neu"
        _ = await model.save()
        #expect(provider.appliedEdits.last?.expectedVersion == "after-comment")
    }

    @Test func editor_withoutCommentSupport_cannotComment() {
        #expect(!TaskEditorModel(item: item, provider: provider).canComment)
    }

    @Test func supportsDueTime_falseForGitHub() {
        let issue = makeTask("#1", source: .github)
        #expect(!TaskEditorModel(item: issue, provider: FakeTaskProvider(source: .github, tasks: [issue])).supportsDueTime)
        #expect(TaskEditorModel(item: item, provider: provider).supportsDueTime)
    }

    @Test func priorityChoices_remindersOfferFourLevels() {
        #expect(TaskEditorModel(item: item, provider: provider).priorityChoices == [.p1, .p2, .p3, .p4])
        let local = makeTask("Lokal", source: .local)
        #expect(TaskEditorModel(item: local, provider: FakeTaskProvider(source: .local, tasks: [local])).priorityChoices
                == [nil, .p1, .p2, .p3, .p4, .p5])
    }

    @Test func save_afterComment_clearsRefreshedSoListGetsSavedItem() async {
        var fresh = item
        fresh.version = "after-comment"
        let model = TaskEditorModel(item: item, provider: provider, addComment: { _, _, _ in fresh })
        model.comment = "Notiz"
        await model.postComment()
        model.draft.title = "Neu"
        #expect(await model.save())
        #expect(model.refreshed == nil)
        #expect(model.saved?.title == "Neu")
    }
}

@MainActor
struct TaskEditorRecurrenceTests {
    let due = DueDate(year: 2026, month: 11, day: 19)
    var weekly: Recurrence { Recurrence(rule: .weekly(interval: 1, weekdays: [5]), start: PlanDay(due), end: nil, count: nil) }

    private func reminder(recurrence: Recurrence?, due: DueDate?) -> TaskItem {
        var item = makeTask("Wochenbericht", source: .reminders, due: due)
        item.editableFields.insert(.recurrence)
        item.recurrence = recurrence
        return item
    }

    @Test func save_writesRecurrence() async {
        let item = reminder(recurrence: nil, due: due)
        let provider = FakeTaskProvider(source: .reminders, tasks: [item])
        let model = TaskEditorModel(item: item, provider: provider)
        model.setRecurrence(weekly, fallbackDue: PlanDay(due))
        #expect(await model.save())
        #expect(provider.appliedEdits.first?.edit.recurrence == .set(weekly))
        #expect(provider.appliedEdits.first?.edit.due == .unchanged)
    }

    @Test func dueOff_clearsRecurrence() async {
        let item = reminder(recurrence: weekly, due: due)
        let provider = FakeTaskProvider(source: .reminders, tasks: [item])
        let model = TaskEditorModel(item: item, provider: provider)
        model.setHasDue(false, today: PlanDay(due))
        #expect(model.draft.recurrence == nil)
        #expect(model.removesRecurrenceWithDue)
        #expect(await model.save())
        #expect(provider.appliedEdits.first?.edit.recurrence == .set(nil))
        #expect(provider.appliedEdits.first?.edit.due == .set(nil))
    }

    @Test func chooseRule_withoutDue_turnsDueOn() {
        let item = reminder(recurrence: nil, due: nil)
        let model = TaskEditorModel(item: item, provider: FakeTaskProvider(source: .reminders, tasks: [item]))
        model.setRecurrence(weekly, fallbackDue: PlanDay(due))
        #expect(model.draft.due == due)
        #expect(model.draft.due?.hasTime == false)
    }

    @Test func dueChange_keepsUnsupportedRuleUnchanged() async {
        let unsupported = Recurrence(rule: .unsupported, start: PlanDay(due), end: nil, count: nil)
        let item = reminder(recurrence: unsupported, due: due)
        let provider = FakeTaskProvider(source: .reminders, tasks: [item])
        let model = TaskEditorModel(item: item, provider: provider)
        model.draft.due = DueDate(year: 2026, month: 11, day: 26)
        #expect(await model.save())
        #expect(provider.appliedEdits.first?.edit.recurrence == .unchanged)
    }

    /// Local tasks repeat in stage 2: the row is shown and the rule is stored in Tagwerk.
    @Test func local_showsRowAndSavesRecurrence() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let provider = LocalTaskProvider(context: container.mainContext, calendar: testCalendar(), now: testNow)
        let created = try await provider.create(TaskDraft(title: "Lesen", due: due))
        let model = TaskEditorModel(item: created, provider: provider)
        #expect(model.showsRecurrenceRow)
        model.setRecurrence(weekly, fallbackDue: PlanDay(due))
        #expect(await model.save())
        #expect(try await provider.task(id: created.id)?.recurrence == weekly)
        _ = container
    }

    @Test func github_hidesRecurrence() {
        let issue = makeTask("Login", source: .github)
        let model = TaskEditorModel(item: issue, provider: FakeTaskProvider(source: .github, tasks: [issue]))
        #expect(!model.isVisible(.recurrence))
        #expect(model.showsRecurrenceRow == false)
        let item = reminder(recurrence: nil, due: due)
        #expect(TaskEditorModel(item: item, provider: FakeTaskProvider(source: .reminders, tasks: [item])).showsRecurrenceRow)
    }

    /// The rule to check against planned blocks: only a changed, non-empty rule, starting at the draft's due date.
    @Test func changedRecurrence_followsDraftDue() {
        let item = reminder(recurrence: weekly, due: due)
        let model = TaskEditorModel(item: item, provider: FakeTaskProvider(source: .reminders, tasks: [item]))
        #expect(model.changedRecurrence == nil)
        model.draft.due = DueDate(year: 2026, month: 11, day: 23)
        #expect(model.changedRecurrence == nil)
        let mondays = Recurrence(rule: .weekly(interval: 1, weekdays: [2]), start: PlanDay(due), end: nil, count: nil)
        model.setRecurrence(mondays, fallbackDue: PlanDay(due))
        #expect(model.changedRecurrence?.rule == mondays.rule)
        #expect(model.changedRecurrence?.start == PlanDay(year: 2026, month: 11, day: 23))
        model.setRecurrence(nil, fallbackDue: PlanDay(due))
        #expect(model.changedRecurrence == nil)
    }

    @Test func saveQuestion_noneWithoutEffortOrBlocks() {
        #expect(TaskEditorModel.saveQuestion(effortChanged: false, blocksOffSeries: []) == nil)
    }

    @Test func saveQuestion_blocksOnly() {
        let block = makeBlock()
        #expect(TaskEditorModel.saveQuestion(effortChanged: false, blocksOffSeries: [block]) == .keepBlocks([block]))
    }

    /// Effort and blocks never become two dialogs: the effort question names the blocks too.
    @Test func saveQuestion_effortAndBlocks_isOneStep() {
        let block = makeBlock()
        #expect(TaskEditorModel.saveQuestion(effortChanged: true, blocksOffSeries: [block]) == .effortReach(blocksOffSeries: [block]))
        #expect(TaskEditorModel.saveQuestion(effortChanged: true, blocksOffSeries: []) == .effortReach(blocksOffSeries: []))
    }

    private func makeBlock() -> CalendarEvent {
        let start = testCalendar().date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 9))!
        return CalendarEvent(id: "b1", externalID: nil, calendarID: "plan", title: "Block", start: start,
                             end: start.addingTimeInterval(3600), isAllDay: false, url: nil, isBusy: true, version: "1")
    }
}


@MainActor
struct TaskEditorAssigneeTests {
    let issue: TaskItem
    let provider: FakeTaskProvider

    init() {
        var issue = makeTask("Login", source: .github, version: "1")
        issue.assignees = ["octo", "lea-m"]
        issue.url = URL(string: "https://github.com/beispiel/app/issues/151")
        self.issue = issue
        provider = FakeTaskProvider(source: .github, tasks: [issue])
        provider.viewerLogin = "octo"
    }

    private func makeModel(_ item: TaskItem? = nil, viewerLogin: String? = "octo") -> TaskEditorModel {
        TaskEditorModel(item: item ?? issue, provider: provider, viewerLogin: viewerLogin)
    }

    @Test func assignees_addPerson_sendsOnlyTheDifference() async {
        let model = makeModel()
        model.draft.assignees = ["octo", "lea-m", "sam"]
        #expect(model.requestedAssignees == ["sam"])
        #expect(await model.save())
        #expect(provider.appliedEdits.last?.edit.assignees == .set(AssigneeChange(add: ["sam"], remove: [])))
        #expect(model.savedIsListed)
    }

    @Test func assignees_unchanged_hasNoChanges() {
        let model = makeModel()
        model.draft.assignees = ["lea-m", "Octo"]
        #expect(!model.hasChanges)
        #expect(model.requestedAssignees.isEmpty)
        #expect(model.savedIsListed)
    }

    @Test func handsOver_onlyWhenAssignmentRemovesTheIssueFromTheList() {
        let released = makeModel()
        released.draft.assignees = []
        #expect(!released.handsOver)

        var jira = makeTask("Ticket", source: .jira)
        jira.assignees = ["octo"]
        let jiraEditor = TaskEditorModel(item: jira, provider: FakeTaskProvider(source: .jira, tasks: [jira]), viewerLogin: "octo")
        jiraEditor.draft.assignees = []
        #expect(jiraEditor.handsOver)

        var free = issue
        free.assignees = []
        let delegated = makeModel(free)
        delegated.draft.assignees = ["lea-m"]
        #expect(delegated.handsOver)

        let leaving = makeModel()
        leaving.draft.assignees = ["lea-m"]
        #expect(leaving.handsOver)

        let staying = makeModel()
        staying.draft.assignees = ["octo"]
        #expect(!staying.handsOver)

        var foreign = issue
        foreign.assignees = ["lea-m"]
        let notMine = makeModel(foreign)
        notMine.draft.assignees = []
        #expect(!notMine.handsOver)

        let unknown = makeModel(viewerLogin: nil)
        unknown.draft.assignees = ["lea-m"]
        #expect(!unknown.handsOver)
    }

    @Test func saveQuestion_handOverWins() {
        #expect(TaskEditorModel.saveQuestion(effortChanged: false, blocksOffSeries: [], handOverFutureBlocks: 2)
            == .handOver(futureBlocks: 2))
        #expect(TaskEditorModel.saveQuestion(effortChanged: true, blocksOffSeries: [], handOverFutureBlocks: 0)
            == .handOver(futureBlocks: 0))
        #expect(TaskEditorModel.saveQuestion(effortChanged: false, blocksOffSeries: [], handOverFutureBlocks: nil) == nil)
        #expect(TaskEditorModel.saveQuestion(effortChanged: true, blocksOffSeries: []) == .effortReach(blocksOffSeries: []))
    }

    @Test func handOverMessage_cases() {
        #expect(TaskEditorModel.handOverMessage(number: 151, futureBlocks: 0)
            == "#151 verschwindet aus Aufgaben und Planung.")
        #expect(TaskEditorModel.handOverMessage(number: 151, futureBlocks: 2)
            == "#151 verschwindet aus Aufgaben und Planung. 2 geplante Zeitblöcke werden gelöscht.")
        #expect(TaskEditorModel.handOverMessage(number: 151, futureBlocks: 1)
            .hasSuffix("1 geplanter Zeitblock wird gelöscht."))
        #expect(TaskEditorModel.handOverMessage(number: nil, futureBlocks: 0)
            == "Das Issue verschwindet aus Aufgaben und Planung.")
        #expect(TaskEditorModel.handOverMessage(number: nil, futureBlocks: 0, leavesUnassigned: true)
            .hasSuffix("Das Issue ist dann niemandem zugewiesen."))
    }

    @Test func assigneeCandidates_keepAssignedPeopleWhoAreNoLongerAssignable() {
        let model = makeModel()
        #expect(model.assigneeCandidates(assignable: ["octo", "sam"]) == ["octo", "lea-m", "sam"])
        #expect(model.assigneeCandidates(assignable: nil) == ["octo", "lea-m"])
    }

    @Test func setAssignees_keepsCandidateOrder() {
        let model = makeModel()
        model.setAssignees(["sam", "octo"], candidates: ["octo", "lea-m", "sam"])
        #expect(model.draft.assignees == ["octo", "sam"])
        #expect(model.hasChanges)
    }

    @Test func saveAnyway_afterConflict_writesDifferenceAgainstOpeningState() async {
        var external = issue
        external.assignees = ["octo", "lea-m", "new"]
        external.version = "2"
        provider.conflictOnNextApply = external
        let model = makeModel()
        model.draft.assignees = ["octo", "lea-m", "sam"]

        #expect(await model.save() == false)
        #expect(model.conflictChanges.map(\.field) == ["Zugewiesen"])
        #expect(await model.saveAnyway())

        let second = provider.appliedEdits.last
        #expect(provider.appliedEdits.count == 2)
        #expect(second?.expectedVersion == nil)
        #expect(second?.edit.assignees == .set(AssigneeChange(add: ["sam"], remove: [])))
        // The person added on GitHub meanwhile stays.
        #expect(model.saved?.assignees == ["octo", "lea-m", "new", "sam"])
    }

    @Test func handOver_skipsPlanningEdit() async {
        let model = makeModel()
        model.draft.assignees = ["lea-m"]
        #expect(model.handsOver)
        #expect(await model.save())
        #expect(model.saved?.assignees == ["lea-m"])
        #expect(model.savedIsListed == false)
    }
}


@MainActor
struct TaskEditorStatusTests {
    let provider: FakeTaskProvider
    let issue: TaskItem

    init() {
        var issue = makeTask("Login", source: .github, version: "1")
        issue.assignees = ["octo"]
        issue.editableFields.insert(.status)
        issue.subContainers = [TaskContainer(id: "PVT_1", name: "App", colorHex: nil), TaskContainer(id: "PVT_2", name: "Studium", colorHex: nil)]
        issue.statuses = [
            SubContainerStatus(subContainerID: "PVT_1", subContainerName: "App", current: "Ready",
                               options: ["Backlog", "Ready", "In progress", "Done"], isWritable: true),
            SubContainerStatus(subContainerID: "PVT_2", subContainerName: "Studium", current: "Todo",
                               options: ["Todo", "Doing", "Done"], isWritable: true),
        ]
        self.issue = issue
        provider = FakeTaskProvider(source: .github, tasks: [issue])
        provider.viewerLogin = "octo"
    }

    private func makeModel() -> TaskEditorModel {
        TaskEditorModel(item: issue, provider: provider, viewerLogin: "octo")
    }

    @Test func deniedIssueTransitionStillAllowsIndependentBoardMoves() {
        var limited = issue
        limited.canToggleCompletion = false
        let model = TaskEditorModel(item: limited, provider: provider,
                                    inboxIntent: .projectStatus(project: "PVT_1", option: "Done"))
        model.setStatus("Done", in: "PVT_2")
        #expect(model.draft.statuses.map(\.current) == ["Done", "Todo"])
        model.setStatus("Doing", in: "PVT_2")
        #expect(model.draft.statuses.map(\.current) == ["Done", "Doing"])
        limited.isCompleted = true
        #expect(!limited.allowsGitHubStatus("Backlog", in: "PVT_1"))
        #expect(!TaskEditorModel(item: limited, provider: provider, inboxIntent: .reopen).hasChanges)
        #expect(provider.appliedEdits.isEmpty)
    }

    @Test func reopenAndClaimAreDraftsAndPreserveOtherPeople() {
        var closed = issue
        closed.isCompleted = true
        closed.gitHubCloseReason = .notPlanned
        let reopen = TaskEditorModel(item: closed, provider: provider, inboxIntent: .reopen)
        #expect(!reopen.draft.isCompleted && reopen.draft.gitHubCloseReason == nil)
        var assignable = issue
        assignable.editableFields.insert(.assignees)
        let claim = TaskEditorModel(item: assignable, provider: provider, viewerLogin: "sam", inboxIntent: .claim)
        #expect(claim.draft.assignees == ["octo", "sam"])
        #expect(provider.appliedEdits.isEmpty)
    }

    @Test func inboxProjectDoneChangesOnlyTheChosenPlacement() async {
        let model = TaskEditorModel(item: issue, provider: provider, inboxIntent: .projectStatus(project: "PVT_1", option: "Done"))
        #expect(!model.draft.isCompleted)
        #expect(model.draft.statuses.map(\.current) == ["Done", "Todo"])
        #expect(provider.appliedEdits.isEmpty)
        #expect(await model.save())
        let edit = provider.appliedEdits.first?.edit
        #expect(edit?.statusChanges == ["PVT_1": "Done"])
        #expect(edit?.isCompleted == .unchanged)
        #expect(edit?.gitHubCloseReason == nil)
    }

    @Test func setStatus_changesOnlyThatProject_andSavesAsStatusChange() async {
        let model = makeModel()
        model.setStatus("Doing", in: "PVT_2")
        #expect(model.hasChanges)
        #expect(await model.save())
        let edit = provider.appliedEdits.last?.edit
        #expect(edit?.statusChanges == ["PVT_2": "Doing"])
        #expect(edit?.isCompleted.isUnchanged == true)
        #expect(edit?.targetSubContainerIDs == nil)
    }

    @Test func setStatus_ignoresTheProjectTargetPicker() async {
        let model = makeModel()
        model.targetProjects = ["PVT_1"]
        model.setStatus("Doing", in: "PVT_2")
        #expect(await model.save())
        #expect(provider.appliedEdits.last?.edit.statusChanges == ["PVT_2": "Doing"])
    }

    @Test func setStatus_unknownStageOrReadOnlyProject_isIgnored() {
        var item = issue
        item.statuses[1] = SubContainerStatus(subContainerID: "PVT_2", subContainerName: "Studium", current: "Todo",
                                              options: ["Todo", "Done"], isWritable: false)
        let model = TaskEditorModel(item: item, provider: provider, viewerLogin: "octo")
        model.setStatus("Blocked", in: "PVT_1")
        model.setStatus("Done", in: "PVT_2")
        #expect(!model.hasChanges)
    }

    @Test func statusRows_hideProjectsWithoutAStatusField() {
        var item = issue
        item.statuses.append(SubContainerStatus(subContainerID: "PVT_3", subContainerName: "Ohne", current: nil, options: [], isWritable: true))
        let model = TaskEditorModel(item: item, provider: provider, viewerLogin: "octo")
        #expect(model.statusRows.map(\.subContainerID) == ["PVT_1", "PVT_2"])
    }

    @Test func done_inEveryProject_returnsTheCompletedIssue() async {
        let model = makeModel()
        model.setStatus("Done", in: "PVT_1")
        model.setStatus("Done", in: "PVT_2")
        #expect(await model.save())
        #expect(model.saved?.isCompleted == true)
    }

    @Test func statusOnlyEdit_isNotDroppedAsEmpty() async {
        let model = makeModel()
        model.setStatus("In progress", in: "PVT_1")
        #expect(await model.save())
        #expect(provider.appliedEdits.count == 1)
    }

    @Test func conflict_namesTheProject_whenSeveralProjectsExist() async {
        var external = issue
        external.version = "2"
        external.statuses[0].current = "Blocked"
        provider.conflictOnNextApply = external
        let model = makeModel()
        model.draft.title = "Mein Titel"
        #expect(!(await model.save()))
        let changes = model.conflictChanges
        #expect(changes.map(\.field) == ["Status · App"])
        #expect(changes.first?.before == "Ready" && changes.first?.after == "Blocked")
    }

    @Test func conflict_withMyOwnStatusChange_isAnOverlap() async {
        var external = issue
        external.version = "2"
        external.statuses[1].current = "Doing"
        provider.conflictOnNextApply = external
        let model = makeModel()
        model.setStatus("Done", in: "PVT_2")
        #expect(!(await model.save()))
        #expect(model.conflictChanges.first?.mine == "Done")
    }
}
