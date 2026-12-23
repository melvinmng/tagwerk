import SwiftUI
import TagwerkCore

/// Different working hours for one date, or a day off (design §11.2).
struct DayOverrideSheet: View {
    let day: PlanDay
    let calendar: Calendar
    let current: WorkHours?
    let onSave: (DayOverride?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isOff: Bool
    @State private var start: Date
    @State private var end: Date

    init(day: PlanDay, calendar: Calendar, current: WorkHours?, onSave: @escaping (DayOverride?) -> Void) {
        self.day = day
        self.calendar = calendar
        self.current = current
        self.onSave = onSave
        let base = day.startDate(in: calendar)
        let hours = current ?? WorkHours(startMinutes: 540, endMinutes: 1080)
        _isOff = State(initialValue: current == nil)
        _start = State(initialValue: base.addingTimeInterval(TimeInterval(hours.startMinutes * 60)))
        _end = State(initialValue: base.addingTimeInterval(TimeInterval(hours.endMinutes * 60)))
    }

    var body: some View {
        NavigationStack {
            Form {
                Label(day.startDate(in: calendar).formatted(date: .complete, time: .omitted), systemImage: "calendar")
                    .font(.headline)
                Toggle("Freier Tag", isOn: $isOff)
                if !isOff {
                    DatePicker("Beginn", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("Ende", selection: $end, displayedComponents: .hourAndMinute)
                    let duration = minutes(end) - minutes(start)
                    if duration > 0 {
                        LabeledContent("Dauer") {
                            Text(verbatim: CapacityText.duration(duration)).foregroundStyle(.secondaryText)
                        }
                    } else {
                        Label("Das Ende muss nach dem Beginn liegen.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.redText)
                    }
                }
                Section {
                    Button("Auf Wochenplan zurücksetzen") {
                        onSave(nil)
                        dismiss()
                    }
                }
            }
            .environment(\.calendar, calendar)
            .navigationTitle("Arbeitszeit an diesem Tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        onSave(isOff ? .off : .hours(WorkHours(startMinutes: minutes(start), endMinutes: minutes(end))))
                        dismiss()
                    }
                    .disabled(!isOff && minutes(end) <= minutes(start))
                }
            }
        }
        .formSheetPresentation()
    }

    private func minutes(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// Time and duration for a new block in the plan calendar.
struct BlockSheet: View {
    let task: TaskItem
    let day: PlanDay
    let calendar: Calendar
    let onCreate: (Date, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var minutes: Int?

    init(task: TaskItem, day: PlanDay, hours: WorkHours?, now: Date, minutes: Int, calendar: Calendar,
         onCreate: @escaping (Date, Int) -> Void) {
        self.task = task
        self.day = day
        self.calendar = calendar
        self.onCreate = onCreate
        _start = State(initialValue: suggestedBlockStart(on: day, hours: hours, minutes: minutes, now: now, calendar: calendar))
        _minutes = State(initialValue: minutes)
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(task.title).font(.headline)
                DatePicker("Beginn", selection: $start, displayedComponents: .hourAndMinute)
                EstimateField(minutes: $minutes)
                let end = start.addingTimeInterval(TimeInterval(minutes ?? 60) * 60)
                LabeledContent("Ende") {
                    Text(verbatim: end.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondaryText)
                }
                if minutes == nil {
                    Text("Ohne Angabe gelten 60 Minuten.").font(.footnote).foregroundStyle(.secondaryText)
                }
            }
            .environment(\.calendar, calendar)
            .navigationTitle("Zeitblock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("In Kalender") {
                        onCreate(start, minutes ?? 60)
                        dismiss()
                    }
                }
            }
        }
        .formSheetPresentation()
    }
}
