import Foundation
import RemindersKit
import TagwerkCore

/// The reminder bell of calendar events and time blocks (plan KE, strand D). The rule itself is `EventReminderMark`; this
/// extension only gathers its inputs. Nothing here reads the calendar or SwiftData: an entry is drawn from what the
/// calendar read together with it (`CalendarEvent.alarms`), from the cached lists and from the settings.
extension PlanningModel {
    /// The mark of an entry of the grid, the lists and the search; `nil` without a mark. `taskID` is the task the entry is
    /// linked to; a linked entry that Tagwerk wrote as a block follows the rule of time blocks, every other one the rule of events.
    func reminderMark(for event: CalendarEvent, taskID: TaskID?) -> EventReminderMark? {
        if taskID != nil, canEditAsBlock(event) {
            return EventReminderMark.of(timeBlock: event, timeBlockDefault: settings.reminderDefaults.offsets(for: .timeBlock, isAllDay: false),
                                        calendar: calendar)
        }
        return EventReminderMark.of(event: event, notificationOffsets: notificationOffsets(of: event))
    }

    /// Reads the lists of calendar events again; called after a reload and when a list or a setting that decides about them changed.
    /// Only the key space of events is kept, which is empty unless the user set a notification list on an event.
    func refreshEventReminderLists() {
        let prefix = ReminderOverride.key(eventSeries: "")
        let lists = (eventReminderOverrides?() ?? [:]).filter { $0.key.hasPrefix(prefix) }
        if lists != eventReminderLists { eventReminderLists = lists }
    }

    /// The list Tagwerk plans for `event`, resolved as the notification plan does. It rests while the event counts as a deadline
    /// and the deadline notifications are on: the deadline reminders replace it (so no identifier is planned twice). The deadline
    /// test (`isDeadlineEvent`, which also looks at the marks) is only reached for an event that has a stored list; without one,
    /// which is the normal case, drawing an entry touches neither the calendar nor the database.
    private func notificationOffsets(of event: CalendarEvent) -> [ReminderOffset] {
        guard !eventReminderLists.isEmpty else { return [] }
        let offsets = EventNotificationModel.offsets(for: event, lists: eventReminderLists, calendar: calendar)
        guard !offsets.isEmpty else { return [] }
        return settings.deadlineCalendarNotifications && isDeadlineEvent(event) ? [] : offsets
    }
}
