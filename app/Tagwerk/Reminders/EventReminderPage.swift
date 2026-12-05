import SwiftUI
import TagwerkCore

/// The page "Erinnerungen" of the detail sheet of an event or time block (plan KE1b, KE4b). It opens as a page of the navigation
/// stack of the sheet and changes only the edit state; the sheet writes it when the page is left.
///
/// An event the user can change shows the alarms of its calendar as a selection list. An event of a read-only calendar and an
/// invitation cannot take alarms from Tagwerk: the page offers notifications of Tagwerk instead and shows the alarms of the
/// calendar read-only. A changeable event shows the notification section as well while it still has a list of its own.
struct EventReminderPage: View {
    let model: EventReminderModel
    var calendar: Calendar = .tagwerk
    /// The start of the event or block: a reminder at a time of day is stored as a distance to it.
    let start: Date
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Form {
            if model.canEditCalendarAlarms {
                editableAlarmsSection
                notificationsSection
            } else {
                notificationsSection
                readOnlyAlarmsSection
            }
        }
        .navigationTitle("Erinnerungen")
        .navigationBarTitleDisplayMode(.inline)
        // The permission is only known after the first read; without it the hint "ausgeschaltet" would be wrong.
        .task { await environment.notifications.refreshAuthorization() }
    }

    /// The alarms of the calendar event, to set and remove.
    private var editableAlarmsSection: some View {
        Section {
            ReminderSelectionRows(model: model.calendarAlarms, subject: .event, defaultSwitchTitle: nil, calendar: calendar,
                                  calendarAlarmStart: start)
        } header: {
            Text("Hinweise im Kalender").foregroundStyle(.secondaryText)
        } footer: {
            Text("Antippen setzt oder entfernt. iOS meldet diese Hinweise selbst, auch in Apple Kalender. Ruhezeiten gelten dafür nicht.")
                .foregroundStyle(.secondaryText)
        }
    }

    /// The alarms of a calendar that Tagwerk cannot change: shown, with the reason.
    private var readOnlyAlarmsSection: some View {
        Section {
            ForEach(model.calendarAlarms.offsets, id: \.self) { offset in
                Text(ReminderText.describe(offset, subject: .event, isAllDay: model.calendarAlarms.isAllDay, locale: .current,
                                           calendar: calendar))
            }
            if model.calendarAlarms.offsets.isEmpty { Text("Keine").foregroundStyle(.secondaryText) }
        } header: {
            Label("Hinweise im Kalender (Apple)", systemImage: "alarm").foregroundStyle(.secondaryText)
        } footer: {
            if let reason = model.calendarAlarmsReadOnlyReason {
                Text(reason).foregroundStyle(.secondaryText)
            }
        }
    }

    /// The notifications of Tagwerk: they come from this device, so quiet hours and the focus filter apply to them. The list is
    /// written as a Tagwerk list, never as alarms of the calendar, so no `calendarAlarmStart` and no note on stored distances.
    @ViewBuilder
    private var notificationsSection: some View {
        if model.showsNotifications, let notifications = model.notifications {
            let quietContext: (anchor: Date, quietHours: QuietHours?) = (start, environment.settings.quietHours)
            Section {
                ReminderSelectionRows(model: notifications.list, subject: .event, defaultSwitchTitle: nil, calendar: calendar,
                                      quietContext: quietContext)
            } header: {
                Label("Tagwerk-Mitteilungen", systemImage: "bell").foregroundStyle(.secondaryText)
            } footer: {
                Text(notificationsFooter(for: notifications, quietContext: quietContext)).foregroundStyle(.secondaryText)
            }
        }
    }

    private func notificationsFooter(for notifications: EventNotificationModel,
                                     quietContext: (anchor: Date, quietHours: QuietHours?)) -> String {
        var parts = [String(localized: "Kommen als Mitteilung von Tagwerk, nur auf diesem Gerät. Ruhezeiten und Fokus-Filter gelten.")]
        if let note = ReminderSelectionRows.quietNote(model: notifications.list, quietContext: quietContext, calendar: calendar) {
            parts.append(note)
        }
        if environment.notifications.authorization == .denied {
            parts.append(String(localized: "Mitteilungen sind für Tagwerk ausgeschaltet."))
        }
        return parts.joined(separator: " ")
    }
}
