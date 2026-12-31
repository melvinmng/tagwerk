import Foundation
import TagwerkCore
@testable import RemindersKit

/// In-memory reminder store. Tests can change `records` between loading and writing
/// to simulate an edit made in the Reminders app.
@MainActor
final class FakeReminderStore: ReminderStore {
    var accessState: AccessState = .fullAccess
    var calendarAccessState: AccessState = .fullAccess
    var calendarInfos: [ListInfo] = []
    var listInfos: [ListInfo] = []
    var records: [String: ReminderRecord] = [:]
    var defaultList = "inbox"
    private(set) var saveCount = 0
    /// When set, `save` throws this error without changing any record.
    var saveError: Error?
    var ignoresSave = false
    /// The recurrence change passed with every save, in order.
    private(set) var recurrenceChanges: [FieldChange<Recurrence?>] = []
    /// The recurrence passed with every create, in order.
    private(set) var createdRecurrences: [Recurrence?] = []
    /// The calls of `reanchorAlarms`, oldest first.
    private(set) var reanchorCalls: [(offsets: [ReminderOffset], oldDue: DueDate?, id: String)] = []
    /// When set, `reanchorAlarms` throws this error.
    var reanchorError: Error?
    /// Like Apple Reminders: completing a repeating reminder keeps it open and moves its due date to the next occurrence.
    var advanceDueOnCompletion: ((DueDate) -> DueDate)?
    private var clock = Date(timeIntervalSince1970: 1_000)

    func requestAccess() async throws -> AccessState { accessState }

    func requestCalendarAccess() async throws -> AccessState { calendarAccessState }

    func lists() -> [ListInfo] { listInfos }

    func calendars() -> [ListInfo] { calendarInfos }

    func openReminders(in listIDs: Set<String>?) async -> [ReminderRecord] {
        records.values
            .filter { !$0.isCompleted && (listIDs?.contains($0.listID) ?? true) }
            .sorted { $0.id < $1.id }
    }

    func completedReminders(in interval: DateInterval, listIDs: Set<String>) async -> [ReminderRecord] {
        records.values
            .filter { record in
                guard record.isCompleted, listIDs.contains(record.listID), let date = record.completedAt else { return false }
                return interval.contains(date)
            }
            .sorted { $0.id < $1.id }
    }

    func defaultListID() -> String? { defaultList }

    func reminder(id: String) -> ReminderRecord? { records[id] }

    /// Like the gateway: the rule changes only through `recurrence`, never through `record.recurrence`.
    func save(_ record: ReminderRecord, recurrence: FieldChange<Recurrence?>) throws -> ReminderRecord {
        if let saveError { throw saveError }
        saveCount += 1
        recurrenceChanges.append(recurrence)
        var stored = record
        stored.recurrence = records[record.id]?.recurrence
        if case .set(let newRecurrence) = recurrence { stored.recurrence = newRecurrence }
        if let due = stored.due { stored.recurrence?.start = PlanDay(due) } else { stored.recurrence = nil }
        if let advance = advanceDueOnCompletion, stored.isCompleted, records[record.id]?.isCompleted != true,
           stored.recurrence != nil, let due = stored.due {
            stored.due = advance(due)
            stored.isCompleted = false
        }
        stored.lastModified = tick()
        // Alarms change only through setAlarms and removeAlarms.
        stored.alarms = records[record.id]?.alarms ?? []
        // Like EventKit: the completion date follows the completed flag and cannot be written directly.
        let previous = records[record.id]
        stored.createdAt = previous?.createdAt
        if stored.isCompleted {
            stored.completedAt = previous?.isCompleted == true ? previous?.completedAt : stored.lastModified
        } else {
            stored.completedAt = nil
        }
        if !ignoresSave { records[record.id] = stored }
        return stored
    }

    func create(title: String, notes: String?, due: DueDate?, ekPriority: Int, listID: String?,
                recurrence: Recurrence?) throws -> ReminderRecord {
        createdRecurrences.append(recurrence)
        let record = ReminderRecord(
            id: "new-\(records.count + 1)", title: title, notes: notes, due: due, ekPriority: ekPriority,
            isCompleted: false, listID: listID ?? defaultList, lastModified: tick(), recurrence: recurrence
        )
        var created = record
        created.createdAt = created.lastModified
        records[created.id] = created
        return created
    }

    func setAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws {
        guard var record = records[id] else { throw TaskWriteError.notFound }
        guard record.due != nil else { throw TaskWriteError.failed("Erinnerungen brauchen ein Fälligkeitsdatum.") }
        for offset in offsets where !record.alarms.contains(where: { $0.isEquivalent(to: offset) }) { record.alarms.append(offset) }
        record.lastModified = tick()
        records[id] = record
    }

    func removeAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws {
        guard var record = records[id] else { throw TaskWriteError.notFound }
        record.alarms.removeAll { alarm in offsets.contains { $0.isEquivalent(to: alarm) } }
        record.lastModified = tick()
        records[id] = record
    }

    func reanchorAlarms(_ offsets: [ReminderOffset], from oldDue: DueDate?, forReminder id: String) throws {
        if let reanchorError { throw reanchorError }
        reanchorCalls.append((offsets, oldDue, id))
    }

    func restoreDeleted(_ record: ReminderRecord) throws {
        var restored = record
        restored.id = UUID().uuidString
        records[restored.id] = restored
    }

    func delete(id: String) throws {
        guard records.removeValue(forKey: id) != nil else { throw TaskWriteError.notFound }
    }

    /// Simulates a change from outside the app.
    func modifyExternally(_ id: String, _ change: (inout ReminderRecord) -> Void) {
        guard var record = records[id] else { return }
        change(&record)
        record.lastModified = tick()
        records[id] = record
    }

    private func tick() -> Date {
        clock = clock.addingTimeInterval(1)
        return clock
    }
}
