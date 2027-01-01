import Foundation
import RemindersKit
import TagwerkCore

/// Reminder store that only models access requests and calendars, for onboarding tests.
@MainActor
final class FakeAccessStore: ReminderStore {
    var accessState: AccessState = .notDetermined
    var calendarAccessState: AccessState = .notDetermined
    var reminderAnswer: AccessState = .fullAccess
    var calendarAnswer: AccessState = .fullAccess
    var listInfos: [ListInfo] = []
    private(set) var listReads = 0
    private(set) var calendarReads = 0
    var calendarInfos: [ListInfo] = []
    var openRecords: [ReminderRecord] = []
    var reminderGate: Gate?
    private(set) var reminderReads = 0
    private(set) var reminderRequests = 0
    private(set) var calendarRequests = 0

    func requestAccess() async throws -> AccessState {
        reminderRequests += 1
        accessState = reminderAnswer
        return accessState
    }

    func requestCalendarAccess() async throws -> AccessState {
        calendarRequests += 1
        calendarAccessState = calendarAnswer
        return calendarAccessState
    }

    func lists() -> [ListInfo] { listReads += 1; return listInfos }
    func calendars() -> [ListInfo] { calendarReads += 1; return calendarInfos }
    func openReminders(in listIDs: Set<String>?) async -> [ReminderRecord] {
        reminderReads += 1
        let snapshot = openRecords
        await reminderGate?.wait()
        return snapshot
    }
    func reminder(id: String) -> ReminderRecord? { openRecords.first { $0.id == id } }
    func save(_ record: ReminderRecord, recurrence: FieldChange<Recurrence?>) throws -> ReminderRecord { record }
    func delete(id: String) throws {}
    func restoreDeleted(_ record: ReminderRecord) throws { throw TaskWriteError.failed("not supported") }
    func create(title: String, notes: String?, due: DueDate?, ekPriority: Int, listID: String?,
                recurrence: Recurrence?) throws -> ReminderRecord {
        throw TaskWriteError.failed("not supported")
    }
}
