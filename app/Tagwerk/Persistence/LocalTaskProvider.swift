import Foundation
import SwiftData
import TagwerkCore

/// Task source for tasks stored only in Tagwerk (SwiftData).
@MainActor
final class LocalTaskProvider: TaskProvider {
    /// Shown as the list name of local tasks, in the app language.
    static var container: TaskContainer { TaskContainer(id: "local", name: String(localized: "Lokal"), colorHex: nil) }

    let source: TaskSource = .local
    private let context: ModelContext
    private let calendar: Calendar
    private let now: () -> Date

    init(context: ModelContext, calendar: Calendar = .tagwerk, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.calendar = calendar
        self.now = now
    }

    func openTasks() async throws -> [TaskItem] {
        let descriptor = FetchDescriptor<LocalTask>(
            predicate: #Predicate { !$0.isCompleted },
            sortBy: [SortDescriptor(\.createdAt)]
        )
        return try context.fetch(descriptor).map(Self.item)
    }

    func task(id: TaskID) async throws -> TaskItem? {
        try record(id).map(Self.item)
    }

    func containers() async throws -> [TaskContainer] {
        [Self.container]
    }

    func apply(_ edit: TaskEdit, to id: TaskID, expectedVersion: String?) async throws -> TaskItem {
        guard let task = try record(id) else { throw TaskWriteError.notFound }
        if let expectedVersion, expectedVersion != String(task.revision) {
            throw TaskWriteError.conflict(current: Self.item(task))
        }
        let resultingDue: DueDate? = if case .set(let due) = edit.due { due } else { task.due }
        let recurrence = try Self.recurrenceChange(for: edit.recurrence, resultingDue: resultingDue,
                                                   hasRecurrence: task.recurrenceData != nil)
        // Before anything is written: a reopening that cannot take back the last occurrence changes nothing, not even the revision.
        let occurrence = try occurrenceToUndo(for: edit, task: task)
        if case .set(let title) = edit.title { task.title = title }
        if case .set(let notes) = edit.notes { task.notes = notes }
        if case .set(let due) = edit.due {
            // A due date moved by hand takes the "only this one" reminder list of the occurrence along; completing an occurrence
            // does not come through here, and its list stays with the occurrence that was completed.
            if edit.isCompleted.isUnchanged, task.recurrenceData != nil, let oldDue = task.due, let due {
                ReminderOverrideStore.moveOnlyDue(itemKey: ReminderOverride.key(task: id), from: oldDue, to: due, in: context)
            }
            task.due = due
        }
        if case .set(let priority) = edit.priority { task.priority = priority }
        if case .set(let minutes) = edit.estimateMinutes { task.estimateMinutes = minutes }
        if case .set(let newRecurrence) = recurrence { task.recurrence = newRecurrence }
        task.revision += 1
        if case .set(let completed) = edit.isCompleted { setCompleted(completed, task, undoing: occurrence) }
        try save()
        return Self.item(task)
    }

    /// Ticking off a repeating task moves it on to its next occurrence and keeps it open; the last occurrence
    /// completes it. Reopening an open repeating task undoes its last such move, as long as nothing changed since.
    private func setCompleted(_ completed: Bool, _ task: LocalTask, undoing occurrence: LocalOccurrenceCompletion?) {
        if completed, !task.isCompleted, let due = task.due, let recurrence = task.recurrence,
           let advanced = advancedSeries(due: due, recurrence: recurrence, calendar: calendar) {
            context.insert(LocalOccurrenceCompletion(taskID: task.id, completedAt: now(), previousDue: due,
                                                     previousCount: recurrence.count, revision: task.revision))
            task.due = advanced.due
            task.recurrence = advanced.recurrence
            return
        }
        if !completed, !task.isCompleted {
            if let occurrence { undo(occurrence, of: task) }
            return
        }
        if completed != task.isCompleted { task.completedAt = completed ? now() : nil }
        task.isCompleted = completed
    }

    /// The occurrence that reopening an open task takes back: the last one, if the task is unchanged since it was completed.
    /// `nil` when there is nothing to take back (a task that never repeated stays as it is); a conflict when something else was
    /// written after the completion, because the request then refers to a state that is gone.
    private func occurrenceToUndo(for edit: TaskEdit, task: LocalTask) throws -> LocalOccurrenceCompletion? {
        guard case .set(false) = edit.isCompleted, !task.isCompleted,
              let last = occurrences(of: task.id).max(by: { $0.completedAt < $1.completedAt }) else { return nil }
        // The completion recorded the revision it wrote.
        guard last.revision == task.revision, task.recurrence != nil else { throw TaskWriteError.conflict(current: Self.item(task)) }
        return last
    }

    private func undo(_ last: LocalOccurrenceCompletion, of task: LocalTask) {
        guard var recurrence = task.recurrence else { return }
        task.due = last.previousDue
        recurrence.count = last.previousCount
        task.recurrence = recurrence
        context.delete(last)
    }

