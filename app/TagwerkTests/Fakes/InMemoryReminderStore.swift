import Foundation
import RemindersKit
import TagwerkCore

/// In-memory reminder store with lists, writing and completed reminders, for app tests that need
/// more than `FakeAccessStore` (shopping list, exclusion from tasks).
@MainActor
final class InMemoryReminderStore: ReminderStore {
    var accessState: AccessState = .fullAccess
    var calendarAccessState: AccessState = .fullAccess
    var listInfos: [ListInfo]
    var records: [String: ReminderRecord] = [:]
    /// The list a new reminder without a list goes to.
    var defaultList: String?
    var now: () -> Date
    /// Deleting one of these fails with `TaskWriteError.failed`.
    var failingDeleteIDs: Set<String> = []
    /// Saving one of these fails with `TaskWriteError.failed`.
    var failingSaveIDs: Set<String> = []
    private(set) var createCount = 0
    /// Like the real store: a new reminder with a time of day gets an alarm at the due time.
    var addsDueTimeAlarmOnCreate = false
    private(set) var dueTimeAlarmRemovals: [String] = []
    private(set) var saveCount = 0
    /// Like Apple Reminders: completing a repeating reminder keeps it open and moves its due date to the next occurrence.
    var advanceDueOnCompletion: ((DueDate) -> DueDate)?
    /// How often `openReminders` was asked, i.e. how many full reloads a model started.
    private(set) var openReminderCalls = 0
    /// Lets a test exercise another action while a model is waiting for its reload.
    var beforeReadingOpenReminders: (@MainActor () async -> Void)?
    /// Runs once after taking the snapshot, before returning it to the caller.
    var afterReadingCompletedReminders: (@MainActor () async -> Void)?
    /// The periods `completedReminders` was asked for.
    private(set) var completedIntervals: [DateInterval] = []

    init(lists: [ListInfo] = [], records: [ReminderRecord] = [], defaultList: String? = nil,
         now: @escaping () -> Date = Date.init) {
        self.listInfos = lists
        self.records = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.defaultList = defaultList
        self.now = now
    }

    func requestAccess() async throws -> AccessState { accessState }
    func requestCalendarAccess() async throws -> AccessState { calendarAccessState }
    func lists() -> [ListInfo] { listInfos }
    func calendars() -> [ListInfo] { [] }

    func openReminders(in listIDs: Set<String>?) async -> [ReminderRecord] {
        openReminderCalls += 1
        if let beforeReadingOpenReminders { await beforeReadingOpenReminders() }
        return records.values
            .filter { !$0.isCompleted && (listIDs?.contains($0.listID) ?? true) }
            .sorted { $0.id < $1.id }
    }

    func completedReminders(in interval: DateInterval, listIDs: Set<String>) async -> [ReminderRecord] {
        completedIntervals.append(interval)
        let completed = records.values
            .filter { record in
                guard record.isCompleted, listIDs.contains(record.listID), let date = record.completedAt else { return false }
                return interval.contains(date)
            }
            .sorted { $0.id < $1.id }
        let afterReading = afterReadingCompletedReminders
        afterReadingCompletedReminders = nil
        await afterReading?()
        return completed
    }

    func completionDates(in interval: DateInterval, listIDs: Set<String>?) async -> [Date] {
        records.values
            .filter { $0.isCompleted && (listIDs?.contains($0.listID) ?? true) }
            .compactMap(\.completedAt)
            .filter { interval.contains($0) }
            .sorted()
    }

    func defaultListID() -> String? { defaultList }

    func reminder(id: String) -> ReminderRecord? { records[id] }

