import Foundation
import Observation
import RemindersKit
import TagwerkCore

/// The reminders of one event or time block as the detail sheet edits them: loaded once, changed on the selection page,
/// written once when the page is left (plan KE1b). Two lists can be on the page: the alarms of the calendar event and, for events
/// the calendar does not let Tagwerk change (read-only calendars, invitations), the notifications of Tagwerk (plan KE4b).
@MainActor
@Observable
final class EventReminderModel {
    /// The alarms of the calendar event; a list without a default behind it.
    let calendarAlarms: ReminderListModel
    /// The Tagwerk notifications of the event; `nil` where the page has none (the models of the first version of the page).
    let notifications: EventNotificationModel?
    /// What the calendar holds: the loaded list, then the last list that was written.
    @ObservationIgnored private var storedAlarms: [ReminderOffset]
    @ObservationIgnored private let event: CalendarEvent
    /// Whether the event had a notification list of its own when the page was loaded.
    @ObservationIgnored private let loadedWithNotifications: Bool

    init(event: CalendarEvent, alarms: [ReminderOffset], notifications: EventNotificationModel? = nil) {
        self.event = event
        self.notifications = notifications
        calendarAlarms = ReminderListModel(list: alarms, isAllDay: event.isAllDay)
        storedAlarms = calendarAlarms.offsets
        loadedWithNotifications = notifications?.list.offsets.isEmpty == false
    }

    /// Whether the alarms can be changed: not for read-only calendars and invitations.
    var canEditCalendarAlarms: Bool { event.isEditable && !event.isInvitation }

    /// Why the alarms are shown read-only; `nil` while they can be changed.
    var calendarAlarmsReadOnlyReason: String? {
        if event.isInvitation { return String(localized: "Einladungen lassen sich hier nicht ändern.") }
        if !event.isEditable { return String(localized: "Dieser Kalender ist schreibgeschützt.") }
        return nil
    }

    /// Whether the page shows the section "Tagwerk-Mitteilungen": always where the alarms cannot be changed, and for an event
    /// that can be changed only while it has a list of its own, so that list does not run on unseen. The state at loading counts:
    /// taking the last tick away does not remove the section from under the finger.
    var showsNotifications: Bool { notifications != nil && (!canEditCalendarAlarms || loadedWithNotifications) }

    private var alarmsChanged: Bool { canEditCalendarAlarms && calendarAlarms.offsets != storedAlarms }

    /// Whether the notification list was changed on the page.
    var notificationsChanged: Bool { notifications?.hasChanges == true }

    var hasChanges: Bool { alarmsChanged || notificationsChanged }

    /// A repeating event with changes asks for the reach before it is written.
    var asksReach: Bool { event.isRecurring && hasChanges }

    /// Whether saving now adds notifications of Tagwerk, so iOS has to allow them first.
    var addsNotifications: Bool { notificationsChanged && notifications?.list.offsets.isEmpty == false }

    /// The row of the detail sheet: "Keine", "15 Minuten vorher", "15 Minuten vorher + 1 weitere". It speaks for everything
    /// that will remind: the alarms of the calendar where they can be changed here, and the notifications of Tagwerk.
    func rowSummary(calendar: Calendar, locale: Locale = .current) -> String {
        let own = notifications?.list.offsets ?? []
        let list = canEditCalendarAlarms ? ReminderOffset.normalized(calendarAlarms.offsets + own, isAllDay: event.isAllDay) : own
        return ReminderText.summary(list, subject: .event, isAllDay: event.isAllDay, locale: locale, calendar: calendar)
    }

    /// Writes what changed and takes it as the new starting point: first the alarms, which the calendar can refuse, then the
    /// notifications of Tagwerk. A failed write leaves the rest in place for a second attempt; the alarms that were written
    /// are not written again. `span` is the answer to the question for the reach of a repeating event.
    func commit(span: EventSpan, write: (_ alarms: [ReminderOffset], _ span: EventSpan) async throws -> Void) async throws {
        guard hasChanges else { return }
        if alarmsChanged {
            let alarms = calendarAlarms.offsets
            try await write(alarms, span)
            storedAlarms = alarms
        }
        try notifications?.save(reach: span == .futureEvents ? .allFollowing : .onlyThis)
    }

    /// Puts both lists back to what was loaded or last written.
    func discard() {
        calendarAlarms.setList(storedAlarms)
        notifications?.discard()
    }
}
