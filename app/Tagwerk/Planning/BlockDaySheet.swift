import SwiftUI
import TagwerkCore

/// Picks another day for a block; time of day and length stay.
struct BlockDaySheet: View {
    let block: CalendarEvent
    let model: PlanningModel
    /// Called after "Verschieben": the block left the day, so the sheet that showed it closes too.
    var onMoved: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(block: CalendarEvent, model: PlanningModel, onMoved: @escaping () -> Void = {}) {
        self.block = block
        self.model = model
        self.onMoved = onMoved
        _date = State(initialValue: block.start)
    }

    var body: some View {
        NavigationStack {
            DatePicker("Tag", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .environment(\.calendar, model.calendar)
                .padding()
                .navigationTitle("Auf anderen Tag")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Verschieben") {
                            let calendar = model.calendar
                            let parts = calendar.dateComponents([.hour, .minute], from: block.start)
                            let wallStart = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                            let targetDay = PlanDay(date: date, calendar: calendar)
                            let targetElapsedStart = targetDay.elapsedMinutes(forWallMinutes: wallStart, calendar: calendar)
                            Task { await model.moveBlock(block, toStartMinutes: targetElapsedStart, on: targetDay) }
                            dismiss()
                            onMoved()
                        }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }
}