    func save(_ record: ReminderRecord, recurrence: FieldChange<Recurrence?>) throws -> ReminderRecord {
        guard let previous = records[record.id] else { throw TaskWriteError.notFound }
        if failingSaveIDs.contains(record.id) { throw TaskWriteError.failed("save failed") }
        saveCount += 1
        var stored = record
        stored.recurrence = previous.recurrence
        stored.alarms = previous.alarms
        if case .set(let newRecurrence) = recurrence { stored.recurrence = newRecurrence }
        if let advance = advanceDueOnCompletion, stored.isCompleted, !previous.isCompleted, stored.recurrence != nil, let due = stored.due {
            stored.due = advance(due)
            stored.isCompleted = false
        }
        stored.lastModified = now()
        stored.createdAt = previous.createdAt
        // Like EventKit: the completion date follows the completed flag.
        if stored.isCompleted {
            stored.completedAt = previous.isCompleted ? previous.completedAt : now()
        } else {
            stored.completedAt = nil
        }
        records[record.id] = stored
        return stored
    }

    func create(title: String, notes: String?, due: DueDate?, ekPriority: Int, listID: String?,
                recurrence: Recurrence?) throws -> ReminderRecord {
        guard let list = listID ?? defaultList, listInfos.contains(where: { $0.id == list }) else {
            throw TaskWriteError.failed("Keine Erinnerungsliste gefunden")
        }
        createCount += 1
        let record = ReminderRecord(id: "new-\(createCount)", title: title, notes: notes, due: due, ekPriority: ekPriority,
                                    isCompleted: false, listID: list, lastModified: now(), recurrence: recurrence,
                                    createdAt: now())
        var stored = record
        if addsDueTimeAlarmOnCreate, due?.hasTime == true { stored.alarms = [.before(amount: 0, unit: .minutes)] }
        records[stored.id] = stored
        return stored
    }

    /// The calls of `reanchorAlarms`, oldest first.
    private(set) var reanchorCalls: [(offsets: [ReminderOffset], oldDue: DueDate?, id: String)] = []

    /// When set, `reanchorAlarms` fails with this message and records no call.
    var reanchorError: String?

    func reanchorAlarms(_ offsets: [ReminderOffset], from oldDue: DueDate?, forReminder id: String) throws {
        if let reanchorError { throw TaskWriteError.failed(reanchorError) }
        reanchorCalls.append((offsets, oldDue, id))
    }

    func removeDueTimeAlarm(forReminder id: String) throws {
        guard var record = records[id] else { throw TaskWriteError.notFound }
        dueTimeAlarmRemovals.append(id)
        record.alarms.removeAll { $0.isEquivalent(to: .before(amount: 0, unit: .minutes)) }
        records[id] = record
    }

    /// When set, writing or removing alarms fails with this message.
    var alarmWriteError: String?
    private(set) var alarmWrites = 0

    func setAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws {
        if let alarmWriteError { throw TaskWriteError.failed(alarmWriteError) }
        guard var record = records[id] else { throw TaskWriteError.notFound }
        alarmWrites += 1
        for offset in offsets where !record.alarms.contains(where: { $0.isEquivalent(to: offset) }) { record.alarms.append(offset) }
        records[id] = record
    }

    func removeAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws {
        if let alarmWriteError { throw TaskWriteError.failed(alarmWriteError) }
        guard var record = records[id] else { throw TaskWriteError.notFound }
        alarmWrites += 1
        // Like the real store: the fixed alarm at the due time is not removed by distance, only by `removeDueTimeAlarm`.
        let atDue = ReminderOffset.before(amount: 0, unit: .minutes)
        record.alarms.removeAll { alarm in
            !(addsDueTimeAlarmOnCreate && alarm.isEquivalent(to: atDue)) && offsets.contains { $0.isEquivalent(to: alarm) }
        }
        records[id] = record
    }

    func restoreDeleted(_ record: ReminderRecord) throws {
        guard listInfos.contains(where: { $0.id == record.listID }) else { throw TaskWriteError.notFound }
        createCount += 1
        var restored = record
        restored.id = "new-\(createCount)"
        restored.createdAt = now()
        restored.lastModified = now()
        records[restored.id] = restored
    }

    func delete(id: String) throws {
        if failingDeleteIDs.contains(id) { throw TaskWriteError.failed("delete failed") }
        guard records.removeValue(forKey: id) != nil else { throw TaskWriteError.notFound }
    }
}
