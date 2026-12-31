import Foundation
import RemindersKit
import SwiftData
import TagwerkCore

/// Day assignments and per-day working-hour overrides in SwiftData.
@MainActor
final class PlanStore {
    private let context: ModelContext
    /// Called after a task's planned day moved from one day to another, with the day before and the day after. First planning, removal
    /// from the plan and assigning the same day again do not call it. The activity log of the project progress listens (#332).
    var onDayMoved: ((TaskID, PlanDay, PlanDay) -> Void)?
    /// Called when an undo puts a task back from the day it was moved to (first day) on its former day (second day), so the log can
    /// drop the entry of the move instead of counting the way back as a second reschedule.
    var onDayMoveUndone: ((TaskID, PlanDay, PlanDay) -> Void)?

    init(context: ModelContext) {
        self.context = context
    }

    // MARK: Day assignments

    func assign(_ id: TaskID, to day: PlanDay) {
        var previous: PlanDay?
        if let existing = record(for: id) {
            previous = existing.planDay
            existing.planDay = day
        } else {
            context.insert(DayAssignment(taskKey: id.key, day: day))
        }
        save()
        if let previous, previous != day { onDayMoved?(id, previous, day) }
    }

    /// A quick assignment may replace a stale day only if it still matches the reviewed state.
    /// Restore just this record on failure. The shared context can contain unrelated edits.
    func assignOpen(_ id: TaskID, to day: PlanDay, replacing previous: PlanDay?) throws -> Bool {
        let existing = try fetchAssignment(for: id)
        guard existing?.planDay == previous else { return false }
        let record = existing ?? DayAssignment(taskKey: id.key, day: day)
        if existing == nil { context.insert(record) }
        record.planDay = day
        do {
            try context.save()
        } catch {
            if let previous { record.planDay = previous } else { context.delete(record) }
            throw error
        }
        if let previous, previous != day { onDayMoved?(id, previous, day) }
        return true
    }

    /// Puts a task back on the day it had before a move ("Widerrufen"). Not a reschedule of its own: it reports `onDayMoveUndone`
    /// instead of `onDayMoved`.
    func restore(_ id: TaskID, to day: PlanDay) {
        guard let existing = record(for: id) else {
            context.insert(DayAssignment(taskKey: id.key, day: day))
            save()
            return
        }
        let undone = existing.planDay
        existing.planDay = day
        save()
        if undone != day { onDayMoveUndone?(id, undone, day) }
    }

    func unassign(_ id: TaskID) {
        if let existing = record(for: id) {
            context.delete(existing)
            save()
        }
    }

    func assignment(for id: TaskID) -> PlanDay? {
        record(for: id)?.planDay
    }

    /// A failed save can leave the requested day visible only in the editing context.
    func confirmsAssignment(_ id: TaskID, to day: PlanDay) -> Bool {
        guard assignment(for: id) == day else { return false }
        let reader = PlanStore(context: ModelContext(context.container))
        return reader.assignment(for: id) == day
    }

    func assignedTaskIDs() -> Set<TaskID> {
        Set(allAssignments().compactMap { TaskID(key: $0.taskKey) })
    }

    func assignments(in range: ClosedRange<PlanDay>) -> [TaskID: PlanDay] {
        var result: [TaskID: PlanDay] = [:]
        for record in allAssignments() where range.contains(record.planDay) {
            if let id = TaskID(key: record.taskKey) { result[id] = record.planDay }
        }
        return result
    }

    /// Open tasks whose planned day lies before `today` (shown as "Von früher übrig").
    func leftovers(before today: PlanDay, openTaskIDs: Set<TaskID>) -> [TaskID] {
        allAssignments()
            .filter { $0.planDay < today }
            .sorted { ($0.planDay, $0.order) < ($1.planDay, $1.order) }
            .compactMap { TaskID(key: $0.taskKey) }
            .filter(openTaskIDs.contains)
    }

