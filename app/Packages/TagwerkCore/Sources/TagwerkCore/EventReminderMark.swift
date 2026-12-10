import Foundation

/// What a calendar entry says about its reminders in the grid and the lists (plan KE, strand D). This is the only place that
/// decides whether an entry carries a bell; no view looks at `CalendarEvent.alarms` on its own.
///
/// An event and a time block follow different rules, on purpose. For a task the default applies continuously, so "no mark"
/// means "reminds as the default says". For a calendar entry the default is only a preset at creation; what reminds is stored
/// on the entry. An event therefore asks "does it remind at all?", a time block "does it differ from what a new block gets?".
public enum EventReminderMark: Equatable, Sendable {
    /// A bell: the number of calendar alerts and Tagwerk notifications of the entry.
    case reminders(count: Int)
    /// A crossed-out bell: a time block without alerts although the default for time blocks sets some.
    case none

    /// The mark of an event: a bell from the first alert or notification on, never `.none`. The default for calendar events is
    /// not counted here: an event Tagwerk can change carries the alerts it has, nothing else. `notificationOffsets` is the list
    /// Tagwerk plans for the event (`EventReminderPolicy.notificationOffsets`); it is empty when the event has none or when the
    /// list rests (the event counts as a deadline).
    ///
    /// The alerts of the calendar count only on an event Tagwerk can change. On a read-only calendar or an invitation they belong to
    /// the organizer or the server; the detail sheet does not list them as reminders of the user, and neither does the mark.
    public static func of(event: CalendarEvent, notificationOffsets: [ReminderOffset]) -> EventReminderMark? {
        let calendarAlarms = EventReminderPolicy.isChangeable(event) ? event.alarms.count : 0
        let count = calendarAlarms + notificationOffsets.count
        return count > 0 ? .reminders(count: count) : nil
    }

    /// The mark of a time block: `nil` while its alerts equal `timeBlockDefault`, whatever their spelling. A default at a time of
    /// day is compared the way the calendar keeps it, as a distance to the start (`ReminderStoredDistance`), because that is what a
    /// block created with it reads back as.
    public static func of(timeBlock: CalendarEvent, timeBlockDefault: [ReminderOffset],
                          calendar: Calendar = .current) -> EventReminderMark? {
        let alarms = ReminderOffset.normalized(timeBlock.alarms, isAllDay: false)
        let expected = ReminderOffset.normalized(
            storedForm(of: timeBlockDefault, start: timeBlock.start, calendar: calendar), isAllDay: false)
        if alarms.count == expected.count, zip(alarms, expected).allSatisfy({ $0.isEquivalent(to: $1) }) { return nil }
        return alarms.isEmpty ? EventReminderMark.none : .reminders(count: alarms.count)
    }

    /// The default as the calendar keeps it for a block that starts at `start`: times of day become distances, a moment after
    /// the start cannot be kept and is left out.
    private static func storedForm(of offsets: [ReminderOffset], start: Date, calendar: Calendar) -> [ReminderOffset] {
        offsets.compactMap { offset in
            switch ReminderStoredDistance.of(offset, start: start, isAllDay: false, calendar: calendar) {
            case .distance(let distance)?: distance
            case .afterStart?: nil
            case nil: offset
            }
        }
    }
}
