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

    /// The list Tagwerk plans for `event`, resolved as the notification plan does (`EventReminderPolicy`): the list the user set on
    /// the event, or for an event Tagwerk cannot change the default list for calendar events. It rests while the event counts as a
    /// deadline and the deadline notifications are on: the deadline reminders replace it (so no identifier is planned twice). The
    /// deadline test (`isDeadlineEvent`, which also looks at the marks) is only reached for an event that has such a list; an event
    /// Tagwerk can change and without a stored list, which is the normal case, touches neither the calendar nor the database.
    private func notificationOffsets(of event: CalendarEvent) -> [ReminderOffset] {
        // Reading the settings decodes the stored defaults, so only an event that can follow the default asks for them.
        let followsDefault = EventReminderPolicy.usesTagwerkNotifications(event)
        guard !eventReminderLists.isEmpty || followsDefault else { return [] }
        let defaults = followsDefault ? settings.reminderDefaults : ReminderDefaults()
        let offsets = EventNotificationModel.offsets(for: event, lists: eventReminderLists, defaults: defaults, calendar: calendar)
        guard !offsets.isEmpty, settings.deadlineCalendarNotifications else { return offsets }
        // Drawing a read-only event must not read the database for its marks: the deadline IDs of the last load are enough there.
        let isDeadline = eventReminderLists[ReminderOverride.key(eventSeries: seriesIdentifier(of: event.id))] != nil
            ? isDeadlineEvent(event) : deadlineEventIDs.contains(event.id) || isInDeadlineCalendar(event)
        return isDeadline ? [] : offsets
    }
}