    /// Removes assignments of tasks that are no longer open (completed, deleted, closed). Returns what was removed, so a caller can
    /// put it back when the completion is undone.
    @discardableResult
    func prune(keeping openTaskIDs: Set<TaskID>) -> [TaskID: PlanDay] {
        var removed: [TaskID: PlanDay] = [:]
        var changed = false
        for record in allAssignments() where !(TaskID(key: record.taskKey).map(openTaskIDs.contains) ?? false) {
            if let id = TaskID(key: record.taskKey) { removed[id] = record.planDay }
            context.delete(record)
            changed = true
        }
        if changed { save() }
        return removed
    }

    // MARK: Overrides

    func override(on day: PlanDay) -> DayOverride? {
        overrideRecord(on: day)?.value
    }

    func setOverride(_ value: DayOverride?, on day: PlanDay) {
        let existing = overrideRecord(on: day)
        switch (value, existing) {
        case (nil, let record?): context.delete(record)
        case (let value?, let record?): record.apply(value)
        case (let value?, nil): context.insert(DayOverrideRecord(day: day, override: value))
        case (nil, nil): return
        }
        save()
    }

    func overrides(in range: ClosedRange<PlanDay>) -> [PlanDay: DayOverride] {
        let records = (try? context.fetch(FetchDescriptor<DayOverrideRecord>())) ?? []
        return Dictionary(records.filter { range.contains($0.planDay) }.map { ($0.planDay, $0.value) },
                          uniquingKeysWith: { first, _ in first })
    }

    // MARK: Private

    private func record(for id: TaskID) -> DayAssignment? {
        try? fetchAssignment(for: id)
    }

    private func fetchAssignment(for id: TaskID) throws -> DayAssignment? {
        let key = id.key
        var descriptor = FetchDescriptor<DayAssignment>(predicate: #Predicate { $0.taskKey == key })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func allAssignments() -> [DayAssignment] {
        (try? context.fetch(FetchDescriptor<DayAssignment>())) ?? []
    }

    private func overrideRecord(on day: PlanDay) -> DayOverrideRecord? {
        let key = DayOverrideRecord.key(day)
        var descriptor = FetchDescriptor<DayOverrideRecord>(predicate: #Predicate { $0.dayKey == key })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func save() {
        try? context.save()
    }
}

/// `EstimateStore` for reminders, backed by SwiftData.
@MainActor
final class SwiftDataEstimateStore: EstimateStore {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func minutes(for reminderID: String) -> Int? {
        record(reminderID)?.minutes
    }

    func minutes(for reminderIDs: Set<String>) -> [String: Int] {
        guard let first = reminderIDs.first else { return [:] }
        if reminderIDs.count == 1 { return minutes(for: first).map { [first: $0] } ?? [:] }
        let keys = Array(reminderIDs)
        let selected = FetchDescriptor<ReminderEstimateRecord>(predicate: #Predicate { keys.contains($0.reminderID) })
        let records = (try? context.fetch(selected)) ?? (try? context.fetch(FetchDescriptor<ReminderEstimateRecord>())) ?? []
        var result: [String: Int] = [:]
        for record in records where reminderIDs.contains(record.reminderID) && result[record.reminderID] == nil {
            result[record.reminderID] = record.minutes
        }
        return result
    }

    func setMinutes(_ minutes: Int?, for reminderID: String) {
        let existing = record(reminderID)
        switch (minutes, existing) {
        case (nil, let record?): context.delete(record)
        case (let value?, let record?): record.minutes = value
        case (let value?, nil): context.insert(ReminderEstimateRecord(reminderID: reminderID, minutes: value))
        case (nil, nil): return
        }
        try? context.save()
    }

    private func record(_ reminderID: String) -> ReminderEstimateRecord? {
        var descriptor = FetchDescriptor<ReminderEstimateRecord>(predicate: #Predicate { $0.reminderID == reminderID })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}
