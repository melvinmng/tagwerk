import SwiftUI
import TagwerkCore

/// "Geplant" in the task editor (mockup C4): working day, time blocks with start and length, delete and add.
/// The effort of recurring reminders sits with the other fields of the editor (design §13.15 R1).
struct PlannedSection: View {
    @Binding var edit: PlannedEdit
    let calendar: Calendar
    let today: PlanDay
    let isRecurring: Bool
    let onShowDay: ((PlanDay) -> Void)?
    /// Start for a new block on a day: next full hour within working hours (design §13).
    let suggestedMinutes: Int
    let suggestedStart: (PlanDay) -> Date

    var body: some View {
        Section {
            Toggle("Arbeitstag", isOn: hasDay)
            if let day = edit.day {
                DatePicker("Tag", selection: dayDate, displayedComponents: .date)
                    .environment(\.calendar, calendar)
                if let onShowDay {
                    Button("Zum Tag in „Planen“ ›") { onShowDay(day) }
                }
                if edit.day != edit.originalDay, edit.blocks.contains(where: { !$0.isDeleted }) {
                    Toggle("Zeitblöcke mitverschieben", isOn: $edit.moveBlocks)
                }
            }
            ForEach($edit.blocks) { $block in
                VStack(alignment: .leading, spacing: 8) {
                    interval(block.start, minutes: block.minutes)
                    if block.isDeleted {
                        Text("Zum Löschen markiert").foregroundStyle(.redText)
                        Button("Zurückholen") { block.isDeleted = false }.buttonStyle(.bordered)
                    } else {
                        fields("Zeitblock", start: $block.start, minutes: $block.minutes)
                        Button("Zeitblock löschen", role: .destructive) { block.isDeleted = true }.buttonStyle(.borderless)
                    }
                }
            }
            ForEach($edit.newBlocks) { $block in
                let id = block.id
                VStack(alignment: .leading, spacing: 8) {
                    interval(block.start, minutes: block.minutes)
                    fields("Neuer Zeitblock", start: $block.start, minutes: $block.minutes)
                    Button("Entfernen", role: .destructive) {
                        edit.newBlocks.removeAll { $0.id == id }
                    }.buttonStyle(.borderless)
                }
            }
            Button("Zeitblock hinzufügen") {
                let day = edit.day ?? today
                edit.newBlocks.append(PlannedEdit.NewBlock(start: suggestedStart(day), minutes: suggestedMinutes))
            }
        } header: {
            Text("Geplant")
        } footer: {
            Text("Gilt mit „Sichern“. Der Arbeitstag ändert nur die Planung in Tagwerk, nicht die Fälligkeit.")
        }
    }

    private func interval(_ start: Date, minutes: Int) -> some View {
        let end = start.addingTimeInterval(TimeInterval(minutes * 60))
        return Text((start..<end).formatted(date: .abbreviated, time: .shortened)).font(.headline)
    }

    @ViewBuilder private func fields(_ title: LocalizedStringKey, start: Binding<Date>, minutes: Binding<Int>) -> some View {
        DatePicker(title, selection: start, displayedComponents: [.date, .hourAndMinute])
            .environment(\.calendar, calendar)
        ValueStepper("Dauer", value: minutes, in: 15...720, step: 15, kind: .durationMinutes, unit: "min",
                     display: CapacityText.duration)
    }

    private var hasDay: Binding<Bool> {
        Binding(get: { edit.day != nil },
                set: { edit.day = $0 ? (edit.originalDay ?? today) : nil })
    }

    private var dayDate: Binding<Date> {
        Binding(get: { (edit.day ?? today).startDate(in: calendar) },
                set: { edit.day = PlanDay(date: $0, calendar: calendar) })
    }
}
