import Foundation
import GitHubKit
import Observation
import TagwerkCore

extension TaskItem {
    /// Match the implicit state changes in GitHubTaskProvider before offering a board move.
    func allowsGitHubStatus(_ option: String, in project: String) -> Bool {
        guard id.source == .github, editableFields.contains(.status),
              let row = statuses.first(where: { $0.subContainerID == project }),
              row.isWritable, row.options.contains(option) else { return false }
        if canToggleCompletion || row.current == option { return true }
        if isCompleted { return GitHubMapping.isDone(option) }
        return !GitHubMapping.isDone(option) || statuses.contains {
            $0.isWritable && $0.subContainerID != project && !GitHubMapping.isDone($0.current)
        }
    }
}

/// Edit state of one task with conflict protection (mockup 3).
@MainActor
@Observable
final class TaskEditorModel {
    var draft: TaskItem
    private(set) var jiraAction: JiraTransition?
    var jiraInputs: [String: String] = [:]
    private(set) var original: TaskItem
    /// Fresh state from the source after a version mismatch; drives the conflict banner.
    private(set) var conflict: TaskItem?
    private(set) var isSaving = false
    private(set) var errorMessage: String?
    /// Result of the last successful save, handed back to the list.
    private(set) var saved: TaskItem?
    /// The task was written but its reminders were not; the list needs the saved task although the sheet stays open.
    private(set) var reminderFailureAfterSave = false

    /// Projects that field changes apply to (GitHub issues in several projects); default: all.
    var targetProjects: Set<String>
    var comment = "" {
        didSet { commentError = nil; commentSent = false }
    }
    private(set) var commentError: String?
    private(set) var commentSent = false

    private let provider: any TaskProvider
    private let gitHubSession: UUID?
    /// Fresh state after the user's own comment; handed to the list when the sheet closes.
    private(set) var refreshed: TaskItem?
    private(set) var isPostingComment = false

    /// Posts a comment for (task, text, expected version); returns the fresh item when nothing else changed.
    typealias CommentAction = (TaskID, String, String) async throws -> TaskItem?
    private let addComment: CommentAction?

    /// GitHub login or Jira account identifier. Absent for other sources or while the identity is unknown
    /// (start from the offline cache). Without it, nobody is shown as "Ich" and no hand-over is asked.
    var viewerLogin: String?

    /// The reminders of the task (plan P4); set by the editor, `nil` where reminders are not offered. They are written
    /// after the task itself, so an Apple reminder has its due date when the alarms are added.
    var reminders: TaskReminderModel?

    private var pendingIntent: InboxEdit.Intent?

    init(item: TaskItem, provider: any TaskProvider, addComment: CommentAction? = nil, viewerLogin: String? = nil,
         inboxIntent: InboxEdit.Intent = .details) {
        self.draft = item
        self.original = item
        self.provider = provider
        self.gitHubSession = (provider as? GitHubTaskProvider)?.account
        self.addComment = addComment
        self.viewerLogin = viewerLogin
        self.targetProjects = Set(item.subContainers.map(\.id))
        if item.id.source == .jira {
            pendingIntent = inboxIntent
            return
        }
        if case .dueDate = inboxIntent, isVisible(.due) {
            setHasDue(true, today: PlanDay(date: .now, calendar: .tagwerk))
        }
        applyGitHubIntent(inboxIntent)
    }

    func applyGitHubIntent(_ intent: InboxEdit.Intent) {
        let item = draft
        guard item.id.source == .github, provider.offlineSince == nil else { return }
        switch intent {
        case .close(let reason) where item.canToggleCompletion && !item.isCompleted:
            draft.isCompleted = true
            draft.gitHubCloseReason = reason
        case .reopen where item.canToggleCompletion && item.isCompleted:
            draft.isCompleted = false
            draft.gitHubCloseReason = nil
        case .claim where isVisible(.assignees):
            if let viewerLogin, !AssigneeRules.contains(item.assignees, viewerLogin) {
                draft.assignees = (item.assignees ?? []) + [viewerLogin]
            }
        case .projectStatus(let project, let option):
            setStatus(option, in: project)
        default: break
        }
    }

