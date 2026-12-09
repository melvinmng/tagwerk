import Foundation

/// Which reminders an ordinary calendar event gets, and from where. The reminder mark, the notification plan and the detail sheet all
/// ask this one place, so they cannot disagree about whether an event reminds.
///
/// Two mechanisms exist, depending on whether Tagwerk may change the event:
/// - An event Tagwerk can change (writable calendar, not an invitation) reminds through the alarms of the calendar. Tagwerk
///   notifications exist there only where the user set a list on the event.
/// - An event Tagwerk cannot change (read-only calendar, invitation) cannot take alarms from Tagwerk. It reminds through Tagwerk
///   notifications (plan KE4b): the list the user set on the event, otherwise the default list for calendar events. The alarms the
///   calendar itself holds on such an event are the organizer's or the server's, not the user's: they are neither counted nor edited.
public enum EventReminderPolicy {
    /// Whether Tagwerk can write alarms to the event.
    public static func isChangeable(_ event: CalendarEvent) -> Bool {
        event.isEditable && !event.isInvitation
    }

    /// Whether the event reminds through Tagwerk notifications by default (read-only calendars and invitations).
    public static func usesTagwerkNotifications(_ event: CalendarEvent) -> Bool {
        !isChangeable(event)
    }

    /// The default list of an event that reminds through Tagwerk notifications; empty for every other event, which has no default
    /// behind its notifications.
    public static func defaultNotifications(for event: CalendarEvent, defaults: ReminderDefaults) -> [ReminderOffset] {
        usesTagwerkNotifications(event) ? defaults.offsets(for: .event, isAllDay: event.isAllDay) : []
    }

    /// The Tagwerk notifications planned for `event`: its own list (this occurrence, the series from a day on) or, for an event that
    /// reminds through Tagwerk, the default. An empty own list means "none", also where a default exists. `seriesKey` is the identifier
    /// of the series without the occurrence part. Alarms Tagwerk wrote to an event (`.eventKit` lists) are not notifications.
    public static func notificationOffsets(for event: CalendarEvent, seriesKey: String, lists: [String: [ReminderOverride]],
                                           defaults: ReminderDefaults, calendar: Calendar) -> [ReminderOffset] {
        let resolved = ReminderOverrideResolution.resolve(
            itemKey: ReminderOverride.key(eventSeries: seriesKey), occurrenceID: event.id,
            day: PlanDay(date: event.start, calendar: calendar), isAllDay: event.isAllDay, overrides: lists,
            defaults: defaultNotifications(for: event, defaults: defaults))
        return resolved.storage == .tagwerk ? resolved.offsets : []
    }
}
