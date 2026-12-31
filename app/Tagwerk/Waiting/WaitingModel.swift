import Foundation
import Observation
import TagwerkCore

/// The actions on waiting marks and the requests the screens react to (the sheet "Warte auf …", the question after "Antwort
/// erhalten", the date picker of "Nachfassen verschieben"). Every action takes a snapshot first and shows the central capsule with
/// "Rückgängig". A mark is never written to a source; the only write is "Erledigt" after an answer, which runs through
/// `TaskListModel.complete` like any completion.
@MainActor
@Observable
final class WaitingModel {
    /// A request to show the sheet: one task (with its mark when it has one) or a selection.
    struct SheetRequest: Identifiable {
        let id = UUID()
        let tasks: [TaskItem]
        /// Recurring tasks of a selection that were left out.
        let skippedRecurring: Int
        let existing: WaitingMarkValue?
    }

    struct MoveDateRequest: Identifiable {
        let id = UUID()
        let task: TaskItem
        let existingDay: PlanDay?
        let initialDay: PlanDay
    }

    /// Where the question after "Antwort erhalten" hangs: on the row of the task list, or on the root view for every other place.
    enum AnswerSurface { case taskList, other }

    struct AnswerPrompt: Equatable {
        let task: TaskItem
        let surface: AnswerSurface
    }

    /// What happens to the task after the answer came.
    enum NextStep { case planToday, planTomorrow, unplanned, complete }

    /// The sheet "Warte auf …".
    var sheet: SheetRequest?
    /// The question "Wie geht es weiter?".
    var answerPrompt: AnswerPrompt?
    /// "Datum wählen …" of "Nachfassen verschieben": the date picker is shown for this task.
    var moveDateRequest: MoveDateRequest?

    @ObservationIgnored let store: WaitingStore
    @ObservationIgnored let taskList: TaskListModel
    @ObservationIgnored let planning: PlanningModel
    @ObservationIgnored let undo: UndoCenter
    /// The preselected distance of the follow-up day in days (0 = none); read each time the sheet opens.
    @ObservationIgnored let defaultDays: () -> Int

    init(store: WaitingStore, taskList: TaskListModel, planning: PlanningModel, undo: UndoCenter, defaultDays: @escaping () -> Int) {
        self.store = store
        self.taskList = taskList
        self.planning = planning
        self.undo = undo
        self.defaultDays = defaultDays
    }

    // MARK: Reading

    /// Repeating tasks cannot wait (WA11a): a reminder with a repeat rule, and a local series.
    func isRecurring(_ item: TaskItem) -> Bool {
        item.recurrence != nil || planning.recurringTaskIDs.contains(item.id)
    }

    func canWait(_ item: TaskItem) -> Bool {
        WaitingRule.canWait(isCompleted: item.isCompleted, isRecurring: isRecurring(item))
    }

    /// "Erledigt" writes to the source, so it is not offered while the source is only a read-only cache.
    func canComplete(_ item: TaskItem) -> Bool {
        taskList.sourceStates[item.id.source]?.isOffline != true
    }

    // MARK: Requests

    /// Opens the sheet for one task: new, or with the values of its mark.
    func requestSheet(for item: TaskItem) {
        guard canWait(item) else { return }
        sheet = SheetRequest(tasks: [item], skippedRecurring: 0, existing: store.mark(for: item.id))
    }

    /// Opens one sheet for a selection; recurring and completed tasks are left out and counted.
    func requestSheet(forAll ids: [TaskID]) {
        let chosen = taskList.items.filter { ids.contains($0.id) }
        let eligible = chosen.filter(canWait)
        guard !eligible.isEmpty else { return }
        sheet = SheetRequest(tasks: eligible, skippedRecurring: chosen.count - eligible.count, existing: eligible.count == 1 ? store.mark(for: eligible[0].id) : nil)
    }

    func requestSheet(forID id: TaskID) {
        guard let item = taskList.items.first(where: { $0.id == id }) else { return }
        requestSheet(for: item)
    }

    func makeSheetModel(for request: SheetRequest) -> WaitingSheetModel {
        let entry = WaitingSheetModel(tasks: request.tasks, skippedRecurring: request.skippedRecurring, existing: request.existing,
                          defaultDays: defaultDays(), today: planning.today, calendar: planning.calendar,
                          plannedDayOf: { [planning] in planning.plannedDay(of: $0) },
                          blockCountOf: { [planning] in planning.futureBlockCount(for: $0) })
        if entry.isGitHubFollowUp, let item = request.tasks.first {
            entry.personName = taskList.blockerPeople(for: item)
        }
        return entry
    }