    /// The repetition to write for `change`: a repetition needs a due date (setting one without fails, clearing
    /// the due date removes it); `.unsupported` and invalid rules are never stored.
    private static func recurrenceChange(for change: FieldChange<Recurrence?>, resultingDue: DueDate?,
                                         hasRecurrence: Bool) throws -> FieldChange<Recurrence?> {
        let clearsDue = resultingDue == nil && hasRecurrence
        switch change {
        case .unchanged:
            return clearsDue ? .set(nil) : .unchanged
        case .set(nil):
            return .set(nil)
        case .set(let recurrence?):
            if case .unsupported = recurrence.rule { return clearsDue ? .set(nil) : .unchanged }
            try validate(recurrence, due: resultingDue)
            return .set(recurrence)
        }
    }

    private static func validate(_ recurrence: Recurrence, due: DueDate?) throws {
        guard due != nil else {
            throw TaskWriteError.failed(String(localized: "Eine Wiederholung braucht ein Fälligkeitsdatum."))
        }
        guard recurrence.isValid else {
            throw TaskWriteError.failed(String(localized: "Diese Wiederholung kann nicht gespeichert werden."))
        }
    }

    /// Completion moments of local tasks within `interval`, for the weekly review: completed tasks once, and
    /// every occurrence of a repeating task ticked off before its last one.
    func completionDates(in interval: DateInterval) -> [Date] {
        let start = interval.start
        let end = interval.end
        let descriptor = FetchDescriptor<LocalTask>(predicate: #Predicate { task in
            task.isCompleted && task.completedAt != nil
        })
        let tasks = ((try? context.fetch(descriptor)) ?? []).compactMap(\.completedAt)
        return tasks.filter { $0 >= start && $0 < end } + ((try? occurrenceCompletionDates(in: interval)) ?? [])
    }

    /// The final completion is stored on the task itself. Only earlier occurrences are additional.
    func occurrenceCompletionDates(in interval: DateInterval) throws -> [Date] {
        let start = interval.start
        let end = interval.end
        let occurrences = FetchDescriptor<LocalOccurrenceCompletion>(predicate: #Predicate { completion in
            completion.completedAt >= start && completion.completedAt < end
        })
        return try context.fetch(occurrences).map(\.completedAt)
    }

    /// All completed local tasks with their completion moment, for the search. Tasks completed before
    /// phase 4 carry no date.
    func completedTasks() -> [CompletedTask] {
        let descriptor = FetchDescriptor<LocalTask>(predicate: #Predicate { $0.isCompleted })
        return ((try? context.fetch(descriptor)) ?? []).map { CompletedTask(item: Self.item($0), completedAt: $0.completedAt) }
    }

    func delete(_ id: TaskID, expectedVersion: String?) async throws {
        guard let task = try record(id) else { throw TaskWriteError.notFound }
        if let expectedVersion, expectedVersion != String(task.revision) {
            throw TaskWriteError.conflict(current: Self.item(task))
        }
        ReminderOverrideStore.deleteRecords(itemKey: ReminderOverride.key(task: id), in: context)
        context.delete(task)
        try save()
    }

    func create(_ draft: TaskDraft) async throws -> TaskItem {
        if let recurrence = draft.recurrence { try Self.validate(recurrence, due: draft.due) }
        let task = LocalTask(title: draft.title)
        task.notes = draft.notes
        task.due = draft.due
        task.priority = draft.priority
        task.estimateMinutes = draft.estimateMinutes
        task.recurrence = draft.recurrence
        context.insert(task)
        do {
            try save()
        } catch {
            // A later save must not commit a failed creation alongside a retry.
            context.delete(task)
            throw error
        }
        return Self.item(task)
    }

    private func record(_ id: TaskID) throws -> LocalTask? {
        guard id.source == .local, let uuid = UUID(uuidString: id.rawValue) else { return nil }
        var descriptor = FetchDescriptor<LocalTask>(predicate: #Predicate { $0.id == uuid })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func occurrences(of taskID: UUID) -> [LocalOccurrenceCompletion] {
        let descriptor = FetchDescriptor<LocalOccurrenceCompletion>(predicate: #Predicate { $0.taskID == taskID })
        return (try? context.fetch(descriptor)) ?? []
    }

    private func save() throws {
        do {
            try context.save()
        } catch {
            throw TaskWriteError.failed(error.localizedDescription)
        }
    }

    private static func item(_ task: LocalTask) -> TaskItem {
        TaskItem(
            id: TaskID(source: .local, rawValue: task.id.uuidString),
            title: task.title,
            notes: task.notes,
            due: task.due,
            priority: task.priority,
            estimateMinutes: task.estimateMinutes,
            isCompleted: task.isCompleted,
            container: container,
            url: nil,
            version: String(task.revision),
            editableFields: [.title, .notes, .due, .priority, .estimate, .recurrence],
            recurrence: task.recurrence
        )
    }
}
