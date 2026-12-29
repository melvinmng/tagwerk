import Foundation
import Observation
import RemindersKit
import TagwerkCore

/// The reminders of one event or time block as the detail sheet edits them: loaded once, changed on the selection page,
/// written once when the page is left (plan KE1b). Two lists can be on the page: the alarms of the calendar event and, for events
/// the calendar does not let Tagwerk change (read-only calendars, invitations), the notifications of Tagwerk (plan KE4b).
///
/// A deadline event has its own lists instead (plan A5/A4): the notifications of the deadline and the alarms of the calendar,
/// held by a `DeadlineReminderModel` that stays as it is. This model then only forwards to it, so the detail sheet treats every
/// event the same way: one row, one page, one write when the page is left.
@MainActor
@Observable
final class EventReminderModel {
    struct Source: Equatable {
        let event: CalendarEvent
        let isDeadline: Bool
    }

    /// The alarms of the calendar event; a list without a default behind it. For a deadline these are the alarms of its model.
    var calendarAlarms: ReminderListModel { deadline?.calendarAlarms ?? eventAlarms }
    /// The lists of a deadline event (notifications of the deadline, alarms of the calendar); `nil` for every other event. It is
    /// replaced by a fresh model after a write and after `discard`, because that model has no way to take a write as its new
    /// starting point.
    private(set) var deadline: DeadlineReminderModel?
    @ObservationIgnored private let eventAlarms: ReminderListModel
    @ObservationIgnored private let makeDeadline: (@MainActor (_ alarms: [ReminderOffset]) -> DeadlineReminderModel)?
    /// The Tagwerk notifications of the event; `nil` where the page has none (the models of the first version of the page).
    let notifications: EventNotificationModel?
    /// What the calendar holds: the loaded list, then the last list that was written.
    private var storedAlarms: [ReminderOffset]
    let event: CalendarEvent
    /// Whether the event had a notification list of its own when the page was loaded.
    @ObservationIgnored private let loadedWithNotifications: Bool

    init(event: CalendarEvent, alarms: [ReminderOffset], notifications: EventNotificationModel? = nil) {
        self.event = event
        self.notifications = notifications
        makeDeadline = nil
        eventAlarms = ReminderListModel(list: alarms, isAllDay: event.isAllDay)
        storedAlarms = eventAlarms.offsets
        loadedWithNotifications = notifications?.list.offsets.isEmpty == false
    }

    /// The model of a deadline event. `makeDeadline` builds the model of its lists from the alarms the calendar holds, reading the
    /// stored notification list itself: it is called once now and again after every write or `discard`.
    init(event: CalendarEvent, alarms: [ReminderOffset],
         deadline makeDeadline: @escaping @MainActor (_ alarms: [ReminderOffset]) -> DeadlineReminderModel) {
        self.event = event
        notifications = nil
        self.makeDeadline = makeDeadline
        eventAlarms = ReminderListModel(list: alarms, isAllDay: event.isAllDay)
        storedAlarms = eventAlarms.offsets
        loadedWithNotifications = false
        deadline = makeDeadline(storedAlarms)
    }

    func needsReload(from source: Source) -> Bool {
        !hasChanges && source != Source(event: event, isDeadline: deadline != nil)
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
    var showsNotifications: Bool { deadline == nil && notifications != nil && (!canEditCalendarAlarms || loadedWithNotifications) }

    private var alarmsChanged: Bool { canEditCalendarAlarms && calendarAlarms.offsets != storedAlarms }

    /// Whether a list of notifications of Tagwerk was changed on the page. For a deadline this is any change: saving it schedules
    /// the notifications anew, as the sheet of the deadline did before.
    var notificationsChanged: Bool { deadline?.hasChanges ?? (notifications?.hasChanges == true) }

    var hasChanges: Bool { deadline?.hasChanges ?? (alarmsChanged || notificationsChanged) }

    /// A repeating event with changes asks for the reach before it is written.
    var asksReach: Bool { event.isRecurring && hasChanges }

    /// Whether saving now adds notifications of Tagwerk, so iOS has to allow them first.
    var addsNotifications: Bool { deadline == nil && notificationsChanged && notifications?.list.offsets.isEmpty == false }

    /// The row of the detail sheet: "Keine", "15 Minuten vorher", "15 Minuten vorher + 1 weitere". It speaks for everything
    /// that will remind: the alarms of the calendar where they can be changed here, and the notifications of Tagwerk.
    func rowSummary(calendar: Calendar, locale: Locale = .current) -> String {
        // A deadline shows the short form of its notifications, as its row did before; the alarms of the calendar stay on the page.
        if let deadline {
            return ReminderText.summary(deadline.list.displayed, subject: .deadline, isAllDay: event.isAllDay, locale: locale,
                                        calendar: calendar)
        }
        let own = notifications?.list.offsets ?? []
        let list = canEditCalendarAlarms ? ReminderOffset.normalized(calendarAlarms.offsets + own, isAllDay: event.isAllDay) : own
        return ReminderText.summary(list, subject: .event, isAllDay: event.isAllDay, locale: locale, calendar: calendar)
    }

    /// Writes what changed and takes it as the new starting point: first the alarms, which the calendar can refuse, then the
    /// notifications of Tagwerk. A failed write leaves the rest in place for a second attempt; the alarms that were written
    /// are not written again. `span` is the answer to the question for the reach of a repeating event.
    func commit(span: EventSpan, write: (_ alarms: [ReminderOffset], _ span: EventSpan) async throws -> Void) async throws {
        guard hasChanges else { return }
        if let deadline {
            // The span is the answer to the question for the reach; the deadline model maps it back to its two reaches.
            let alarms = deadline.calendarAlarms.offsets
            try await deadline.saveAll(reach: span == .futureEvents ? .allFollowing : .onlyThis, writeAlarms: write)
            storedAlarms = alarms
            self.deadline = makeDeadline?(alarms)
            return
        }
        if alarmsChanged {
            let alarms = calendarAlarms.offsets
            try await write(alarms, span)
            storedAlarms = alarms
        }
        try notifications?.save(reach: span == .futureEvents ? .allFollowing : .onlyThis)
    }

    /// Puts both lists back to what was loaded or last written.
    func discard() {
        if deadline != nil {
            deadline = makeDeadline?(storedAlarms)
            return
        }
        calendarAlarms.setList(storedAlarms)
        notifications?.discard()
    }
}
