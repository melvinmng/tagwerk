import Foundation
import TagwerkCore

/// Access to reminders. `EventKitGateway` is the real implementation; tests use a fake.
@MainActor
public protocol ReminderStore: AnyObject {
    var accessState: AccessState { get }
    var calendarAccessState: AccessState { get }
    func requestAccess() async throws -> AccessState
    func requestCalendarAccess() async throws -> AccessState
    func lists() -> [ListInfo]
    /// Event calendars, for the calendar selection.
    func calendars() -> [ListInfo]
    /// Incomplete reminders in the given lists; `nil` means all lists.
    func openReminders(in listIDs: Set<String>?) async -> [ReminderRecord]
    /// Task lists must distinguish a failed EventKit fetch from a successful empty result.
    func openTaskReminders(in listIDs: Set<String>?) async throws -> [ReminderRecord]
    /// Fresh state of one reminder (refreshed from the store), or `nil` if it no longer exists.
    func reminder(id: String) -> ReminderRecord?
    /// Writes the changed fields of `record`. The repetition is written only when `recurrence` is `.set`;
    /// `record.recurrence` is ignored, because its start follows the due date (plan §6, rule 1).
    func save(_ record: ReminderRecord, recurrence: FieldChange<Recurrence?>) throws -> ReminderRecord
    func delete(id: String) throws
    /// Recreate the captured fields in the original list. The store assigns a new identity and creation time.
    func restoreDeleted(_ record: ReminderRecord) throws
    func create(title: String, notes: String?, due: DueDate?, ekPriority: Int, listID: String?,
                recurrence: Recurrence?) throws -> ReminderRecord
    /// Completion dates of reminders completed within `interval` in the given lists; `nil` means all lists.
    func completionDates(in interval: DateInterval, listIDs: Set<String>?) async -> [Date]
    /// Reminders completed within `interval` in the given lists. An empty set means no list.
    func completedReminders(in interval: DateInterval, listIDs: Set<String>) async -> [ReminderRecord]
    /// The list the store uses for a new reminder without a list, if it tells.
    func defaultListID() -> String?
    /// Makes sure the reminder has alarms at these distances from its due date; alarms that exist already are kept and
    /// nothing else is touched. Needs a due date.
    func setAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws
    /// Removes the alarms at exactly these distances and keeps every other alarm, such as those made in the Reminders app.
    func removeAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws
    /// Removes `removing` and adds `adding` alarms, preferring one store transaction when supported.
    func replaceAlarms(removing: [ReminderOffset], adding: [ReminderOffset], forReminder id: String) throws
    /// Removes the fixed alarm at the due time that `create` adds for a reminder with a time of day. It is also what the
    /// Reminders app adds, so only Tagwerk calls this, for a reminder it has just created. Every other alarm stays.
    func removeDueTimeAlarm(forReminder id: String) throws
    /// EventKit keeps an alarm as a distance from the due date, so an alarm like "the evening before at 18:00" moves with the
    /// due time. This rewrites the alarms for `offsets` (time-of-day reminders) that were written for `oldDue` so they fall on
    /// the same time of day from the current due date. Every other alarm stays.
    func reanchorAlarms(_ offsets: [ReminderOffset], from oldDue: DueDate?, forReminder id: String) throws
}

extension ReminderStore {
    public func openTaskReminders(in listIDs: Set<String>?) async throws -> [ReminderRecord] {
        await openReminders(in: listIDs)
    }

    /// Stores without completed reminders (fakes) report none.
    public func completionDates(in interval: DateInterval, listIDs: Set<String>?) async -> [Date] { [] }

    /// Stores without completed reminders (fakes) report none.
    public func completedReminders(in interval: DateInterval, listIDs: Set<String>) async -> [ReminderRecord] { [] }

    /// Stores that do not expose their default list report none; callers then keep the store's own choice.
    public func defaultListID() -> String? { nil }

    /// Stores without alarm support ignore the request.
    public func setAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws {}

    /// Stores without alarm support ignore the request.
    public func removeAlarms(_ offsets: [ReminderOffset], forReminder id: String) throws {}

    /// Stores that add no alarm on creation (fakes) have nothing to remove.
    public func removeDueTimeAlarm(forReminder id: String) throws {}

    /// Stores that keep alarms as `ReminderOffset`s (fakes) have no distance to rewrite.
    public func reanchorAlarms(_ offsets: [ReminderOffset], from oldDue: DueDate?, forReminder id: String) throws {}

    /// Default sequential fallback when a store does not override with a single atomic save.
    public func replaceAlarms(removing: [ReminderOffset], adding: [ReminderOffset], forReminder id: String) throws {
        if !removing.isEmpty { try removeAlarms(removing, forReminder: id) }
        if !adding.isEmpty { try setAlarms(adding, forReminder: id) }
    }
}
