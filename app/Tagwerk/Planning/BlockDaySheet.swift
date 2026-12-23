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
            let calendar = model.calendar
            let parts = calendar.dateComponents([.hour, .minute], from: block.start)
            let wallStart = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            let targetDay = PlanDay(date: date, calendar: calendar)
            let targetElapsedStart = targetDay.elapsedMinutes(forWallMinutes: wallStart, calendar: calendar)
            let target = model.movedBlockInterval(block, toStartMinutes: targetElapsedStart, on: targetDay)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    WrappingTextLabel(text: block.title, style: .headline)
                    Label {
                        WrappingTextLabel(text: (target.start..<target.end).formatted(date: .abbreviated, time: .shortened))
                    } icon: {
                        Image(systemName: "calendar")
                            .foregroundStyle(Color.accentColor)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                    WrappingTextLabel(text: CapacityText.duration(Int(target.duration / 60)), style: .subheadline,
                                      color: UIColor(Color.secondaryText))
                    DatePicker("Tag", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                }.padding()
            }
            .environment(\.calendar, calendar)
            .navigationTitle("Auf anderen Tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Verschieben", systemImage: "checkmark") {
                        Task { await model.moveBlock(block, toStartMinutes: targetElapsedStart, on: targetDay) }
                        dismiss()
                        onMoved()
                    }
                    .labelStyle(.iconOnly)
                    .accessibilityShowsLargeContentViewer()
                }
            }
        }
    }
}
