import Foundation
import Observation
import RemindersKit
import TagwerkCore

/// The calendar alarms of one event or time block as the detail sheet edits them: loaded once, changed on the selection
/// page, written once when the page is left (plan KE1b).
@MainActor
@Observable
final class EventReminderModel {
    /// The alarms of the calendar event; a list without a default behind it.
    let calendarAlarms: ReminderListModel
    /// What the calendar holds: the loaded list, then the last list that was written.
    @ObservationIgnored private var storedAlarms: [ReminderOffset]
    @ObservationIgnored private let event: CalendarEvent

    init(event: CalendarEvent, alarms: [ReminderOffset]) {
        self.event = event
        calendarAlarms = ReminderListModel(list: alarms, isAllDay: event.isAllDay)
        storedAlarms = calendarAlarms.offsets
    }

    /// Whether the alarms can be changed: not for read-only calendars and invitations.
    var canEditCalendarAlarms: Bool { event.isEditable && !event.isInvitation }

    var hasChanges: Bool { canEditCalendarAlarms && calendarAlarms.offsets != storedAlarms }

    /// A repeating event with changes asks for the reach before it is written.
    var asksReach: Bool { event.isRecurring && hasChanges }

    /// The row of the detail sheet: "Keine", "15 Minuten vorher", "15 Minuten vorher + 1 weitere".
    func rowSummary(calendar: Calendar, locale: Locale = .current) -> String {
        ReminderText.summary(calendarAlarms.offsets, subject: .event, isAllDay: event.isAllDay, locale: locale, calendar: calendar)
    }

    /// Writes the alarms when they changed and takes the written list as the new starting point. A failed write leaves the
    /// change in place for a second attempt.
    func commit(span: EventSpan, write: (_ alarms: [ReminderOffset], _ span: EventSpan) async throws -> Void) async throws {
        guard hasChanges else { return }
        let alarms = calendarAlarms.offsets
        try await write(alarms, span)
        storedAlarms = alarms
    }

    /// Puts the list back to what was loaded or last written.
    func discard() {
        calendarAlarms.setList(storedAlarms)
    }
}
