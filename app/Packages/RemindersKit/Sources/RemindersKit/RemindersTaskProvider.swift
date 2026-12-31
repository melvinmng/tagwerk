import Foundation
import TagwerkCore

/// Local effort for reminders: EventKit cannot store one, so it lives in Tagwerk.
@MainActor
public protocol EstimateStore: AnyObject {
    func minutes(for reminderID: String) -> Int?
    func minutes(for reminderIDs: Set<String>) -> [String: Int]
    func setMinutes(_ minutes: Int?, for reminderID: String)
}

public extension EstimateStore {
    func minutes(for reminderIDs: Set<String>) -> [String: Int] {
        var result: [String: Int] = [:]
        for id in reminderIDs { result[id] = minutes(for: id) }
        return result
    }
}

/// Task source for Apple Reminders with a version check before every write.
@MainActor
public final class RemindersTaskProvider: TaskProvider {
    public let source: TaskSource = .reminders
    private let store: ReminderStore
    private let estimates: EstimateStore?
    private let selectedListIDs: @MainActor () -> Set<String>?
    /// The shopping list, if one is chosen: its reminders are not tasks and it receives no new task.
    private let excludedListID: @MainActor () -> String?
    /// Keeps the time-of-day alarms ("1 day before at 18:00") Tagwerk wrote for a reminder on its due date; `nil` without
    /// `alarmAnchors`.
    private let alarmReconciler: AlarmAnchorReconciler?

    /// `alarmAnchors` tells which `.at` alarms Tagwerk wrote for a reminder and for which due date. EventKit keeps them as
    /// distances from the due date, so they are written again when the due date changed: after every write made here,
    /// whichever screen made it, and after every load, which catches a change made outside Tagwerk.
    public init(store: ReminderStore, estimates: EstimateStore? = nil,
                selectedListIDs: @escaping @MainActor () -> Set<String>?,
                excludedListID: @escaping @MainActor () -> String? = { nil },
                alarmAnchors: (any AlarmAnchorStore)? = nil) {
        self.store = store
        self.estimates = estimates
        self.selectedListIDs = selectedListIDs
        self.excludedListID = excludedListID
        self.alarmReconciler = alarmAnchors.map { AlarmAnchorReconciler(store: store, anchors: $0) }
    }

    public func openTasks() async throws -> [TaskItem] {
        try requireAccess()
        let lists = listsByID()
        let listIDs = ShoppingListFilter.taskListIDs(selected: selectedListIDs(), all: Array(lists.keys),
                                                     shopping: excludedListID())
        let reminders = try await store.openTaskReminders(in: listIDs)
        try requireAccess()
        // Alarms were written for a due date; one that moved outside Tagwerk takes them along.
        alarmReconciler?.reconcile(loaded: reminders)
        let durations = estimates?.minutes(for: Set(reminders.map(\.id)))
        return reminders.map { map($0, lists: lists, durations: durations) }
    }

    /// Reminders completed within `interval` in the lists that feed tasks (without the shopping list),
    /// for the search. Empty without full access.
    public func completedTasks(in interval: DateInterval) async -> [CompletedTask] {
        guard store.accessState == .fullAccess else { return [] }
        let lists = listsByID()
        let all = Array(lists.keys)
        let listIDs = ShoppingListFilter.taskListIDs(selected: selectedListIDs(), all: all, shopping: excludedListID())
            ?? Set(all)
        let records = await store.completedReminders(in: interval, listIDs: listIDs)
        guard store.accessState == .fullAccess else { return [] }
        let durations = estimates?.minutes(for: Set(records.map(\.id)))
        return records.map { record in
            CompletedTask(item: map(record, lists: lists, durations: durations), completedAt: record.completedAt)
        }
    }

    public func task(id: TaskID) async throws -> TaskItem? {
        try requireAccess()
        return store.reminder(id: id.rawValue).map { map($0, lists: listsByID()) }
    }

    public func sourceID(forList id: String) -> String? {
        guard store.accessState == .fullAccess else { return nil }
        return store.lists().first { $0.id == id && $0.isWritable }?.sourceID
    }

    public func containers() async throws -> [TaskContainer] {
        try requireAccess()
        let excluded = excludedListID()
        return store.lists()
            .filter { $0.id != excluded }
            .map { TaskContainer(id: $0.id, name: $0.title, colorHex: $0.colorHex) }
    }