    func askAnswer(_ item: TaskItem, surface: AnswerSurface) {
        answerPrompt = AnswerPrompt(task: item, surface: surface)
    }

    func askMoveDate(_ item: TaskItem) {
        guard let mark = store.mark(for: item.id) else { return }
        let today = planning.today
        let initialDay = if let day = mark.followUp, day > today {
            day
        } else {
            today.adding(days: 1, calendar: planning.calendar)
        }
        moveDateRequest = MoveDateRequest(task: item, existingDay: mark.followUp, initialDay: initialDay)
    }

    // MARK: Actions

    func confirmMoveDate(_ request: MoveDateRequest, to day: PlanDay) async {
        guard moveDateRequest?.id == request.id else { return }
        moveDateRequest = nil
        // Confirming the original follow-up day leaves any deadline offset in place.
        guard day != request.existingDay else { return }
        let item = taskList.items.first { $0.id == request.task.id } ?? request.task
        await moveFollowUp(item, to: day)
    }

    /// Sets (or changes) the mark of the tasks. Tasks that rest afterwards lose their planned day from today on, and on request their
    /// future time blocks. "Rückgängig" brings the earlier marks and the planned days back; deleted blocks do not return.
    func save(_ draft: WaitingDraft, for tasks: [TaskItem], deleteFutureBlocks: Bool) async {
        sheet = nil
        let eligible = tasks.filter(canWait)
        guard !eligible.isEmpty else { return }
        if eligible.count == 1, let task = eligible.first, task.id.source.isRemote,
           task.blockerLogins != nil, store.mark(for: task.id)?.isGitHubFollowUp != false {
            store.set(draft, for: task, isGitHubFollowUp: true)
            return
        }
        var previous: [WaitingMarkValue] = []
        var created: [TaskID] = []
        for task in eligible {
            if let old = store.mark(for: task.id) { previous.append(old) } else { created.append(task.id) }
            var value = draft
            if eligible.count > 1, let lead = draft.leadDays {
                value.followUp = WaitingDefaultFollowUp.date(days: lead, due: task.due, since: planning.today, calendar: planning.calendar)
            }
            store.set(value, for: task)
        }
        let resting = eligible.filter { taskList.waitingState(of: $0) == .dormant }.map(\.id)
        var removedDays: [TaskID: PlanDay] = [:]
        if !resting.isEmpty { removedDays = await planning.releaseForWaiting(resting, deleteFutureBlocks: deleteFutureBlocks) }
        let title = eligible.count == 1 ? eligible[0].title : String(localized: "\(eligible.count) Aufgaben")
        let hint: LocalizedStringResource = created.count == eligible.count
            ? "Entfernt den Vermerk wieder" : "Stellt den vorherigen Vermerk wieder her"
        show(caption: "Wartet", title: title, hint: hint) { [self] in
            for old in previous { store.restore(old) }
            for id in created { store.remove(id) }
            await planning.restorePlannedDays(removedDays.mapValues { Optional($0) })
        }
    }

    /// The editor's mark, applied after its save. Nothing happens while the editor is open (the mark is a draft there), for a task that
    /// left the lists (handed over) or a completed one. Unchanged marks stay untouched; switching the mark off ends it like
    /// "Zurück in den Ablauf".
    func applyEditorResult(_ entry: WaitingSheetModel, isOn: Bool, task: TaskItem, isListed: Bool) async {
        guard isListed, !task.isCompleted, canWait(task) else { return }
        if isOn {
            let draft = entry.draft
            if let existing = entry.existing,
               WaitingDraft(personName: existing.personName, friendID: existing.friendID, note: existing.note,
                            followUp: existing.followUp, leadDays: existing.leadDays.flatMap { $0 > 0 ? $0 : nil }) == draft {
                // The user can request block deletion or change the deadline without editing the mark.
                if let original = entry.tasks.first, entry.rests(withDue: task.due),
                   entry.deletesBlocks || !entry.rests(withDue: original.due) {
                    _ = await planning.releaseForWaiting([task.id], deleteFutureBlocks: entry.deletesBlocks)
                }
                return
            }
            if entry.isGitHubFollowUp {
                guard let current = taskList.items.first(where: { $0.id == task.id }), current.blockerLogins != nil,
                      store.mark(for: current.id)?.isGitHubFollowUp != false else { return }
                store.set(draft, for: current, isGitHubFollowUp: true)
                return
            }
            await save(draft, for: [task], deleteFutureBlocks: entry.deletesBlocks)
        } else if entry.existing != nil {
            await backToFlow(task)
        }
    }

