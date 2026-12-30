import SwiftUI
import TagwerkCore

/// The page "Erinnerungen" of the detail sheet of an event or time block (plan KE1b, KE4b). It opens as a page of the navigation
/// stack of the sheet and changes only the edit state; the sheet writes it when the page is left.
///
/// An event the user can change shows the alarms of its calendar as a selection list. An event of a read-only calendar and an
/// invitation cannot take alarms from Tagwerk: the page offers notifications of Tagwerk instead and shows the alarms of the
/// calendar read-only. A changeable event shows the notification section as well while it still has a list of its own.
///
/// A deadline event shows the two lists of a deadline instead (plan A4): the notifications of the deadline with the switch for
/// the default, the alarms of the calendar (changeable or read-only) and a box for reminders that fire in the same minute.
struct EventReminderPage: View {
    let model: EventReminderModel
    var calendar: Calendar = .tagwerk
    /// The start of the event or block: a reminder at a time of day is stored as a distance to it.
    private var start: Date { model.event.start }
    @Environment(AppEnvironment.self) private var environment

    @Environment(\.dynamicTypeSize) private var typeSize

    private func reminderHeader(_ title: LocalizedStringResource, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol).foregroundStyle(.secondaryText).accessibilityHidden(true)
            }
            WrappingTextLabel(text: String(localized: title), style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    var body: some View {
        Form {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.event.title).font(.headline)
                if model.calendarAlarms.isAllDay {
                    Text("Ganztägig · \(start.formatted(date: .abbreviated, time: .omitted))")
                } else {
                    Text(start.formatted(date: .abbreviated, time: .shortened))
                }
            }
            .accessibilityElement(children: .combine)
            if let deadline = model.deadline {
                deadlineSections(deadline)
            } else if model.canEditCalendarAlarms {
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

    /// The lists of a deadline: notifications of Tagwerk, alarms of the calendar, and the reminders that would come twice.
    @ViewBuilder
    private func deadlineSections(_ deadline: DeadlineReminderModel) -> some View {
        let quietContext: (anchor: Date, quietHours: QuietHours?) = (start, environment.settings.quietHours)
        let matches = ReminderDuplicates.find(tagwerk: deadline.list.displayed, calendarAlarms: deadline.calendarAlarms.offsets,
                                             anchor: start, isAllDay: deadline.calendarAlarms.isAllDay, calendar: calendar)
        let alarms = ReminderDuplicates.find(tagwerk: deadline.calendarAlarms.offsets, calendarAlarms: deadline.list.displayed,
                                            anchor: start, isAllDay: deadline.calendarAlarms.isAllDay, calendar: calendar)
        let duplicateAlarms = Set(alarms.map(\.offset))
        if !matches.isEmpty {
            let count = Set(matches.map { Int(floor($0.fire.timeIntervalSince1970 / 60)) }).count
            DisclosureGroup {
                ForEach(Array(matches.enumerated()), id: \.offset) { _, duplicate in
                    Text(ReminderDuplicates.notice(duplicate, subject: .deadline, isAllDay: deadline.calendarAlarms.isAllDay,
                                                   locale: .current, calendar: calendar))
                }
            } label: {
                Label("Doppelte Zeitpunkte · \(count)", systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
            }
        }
        Section {
            ReminderSelectionRows(model: deadline.list, subject: .deadline, measuresUsage: true, calendar: calendar, quietContext: quietContext,
                                  duplicateOffsets: Set(matches.map(\.offset)))
        } header: {
            reminderHeader("Tagwerk-Mitteilungen", symbol: "bell")
        } footer: {
            let base = String(localized: "Kommen als Mitteilung von Tagwerk. Ruhezeiten und Fokus-Filter gelten.")
            if let note = ReminderSelectionRows.quietNote(model: deadline.list, quietContext: quietContext, calendar: calendar) {
                WrappingTextLabel(text: base + " " + note, style: .footnote, color: UIColor(Color.secondaryText))
            } else {
                WrappingTextLabel(text: base, style: .footnote, color: UIColor(Color.secondaryText))
            }
        }
        Section {
            if deadline.canEditCalendarAlarms {
                ReminderSelectionRows(model: deadline.calendarAlarms, subject: .deadline, measuresUsage: true, defaultSwitchTitle: nil,
                                      customTitle: "Hinweis hinzufügen", calendar: calendar, calendarAlarmStart: start,
                                      duplicateOffsets: duplicateAlarms)
            } else {
                ForEach(deadline.calendarAlarms.offsets, id: \.self) { offset in
                    Text(ReminderText.describe(offset, subject: .deadline, isAllDay: deadline.calendarAlarms.isAllDay, locale: .current,
                                               calendar: calendar))
                    if duplicateAlarms.contains(offset) {
                        Label("Doppelte Meldung", systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
                    }
                }
                if deadline.calendarAlarms.offsets.isEmpty { Text("Keine").foregroundStyle(.secondaryText) }
            }
        } header: {
            reminderHeader("Hinweise im Kalender (Apple)", symbol: "alarm")
        } footer: {
            if let reason = deadline.calendarAlarmsReadOnlyReason {
                WrappingTextLabel(text: reason, style: .footnote, color: UIColor(Color.secondaryText))
            } else {
                Text("Gehören zum Kalendertermin und erscheinen auf allen Geräten. Ruhezeiten gelten dafür nicht.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    /// The alarms of the calendar event, to set and remove.
    private var editableAlarmsSection: some View {
        Section {
            ReminderSelectionRows(model: model.calendarAlarms, subject: .event, measuresUsage: true, defaultSwitchTitle: nil, calendar: calendar,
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
            reminderHeader("Hinweise im Kalender (Apple)", symbol: "alarm")
        } footer: {
            if let reason = model.calendarAlarmsReadOnlyReason {
                WrappingTextLabel(text: reason, style: .footnote, color: UIColor(Color.secondaryText))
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
                ReminderSelectionRows(model: notifications.list, subject: .event, measuresUsage: true, defaultSwitchTitle: nil, calendar: calendar,
                                      quietContext: quietContext)
            } header: {
                reminderHeader("Tagwerk-Mitteilungen", symbol: "bell")
            } footer: {
                WrappingTextLabel(text: notificationsFooter(for: notifications, quietContext: quietContext), style: .footnote, color: UIColor(Color.secondaryText))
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
