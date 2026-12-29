import SwiftUI
import RemindersKit

struct EventTimeFields: View {
    @Binding var draft: EventDraft
    let calendar: Calendar

    private var start: Binding<Date> {
        Binding(get: { draft.start }, set: { date in
            if draft.isAllDay {
                let days = calendar.dateComponents([.day], from: draft.start, to: draft.end).day ?? 1
                draft.start = calendar.startOfDay(for: date)
                draft.end = calendar.date(byAdding: .day, value: max(1, days), to: draft.start) ?? draft.end
            } else {
                draft.moveStart(to: date)
            }
        })
    }

    /// The file and EventKit use an exclusive end. Show the last included day instead.
    private var end: Binding<Date> {
        if !draft.isAllDay { return $draft.end }
        return Binding(get: { calendar.startOfDay(for: draft.end.addingTimeInterval(-1)) }, set: { date in
            draft.end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) ?? draft.end
        })
    }

    var body: some View {
        FormDateTimePicker(title: "Beginn", selection: start, includesTime: !draft.isAllDay)
            .datePickerStyle(.compact)
        FormDateTimePicker(title: "Ende", selection: end, includesTime: !draft.isAllDay)
            .datePickerStyle(.compact)
            .accessibilityIdentifier(AccessibilityID.EventEdit.endDate, isEnabled: draft.isAllDay)
        if draft.end <= draft.start {
            Text("Das Ende muss nach dem Beginn liegen.").foregroundStyle(Color.orangeText)
        }
    }
}