    /// Keep a relative choice attached to the deadline across future source updates.
    func moveFollowUp(_ item: TaskItem, beforeDue days: Int) async {
        guard let due = item.due, days > 0 else { return }
        let date = WaitingDefaultFollowUp.date(days: days, due: due, since: planning.today, calendar: planning.calendar)
        await moveFollowUp(item, to: date, leadDays: days)
    }

    /// "Nachfassen verschieben": a new follow-up day (`nil` = none). A task that rests afterwards loses its planned day from today on.
    func moveFollowUp(_ item: TaskItem, to day: PlanDay?, leadDays: Int? = nil) async {
        guard let old = store.mark(for: item.id) else { return }
        store.setFollowUp(day, for: item.id, leadDays: leadDays)
        var removed: [TaskID: PlanDay] = [:]
        if !old.isGitHubFollowUp && WaitingRule.state(followUp: day, due: item.due, today: planning.today) == .dormant {
            removed = await planning.releaseForWaiting([item.id], deleteFutureBlocks: false)
        }
        let caption: LocalizedStringResource
        if let day {
            let text = WaitingText.dayText(day, calendar: planning.calendar)
            caption = LocalizedStringResource("Nachfassen \(text)")
        } else {
            caption = "Ohne Nachfassdatum"
        }
        show(caption: caption, title: item.title, hint: "Stellt das alte Datum wieder her") { [self] in
            store.restore(old)
            await planning.restorePlannedDays(removed.mapValues { Optional($0) })
        }
    }

    /// "Nachfassen verschieben" by a number of days from today.
    func moveFollowUp(_ item: TaskItem, inDays days: Int) async {
        await moveFollowUp(item, to: planning.today.adding(days: days, calendar: planning.calendar))
    }

    /// "Zurück in den Ablauf": the mark ends at once, without a question.
    func backToFlow(_ item: TaskItem) async {
        if store.mark(for: item.id)?.isGitHubFollowUp == true {
            await moveFollowUp(item, to: nil)
            return
        }
        guard let removed = store.remove(item.id) else { return }
        show(caption: "Zurück im Ablauf", title: item.title, hint: "Stellt den Vermerk wieder her") { [self] in
            store.restore(removed)
        }
    }

    /// "Antwort erhalten" and the answer to "Wie geht es weiter?": the mark ends; the task is planned or completed.
    func answered(_ item: TaskItem, next: NextStep) async {
        answerPrompt = nil
        switch next {
        case .complete:
            // The completion hook takes the mark along and brings it back with "Rückgängig" of the completion capsule.
            guard canComplete(item) else { return }
            await taskList.complete(item.id)
        case .unplanned:
            await backToFlow(item)
        case .planToday, .planTomorrow:
            guard let removed = store.mark(for: item.id) else { return }
            if removed.isGitHubFollowUp { store.setFollowUp(nil, for: item.id) }
            else { store.remove(item.id) }
            let previousDay = planning.plannedDay(of: item.id)
            let day = next == .planToday ? planning.today : planning.planDay(for: .tomorrow)
            await planning.plan([item.id], to: day)
            show(caption: "Zurück im Ablauf", title: item.title, hint: "Stellt den Vermerk wieder her") { [self] in
                store.restore(removed)
                await planning.restorePlannedDays([item.id: previousDay])
            }
        }
    }

    /// "Vermerk entfernen" on the hint row of a task that is gone.
    func removeDetached(_ mark: WaitingMarkValue) {
        guard let id = mark.taskID, let removed = store.remove(id) else { return }
        show(caption: "Vermerk entfernt", title: removed.title, hint: "Stellt den Vermerk wieder her") { [self] in
            store.restore(removed)
        }
    }

    // MARK: Capsule

    /// One capsule at a time: a newer notice replaces the older one (`UndoCenter.show`).
    private func show(caption: LocalizedStringResource, title: String, hint: LocalizedStringResource,
                      undoAction: @escaping @MainActor () async -> Void) {
        var notice = UndoCenter.Notice(title: title, action: { Task { await undoAction() } })
        notice.caption = caption
        notice.symbol = "hourglass"
        notice.actionHint = hint
        undo.show(notice)
    }
}