    public func apply(_ edit: TaskEdit, to id: TaskID, expectedVersion: String?) async throws -> TaskItem {
        try requireAccess()
        guard let current = store.reminder(id: id.rawValue) else { throw TaskWriteError.notFound }
        let lists = listsByID()
        let currentItem = map(current, lists: lists)
        if let expectedVersion, expectedVersion != currentItem.version {
            throw TaskWriteError.conflict(current: currentItem)
        }
        guard lists[current.listID]?.isWritable == true else { throw TaskWriteError.accessDenied }
        var reminderEdit = edit
        reminderEdit.estimateMinutes = .unchanged
        reminderEdit.recurrence = try ReminderMapping.recurrenceChange(for: edit, current: current)
        // The local estimate is written only after validation and the EventKit save succeeded,
        // so a rejected edit never leaves a half-applied estimate behind.
        guard !reminderEdit.isEmpty else {
            persistEstimate(edit.estimateMinutes, for: current.id)
            return map(current, lists: lists)
        }
        var saved = try perform {
            try store.save(ReminderMapping.applying(reminderEdit, to: current), recurrence: reminderEdit.recurrence)
        }
        if case .set(let requested) = edit.due {
            try requireAccess()
            guard let actual = store.reminder(id: saved.id), actual.due == requested else {
                throw TaskWriteError.unconfirmedDate
            }
            saved = actual
        }
        alarmReconciler?.reanchor(afterWriting: saved, previousDue: current.due)
        persistEstimate(edit.estimateMinutes, for: current.id)
        return map(saved, lists: lists)
    }

    public func delete(_ id: TaskID, expectedVersion: String?) async throws {
        try requireAccess()
        guard let current = store.reminder(id: id.rawValue) else { throw TaskWriteError.notFound }
        let currentItem = map(current, lists: listsByID())
        if let expectedVersion, expectedVersion != currentItem.version {
            throw TaskWriteError.conflict(current: currentItem)
        }
        guard listsByID()[current.listID]?.isWritable == true else { throw TaskWriteError.accessDenied }
        try perform { try store.delete(id: id.rawValue) }
    }

    public func create(_ draft: TaskDraft) async throws -> TaskItem {
        try requireAccess()
        try ReminderMapping.validateNew(recurrence: draft.recurrence, due: draft.due)
        let listID = try ShoppingListFilter.listForNewReminder(
            requested: draft.containerID, defaultListID: store.defaultListID(), shopping: excludedListID(),
            selected: selectedListIDs(), lists: store.lists()
        )
        let record = try perform {
            try store.create(
                title: draft.title, notes: draft.notes, due: draft.due,
                ekPriority: ReminderMapping.ekPriority(from: draft.priority), listID: listID,
                recurrence: draft.recurrence
            )
        }
        if let minutes = draft.estimateMinutes { estimates?.setMinutes(minutes, for: record.id) }
        return map(record, lists: listsByID())
    }

    private func persistEstimate(_ change: FieldChange<Int?>, for reminderID: String) {
        if case .set(let minutes) = change { estimates?.setMinutes(minutes, for: reminderID) }
    }

    private func requireAccess() throws {
        guard store.accessState == .fullAccess else { throw TaskWriteError.accessDenied }
    }

    private func perform<T>(_ operation: () throws -> T) throws -> T {
        do {
            return try operation()
        } catch let error as TaskWriteError {
            throw error
        } catch {
            throw TaskWriteError.failed(error.localizedDescription)
        }
    }

    private func listsByID() -> [String: ListInfo] {
        Dictionary(store.lists().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func map(_ record: ReminderRecord, lists: [String: ListInfo], durations: [String: Int]? = nil) -> TaskItem {
        let list = lists[record.listID] ?? ListInfo(id: record.listID, title: String(localized: "Erinnerungen", bundle: .module), colorHex: nil, kind: .other)
        var item = ReminderMapping.taskItem(record, list: list)
        if let estimates {
            if let durations {
                item.estimateMinutes = durations[record.id]
            } else {
                item.estimateMinutes = estimates.minutes(for: record.id)
            }
            item.editableFields.insert(.estimate)
        }
        return item
    }
}
