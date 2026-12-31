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
    var failure: WaitingStore.Failure?

    private func report(_ error: Error) {
        failure = error as? WaitingStore.Failure ?? .write
    }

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
        openSheet([item], skipped: 0)
    }

    /// Opens one sheet for a selection; recurring and completed tasks are left out and counted.
    func requestSheet(forAll ids: [TaskID]) {
        let chosen = taskList.items.filter { ids.contains($0.id) }
        let eligible = chosen.filter(canWait)
        guard !eligible.isEmpty else { return }
        openSheet(eligible, skipped: chosen.count - eligible.count)
    }

    private func openSheet(_ tasks: [TaskItem], skipped: Int) {
        failure = nil
        do {
            let existing = tasks.count == 1 ? try store.readMark(for: tasks[0].id) : nil
            sheet = SheetRequest(tasks: tasks, skippedRecurring: skipped, existing: existing)
        } catch { report(error) }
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
        let mark: WaitingMarkValue
        do {
            guard let existing = try store.readMark(for: item.id) else { return }
            mark = existing
        } catch { return report(error) }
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
        if day != request.existingDay {
            let item = taskList.items.first { $0.id == request.task.id } ?? request.task
            guard await moveFollowUp(item, to: day) else { return }
        }
        if moveDateRequest?.id == request.id { moveDateRequest = nil }
    }

    /// Sets (or changes) the mark of the tasks. Tasks that rest afterwards lose their planned day from today on, and on request their
    /// future time blocks. "Rückgängig" brings the earlier marks and the planned days back; deleted blocks do not return.
    func save(_ draft: WaitingDraft, for tasks: [TaskItem], deleteFutureBlocks: Bool) async {
        failure = nil
        do {
            try await persist(draft, for: tasks, deleteFutureBlocks: deleteFutureBlocks, closesSheet: true)
        } catch { report(error) }
    }

    private func persist(_ draft: WaitingDraft, for tasks: [TaskItem], deleteFutureBlocks: Bool,
                         closesSheet: Bool = false, requiresRemoteFollowUp: Bool = false) async throws {
        let eligible = tasks.filter(canWait)
        guard !eligible.isEmpty else {
            if closesSheet { sheet = nil }
            return
        }
        let saved = try store.setMarks(for: eligible) { task, previous in
            let automatic = eligible.count == 1 && task.id.source.isRemote &&
                task.blockerLogins != nil && previous?.isGitHubFollowUp != false
            guard !requiresRemoteFollowUp || automatic else { throw WaitingStore.Failure.read }
            var value = draft
            if eligible.count > 1, let lead = draft.leadDays {
                value.followUp = WaitingDefaultFollowUp.date(days: lead, due: task.due, since: planning.today, calendar: planning.calendar)
            }
            return WaitingStore.Update(task: task, draft: value, isGitHubFollowUp: automatic)
        }
        if closesSheet { sheet = nil }
        guard saved.first?.written.isGitHubFollowUp != true else { return }
        var changes = zip(eligible, saved).map { task, mark in
            change(for: task.id, from: mark.previous, to: mark.written)
        }
        let resting = zip(eligible, saved).compactMap { task, mark in
            WaitingRule.state(of: mark.written.info, due: task.due, today: planning.today) == .dormant ? task.id : nil
        }
        if !resting.isEmpty {
            let removed = await planning.releaseForWaiting(resting, deleteFutureBlocks: deleteFutureBlocks)
            for index in changes.indices where removed[changes[index].id] != nil {
                changes[index].expectedDay = nil
            }
        }
        let title = eligible.count == 1 ? eligible[0].title : String(localized: "\(eligible.count) Aufgaben")
        let hint: LocalizedStringResource = changes.allSatisfy { $0.previousMark == nil }
            ? "Entfernt den Vermerk wieder" : "Stellt den vorherigen Vermerk wieder her"
        show(caption: "Wartet", title: title, hint: hint, changes: changes)
    }

    /// The editor's mark, applied after its save. Nothing happens while the editor is open (the mark is a draft there), for a task that
    /// left the lists (handed over) or a completed one. Unchanged marks stay untouched; switching the mark off ends it like
    /// "Zurück in den Ablauf".
    @discardableResult
    func applyEditorResult(_ entry: WaitingSheetModel, isOn: Bool, task: TaskItem, isListed: Bool) async -> WaitingStore.Failure? {
        do {
            try await persistEditor(entry, isOn: isOn, task: task, isListed: isListed)
            return nil
        } catch { return error as? WaitingStore.Failure ?? .write }
    }

    private func persistEditor(_ entry: WaitingSheetModel, isOn: Bool, task: TaskItem, isListed: Bool) async throws {
        guard isListed, !task.isCompleted, canWait(task) else { return }
        if isOn {
            let draft = entry.draft
            if let existing = entry.existing,
               WaitingDraft(personName: existing.personName, friendID: existing.friendID, note: existing.note,
                            followUp: existing.followUp, leadDays: existing.leadDays.flatMap { $0 > 0 ? $0 : nil }) == draft {
                // The user can request block deletion or change the deadline without editing the mark.
                if let original = entry.tasks.first, entry.rests(withDue: task.due),
                   entry.deletesBlocks || !entry.rests(withDue: original.due) {
                    guard let current = try store.readMark(for: task.id), !current.isGitHubFollowUp,
                          WaitingRule.state(of: current.info, due: task.due, today: planning.today) == .dormant else {
                        throw WaitingStore.Failure.read
                    }
                    _ = await planning.releaseForWaiting([task.id], deleteFutureBlocks: entry.deletesBlocks)
                }
                return
            }
            if entry.isGitHubFollowUp {
                guard let current = taskList.items.first(where: { $0.id == task.id }), current.blockerLogins != nil else { return }
                try await persist(draft, for: [current], deleteFutureBlocks: false, requiresRemoteFollowUp: true)
                return
            }
            try await persist(draft, for: [task], deleteFutureBlocks: entry.deletesBlocks)
        } else if entry.existing != nil {
            try await endWaiting(task)
        }
    }

    /// Keep a relative choice attached to the deadline across future source updates.
    func moveFollowUp(_ item: TaskItem, beforeDue days: Int) async {
        guard let due = item.due, days > 0 else { return }
        let date = WaitingDefaultFollowUp.date(days: days, due: due, since: planning.today, calendar: planning.calendar)
        await moveFollowUp(item, to: date, leadDays: days)
    }

    /// "Nachfassen verschieben": a new follow-up day (`nil` = none). A task that rests afterwards loses its planned day from today on.
    @discardableResult
    func moveFollowUp(_ item: TaskItem, to day: PlanDay?, leadDays: Int? = nil) async -> Bool {
        failure = nil
        do {
            try await persistFollowUp(item, to: day, leadDays: leadDays)
            return true
        } catch {
            report(error)
            return false
        }
    }

    private func persistFollowUp(_ item: TaskItem, to day: PlanDay?, leadDays: Int? = nil) async throws {
        guard let old = try store.readMark(for: item.id),
              let written = try store.changeFollowUp(day, for: item.id, leadDays: leadDays) else { return }
        var update = change(for: item.id, from: old, to: written)
        if !old.isGitHubFollowUp && WaitingRule.state(followUp: day, due: item.due, today: planning.today) == .dormant {
            let removed = await planning.releaseForWaiting([item.id], deleteFutureBlocks: false)
            if removed[item.id] != nil { update.expectedDay = nil }
        }
        let caption: LocalizedStringResource
        if let day {
            let text = WaitingText.dayText(day, calendar: planning.calendar)
            caption = LocalizedStringResource("Nachfassen \(text)")
        } else {
            caption = "Ohne Nachfassdatum"
        }
        show(caption: caption, title: item.title, hint: "Stellt das alte Datum wieder her", changes: [update])
    }

    /// "Nachfassen verschieben" by a number of days from today.
    func moveFollowUp(_ item: TaskItem, inDays days: Int) async {
        await moveFollowUp(item, to: planning.today.adding(days: days, calendar: planning.calendar))
    }

    /// "Zurück in den Ablauf": the mark ends at once, without a question.
    func backToFlow(_ item: TaskItem) async {
        do { try await endWaiting(item) } catch { report(error) }
    }

    private func endWaiting(_ item: TaskItem) async throws {
        if try store.readMark(for: item.id)?.isGitHubFollowUp == true {
            try await persistFollowUp(item, to: nil)
            return
        }
        guard let removed = try store.removeMark(item.id) else { return }
        show(caption: "Zurück im Ablauf", title: item.title, hint: "Stellt den Vermerk wieder her",
             changes: [change(for: item.id, from: removed, to: nil)])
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
            let day = next == .planToday ? planning.today : planning.planDay(for: .tomorrow)
            guard planning.canAssign(item.id, to: day) else { return }
            let removed: WaitingMarkValue
            let written: WaitingMarkValue?
            do {
                guard let old = try store.readMark(for: item.id) else { return }
                removed = old
                if old.isGitHubFollowUp {
                    written = try store.changeFollowUp(nil, for: item.id, leadDays: nil)
                    guard written != nil else { return }
                } else {
                    guard try store.removeMark(item.id) != nil else { return }
                    written = nil
                }
            } catch { return report(error) }
            var update = change(for: item.id, from: removed, to: written)
            update.expectedDay = day
            await planning.plan([item.id], to: day)
            show(caption: "Zurück im Ablauf", title: item.title, hint: "Stellt den Vermerk wieder her", changes: [update])
        }
    }

    /// "Vermerk entfernen" on the hint row of a task that is gone.
    func removeDetached(_ mark: WaitingMarkValue) {
        do {
            guard let id = mark.taskID, try store.readMark(for: id) == mark,
                  let removed = try store.removeMark(id) else { return }
            show(caption: "Vermerk entfernt", title: removed.title, hint: "Stellt den Vermerk wieder her",
                 changes: [change(for: id, from: removed, to: nil)])
        } catch { report(error) }
    }

    // MARK: Capsule

    private struct Change {
        let id: TaskID
        let previousMark: WaitingMarkValue?
        let expectedMark: WaitingMarkValue?
        let previousDay: PlanDay?
        var expectedDay: PlanDay?
    }

    /// Capture the written values before a planning reload can yield to another edit.
    private func change(for id: TaskID, from previous: WaitingMarkValue?, to written: WaitingMarkValue?) -> Change {
        let day = planning.plannedDay(of: id)
        return Change(id: id, previousMark: previous, expectedMark: written, previousDay: day, expectedDay: day)
    }

    private func restore(_ changes: [Change]) {
        var skipped = 0
        var needsReload = false
        for change in changes {
            let item = taskList.items.first { $0.id == change.id }
            let eligible = change.previousMark?.isDetached == true ? item == nil : item.map(canWait) == true
            do {
                guard eligible, try store.readMark(for: change.id) == change.expectedMark,
                      planning.plannedDay(of: change.id) == change.expectedDay else {
                    skipped += 1
                    continue
                }
                if let previous = change.previousMark { try store.restoreMark(previous) }
                else { _ = try store.removeMark(change.id) }
                guard planning.restorePlannedDay(of: change.id, from: change.expectedDay, to: change.previousDay) else {
                    skipped += 1
                    continue
                }
            } catch {
                report(error)
                skipped += 1
                continue
            }
            if change.previousDay != change.expectedDay { needsReload = true }
        }
        if needsReload { Task { await planning.reload() } }
        guard skipped > 0 else { return }
        let title = skipped == 1 ? String(localized: "1 geänderte Aufgabe übersprungen")
            : String(localized: "\(skipped) geänderte Aufgaben übersprungen")
        var notice = UndoCenter.Notice(title: title, action: {})
        notice.caption = skipped == changes.count ? "Rückgängig nicht möglich" : "Teilweise rückgängig gemacht"
        notice.symbol = "info.circle"
        notice.showsAction = false
        undo.show(notice)
    }

    private func show(caption: LocalizedStringResource, title: String, hint: LocalizedStringResource, changes: [Change]) {
        var notice = UndoCenter.Notice(title: title, action: { [self] in restore(changes) })
        notice.caption = caption
        notice.symbol = "hourglass"
        notice.actionHint = hint
        undo.show(notice)
    }
}
