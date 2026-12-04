import SwiftUI
import TagwerkCore

/// The page "Erinnerungen" of the detail sheet of an event or time block (plan KE1b): the calendar alarms as a selection list.
/// It opens as a page of the navigation stack of the sheet and changes only the edit state; the sheet writes it when the page
/// is left. A second section for notifications of Tagwerk is added here later as another `Section`.
struct EventReminderPage: View {
    let model: EventReminderModel
    var calendar: Calendar = .tagwerk
    /// The start of the event or block: a reminder at a time of day is stored as a distance to it.
    let start: Date

    var body: some View {
        Form {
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
        .navigationTitle("Erinnerungen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