    var canComment: Bool {
        guard addComment != nil, provider.offlineSince == nil else { return false }
        guard let jira = provider as? JiraTaskProvider else { return true }
        return jira.record(for: original.id)?.permissions?.contains("ADD_COMMENTS") == true
    }

    /// Keep a draft protected even if the source goes offline or revokes permission after typing.
    /// It is never a task edit and must never be included in a task write.
    var hasUnsentComment: Bool {
        addComment != nil && !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The search and offline snapshots may omit screen metadata. Only replace a pristine draft.
    func prepareJira() async {
        guard let jira = provider as? JiraTaskProvider, jira.offlineSince == nil else { return }
        do {
            guard let current = try await jira.task(id: original.id), !hasChanges, !isSaving,
                  !isPostingComment, conflict == nil, !Task.isCancelled else { return }
            defer { pendingIntent = nil }
            switch pendingIntent {
            case .dueDate, .jiraTransition:
                guard current.version == original.version, current.assignees == original.assignees,
                      !current.isCompleted else { throw TaskWriteError.conflict(current: current) }
            default: break
            }
            original = current
            draft = current
            targetProjects = Set(current.subContainers.map(\.id))
            switch pendingIntent {
            case .dueDate:
                guard isVisible(.due) else { throw TaskWriteError.accessDenied }
                setHasDue(true, today: PlanDay(date: .now, calendar: .tagwerk))
            case .jiraTransition(let id):
                guard let record = jira.record(for: current.id), record.permissions?.contains("TRANSITION_ISSUES") == true,
                      let action = record.transitions.first(where: { $0.id == id && $0.supportsEditor }) else {
                    throw TaskWriteError.accessDenied
                }
                chooseJiraAction(action)
            default: break
            }
        } catch {
            if !Task.isCancelled { errorMessage = TaskListModel.message(for: error, from: original.id.source) }
        }
    }

    /// Fields changed at the source since opening, for the conflict card.
    var conflictChanges: [ConflictChange] {
        conflict.map { ConflictChange.changes(original: original, draft: draft, current: $0) } ?? []
    }

    /// Reminders know four levels (!!!, !!, !, none), so they offer P1–P4 without "Keine".
    var priorityChoices: [Priority?] { Self.priorityChoices(for: original.id.source) }

    static func priorityChoices(for source: TaskSource) -> [Priority?] {
        source == .reminders ? [.p1, .p2, .p3, .p4] : [nil] + Priority.allCases.map { $0 }
    }

    /// GitHub's "Due date" field holds a date only.
    var supportsDueTime: Bool { !original.id.source.isRemote }

    func toggleLabel(_ label: RepositoryLabel, selected: Bool, session: UUID) async throws {
        guard let github = provider as? GitHubTaskProvider, !isSaving, !isPostingComment else {
            throw TaskWriteError.accessDenied
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let item = try await github.toggleLabel(label, on: original, selected: selected, session: session)
            updateIssueLabels(from: item)
        } catch IssueLabelError.unconfirmed(let current) {
            updateIssueLabels(from: current)
            throw IssueLabelError.unconfirmed(current: current)
        }
    }

    /// The confirmed chips are independent of unsaved text and project edits.
    /// Never advance the edit version past a concurrent change to another field.
    func updateIssueLabels(from current: TaskItem) {
        guard current.id == original.id, current.container.id == original.container.id else { return }
        original.labels = current.labels
        original.isEpic = current.isEpic
        draft.labels = current.labels
        draft.isEpic = current.isEpic
        refreshed = current
        guard TaskEdit.diff(from: original, to: current).isEmpty,
              original.statuses == current.statuses, original.subContainers == current.subContainers else {
            conflict = current
            return
        }
        original.version = current.version
        draft.version = current.version
    }

    func reloadDeletedLabel(_ label: RepositoryLabel) async throws {
        guard let fresh = try await provider.task(id: original.id), fresh.labels?.contains(label.name) != true else {
            throw TaskWriteError.notFound
        }
        updateIssueLabels(from: fresh)
    }

    func postComment() async {
        let text = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let addComment, canComment, !text.isEmpty, !isPostingComment, !isSaving else { return }
        let submitted = comment
        commentError = nil
        isPostingComment = true
        defer { isPostingComment = false }
        do {
            if let fresh = try await addComment(original.id, text, original.version) {
                // Only our own comment changed the issue: keep the user's edits, adopt the new version.
                original.version = fresh.version
                draft.version = fresh.version
                refreshed = fresh
            }
            if comment == submitted {
                comment = ""
                commentSent = true
            }
        } catch {
            commentError = TaskListModel.message(for: error, from: original.id.source)
        }
    }

    var hasChanges: Bool { jiraAction != nil || !TaskEdit.diff(from: original, to: draft).isEmpty }

    var jiraInputsComplete: Bool {
        guard let jiraAction else { return true }
        return (try? JiraRequiredField.encode(jiraInputs, for: jiraAction.controls)) != nil
    }

    func chooseJiraAction(_ step: JiraTransition?) {
        guard original.id.source == .jira, step?.supportsEditor != false else { return }
        if jiraAction != step { jiraInputs.removeAll() }
        jiraAction = step
        draft.statuses = original.statuses
        if let step, !draft.statuses.isEmpty { draft.statuses[0].current = step.label }
    }

    func isVisible(_ field: TaskField) -> Bool {
        original.editableFields.contains(field)
    }

    // MARK: Status per project (issue #154)

    /// Status rows of the draft (one per Project); the editor shows them only when `.status` is editable.
    var statusRows: [SubContainerStatus] { draft.statuses.filter { !$0.options.isEmpty } }

    /// Sets the stage of one Project in the draft. Always per project, independent of `targetProjects`.
    func setStatus(_ status: String, in subContainerID: String) {
        guard draft.allowsGitHubStatus(status, in: subContainerID), let index = draft.statuses.firstIndex(where: { $0.subContainerID == subContainerID }) else { return }
        draft.statuses[index].current = status
    }

    // MARK: Assignees (issue #136)

    /// GitHub lists unassigned issues. Jira lists issues assigned to the viewer.
    var handsOver: Bool {
        guard let viewerLogin else { return false }
        if original.id.source == .jira {
            return original.assignees?.contains(viewerLogin) == true && draft.assignees?.contains(viewerLogin) == false
        }
        guard let current = original.assignees, let updated = draft.assignees else { return false }
        return AssigneeRules.handsOver(from: current, to: updated, viewer: viewerLogin)
    }

    /// Logins this save adds; handed to the list for the comparison after writing.
    var requestedAssignees: [String] {
        guard case .set(let change) = TaskEdit.diff(from: original, to: draft).assignees else { return [] }
        return change.add
    }

    /// False when the saved item no longer belongs to the user's lists (handed over).
    var savedIsListed: Bool {
        saved.map { provider.isListed($0) } ?? true
    }

    /// People offered in the row: the assignable ones united with the currently assigned, the user first.
    /// Someone who is assigned but no longer assignable stays visible and can be removed. While the
    /// assignable people are unknown (`nil`), only the assigned ones are offered.
    func assigneeCandidates(assignable: [String]?) -> [String] {
        AssigneeSelection.sorted((assignable ?? []) + (original.assignees ?? []) + (draft.assignees ?? []), me: viewerLogin)
    }

    /// Takes the selection of the row into the draft, in the order of the row.
    func setAssignees(_ selection: Set<String>, candidates: [String]) {
        draft.assignees = candidates.filter(selection.contains)
    }

    /// Text of the question before the user gives an issue away.
    static func handOverMessage(number: Int?, futureBlocks: Int, leavesUnassigned: Bool = false) -> String {
        var parts = [number.map { String(localized: "#\($0) verschwindet aus Aufgaben und Planung.") }
            ?? String(localized: "Das Issue verschwindet aus Aufgaben und Planung.")]
        if futureBlocks > 0 { parts.append(String(localized: "\(futureBlocks) geplante Zeitblöcke werden gelöscht.")) }
        if leavesUnassigned { parts.append(String(localized: "Das Issue ist dann niemandem zugewiesen.")) }
        return parts.joined(separator: " ")
    }

    // MARK: Recurrence (plan 2026-11-18, stages 1 and 2)

    /// Only sources that can write a repetition (reminders, local tasks) show the row; GitHub issues show none.
    var showsRecurrenceRow: Bool { isVisible(.recurrence) }

    /// Sets the repetition from the recurrence page. A repetition needs a due date: without one, the due
    /// date becomes `fallbackDue` (the first occurrence), without time.
    func setRecurrence(_ recurrence: Recurrence?, fallbackDue: PlanDay) {
        draft.recurrence = recurrence
        if recurrence != nil, draft.due == nil {
            draft.due = DueDate(year: fallbackDue.year, month: fallbackDue.month, day: fallbackDue.day)
        }
    }

    /// "Fällig" on or off. Off also removes the repetition, because a repeating task needs a due date.
    func setHasDue(_ isOn: Bool, today: PlanDay) {
        if isOn {
            if draft.due == nil { draft.due = DueDate(year: today.year, month: today.month, day: today.day) }
        } else {
            draft.due = nil
            draft.recurrence = nil
        }
    }

    /// Turning "Fällig" off removed the task's repetition (shown as a hint under the toggle).
    var removesRecurrenceWithDue: Bool {
        original.recurrence != nil && draft.due == nil && draft.recurrence == nil
    }

    /// The new rule when this edit sets one (not when it removes the rule), starting at the draft's due date;
    /// planned blocks are checked against it before saving.
    var changedRecurrence: Recurrence? {
        guard case .set(var recurrence?) = TaskEdit.diff(from: original, to: draft).recurrence,
              let due = draft.due else { return nil }
        recurrence.start = PlanDay(due)
        return recurrence
    }

    /// What to ask before saving, as one step at most (risk table of the plan: never two dialogs).
    enum SaveQuestion: Equatable {
        /// The effort of a recurring reminder changed: "Nur am …" or "Für alle ab …". Blocks that end up on
        /// days without an occurrence are named in the same dialog; they stay in the calendar.
        case effortReach(blocksOffSeries: [CalendarEvent])
        /// The new rule leaves planned blocks on days without an occurrence; they stay in the calendar.
        case keepBlocks([CalendarEvent])
        /// The user removed themselves from an issue: it leaves tasks and planning, and its future
        /// time blocks (their number is named) are deleted.
        case handOver(futureBlocks: Int)
        /// The reminders of a repeating local task changed: "Nur diese" or "Alle folgenden".
        case remindersReach
    }

    /// `handOverFutureBlocks` is set when this save hands the issue over; that question comes first
    /// (it cannot coincide with the reminder cases, which only concern recurring reminders).
    static func saveQuestion(effortChanged: Bool, blocksOffSeries: [CalendarEvent],
                             handOverFutureBlocks: Int? = nil, remindersReach: Bool = false) -> SaveQuestion? {
        if let handOverFutureBlocks { return .handOver(futureBlocks: handOverFutureBlocks) }
        if effortChanged { return .effortReach(blocksOffSeries: blocksOffSeries) }
        if !blocksOffSeries.isEmpty { return .keepBlocks(blocksOffSeries) }
        return remindersReach ? .remindersReach : nil
    }

    /// Whether saving has to ask how far the reminders of a repeating local task reach.
    var asksReminderReach: Bool {
        reminders?.needsReachQuestion(due: draft.due, recurring: draft.recurrence != nil) == true
    }

    /// Saves the user's changes if the source is unchanged. Returns `true` when the sheet can close.
    func save(discardingComment: Bool = false) async -> Bool {
        await write(expectedVersion: original.version, discardingComment: discardingComment)
    }

    /// "Trotzdem sichern": writes only the user's own changes, ignoring the newer version.
    func saveAnyway(discardingComment: Bool = false) async -> Bool {
        let guarded = original.id.source == .jira || (original.id.source == .github && (original.isCompleted != draft.isCompleted || original.statuses != draft.statuses))
        return await write(expectedVersion: guarded ? conflict?.version ?? original.version : nil,
                           discardingComment: discardingComment)
    }

    /// "Neu laden": discards the user's changes and shows the current state of the source.
    func reloadFromSource() async {
        do {
            let current = try await provider.task(id: original.id) ?? conflict ?? original
            original = current
            draft = current
            targetProjects = Set(current.subContainers.map(\.id))
            jiraAction = nil
            jiraInputs.removeAll()
            conflict = nil
            errorMessage = nil
        } catch {
            errorMessage = TaskListModel.message(for: error, from: original.id.source)
        }
    }

    /// Writes the reminders after the task. The task stays saved when this fails: the editor shows the error and keeps the
    /// task as it is now, so a second try writes the reminders only.
    private func saveReminders() -> Bool {
        guard let reminders else { return true }
        do {
            try reminders.save(due: draft.due, recurring: draft.recurrence != nil)
            reminderFailureAfterSave = false
            return true
        } catch {
            reminderFailureAfterSave = saved != nil
            if let saved {
                original = saved
                if saved.id.source == .jira {
                    jiraAction = nil
                    jiraInputs.removeAll()
                    draft = saved
                } else { draft.version = saved.version }
            }
            errorMessage = String(localized: "Die Aufgabe ist gesichert, die Erinnerungen nicht: \(TaskListModel.message(for: error))")
            return false
        }
    }

    private func write(expectedVersion: String?, discardingComment: Bool) async -> Bool {
        guard !isSaving, !isPostingComment, !hasUnsentComment || discardingComment else { return false }
        // Consent lasts for one attempt. A conflict or failed write keeps the comment in the editor.
        guard await writeTask(expectedVersion: expectedVersion) else { return false }
        if discardingComment { comment = "" }
        return true
    }

    private func writeTask(expectedVersion: String?) async -> Bool {
        if let github = provider as? GitHubTaskProvider, github.account != gitHubSession || github.offlineSince != nil {
            errorMessage = TaskListModel.message(for: github.account != gitHubSession ? TaskWriteError.signedOut : TaskWriteError.offline)
            return false
        }
        var edit = TaskEdit.diff(from: original, to: draft)
        if let action = jiraAction, let row = original.statuses.first {
            edit.statusChanges[row.subContainerID] = action.label
            edit.transitionID = action.id
            edit.transitionFields = jiraInputs
        }
        guard !edit.isEmpty else { return saveReminders() }
        let allProjects = Set(original.subContainers.map(\.id))
        if !targetProjects.isEmpty, targetProjects != allProjects { edit.targetSubContainerIDs = targetProjects }
        isSaving = true
        defer { isSaving = false }
        do {
            saved = try await provider.apply(edit, to: original.id, expectedVersion: expectedVersion)
            refreshed = nil  // the saved item supersedes the state after the comment
            conflict = nil
            errorMessage = nil
            return saveReminders()
        } catch TaskWriteError.conflict(let current) {
            conflict = current
            return false
        } catch {
            errorMessage = TaskListModel.message(for: error, from: original.id.source)
            return false
        }
    }
}
