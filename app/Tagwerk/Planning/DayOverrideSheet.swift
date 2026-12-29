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
    @State private(set) var start: Date
    @State private(set) var end: Date

    init(day: PlanDay, calendar: Calendar, current: WorkHours?, onSave: @escaping (DayOverride?) -> Void) {
        self.day = day
        self.calendar = calendar
        self.current = current
        self.onSave = onSave
        let hours = current ?? WorkHours(startMinutes: 540, endMinutes: 1080)
        _isOff = State(initialValue: current == nil)
        _start = State(initialValue: day.date(wallMinutes: hours.startMinutes, calendar: calendar))
        _end = State(initialValue: day.date(wallMinutes: hours.endMinutes, calendar: calendar))
    }

    var body: some View {
        NavigationStack {
            Form {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "calendar")
                        .foregroundStyle(Color.accentColor)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: day.startDate(in: calendar).formatted(
                        Date.FormatStyle(date: .complete, time: .omitted, calendar: calendar, timeZone: calendar.timeZone)
                    ), style: .headline)
                }
                WrappingToggle("Freier Tag", isOn: $isOff)
                if !isOff {
                    DayTimePickerRow(title: "Beginn", date: $start)
                    DayTimePickerRow(title: "Ende", date: $end)
                    let duration = editedHours.minutes
                    if duration > 0 {
                        AdaptiveValueRow {
                            WrappingTextLabel(text: String(localized: "Dauer"))
                        } value: {
                            WrappingTextLabel(text: CapacityText.duration(duration), color: UIColor(Color.secondaryText), compact: true)
                        }
                        .accessibilityElement(children: .combine)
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
            .environment(\.timeZone, calendar.timeZone)
            .navigationTitle("Arbeitszeit an diesem Tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        onSave(isOff ? .off : .hours(editedHours))
                        dismiss()
                    }
                    .disabled(!isOff && editedHours.minutes == 0)
                }
            }
        }
        .formSheetPresentation(requiresFullHeight: true)
    }

    var editedHours: WorkHours {
        WorkHours(startMinutes: minutes(start), endMinutes: minutes(end))
    }

    private func minutes(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// Time and duration for a new block in the plan calendar.
struct BlockSheet: View {
    let task: TaskItem
    let model: PlanningModel
    private var calendar: Calendar { model.calendar }
    let onCreate: (Date, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var minutes: Int?

    init(task: TaskItem, day: PlanDay, hours: WorkHours?, now: Date, minutes: Int, model: PlanningModel,
         onCreate: @escaping (Date, Int) -> Void) {
        self.task = task
        self.model = model
        self.onCreate = onCreate
        _start = State(initialValue: suggestedBlockStart(on: day, hours: hours, minutes: minutes, now: now, calendar: model.calendar))
        _minutes = State(initialValue: minutes)
    }

    var body: some View {
        NavigationStack {
            Form {
                WrappingTextLabel(text: task.title, style: .headline)
                DayTimePickerRow(title: "Beginn", date: $start)
                EstimateField(minutes: $minutes)
                let end = start.addingTimeInterval(TimeInterval(minutes ?? 60) * 60)
                AdaptiveValueRow {
                    WrappingTextLabel(text: String(localized: "Ende"))
                } value: {
                    WrappingTextLabel(text: end.formatted(date: .abbreviated, time: .shortened),
                                      color: UIColor(Color.secondaryText), compact: true)
                }
                .accessibilityElement(children: .combine)
                if let warning = model.newBlockWarning(start: start, end: end) {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.orangeText)
                        .fixedSize(horizontal: false, vertical: true)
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

private struct DayTimePickerRow: View {
    let title: LocalizedStringResource
    @Binding var date: Date

    var body: some View {
        AdaptiveValueRow {
            WrappingTextLabel(text: String(localized: title))
                .accessibilityHidden(true)
        } value: {
            DatePicker(selection: $date, displayedComponents: .hourAndMinute) { Text(title) }
                .labelsHidden()
                .accessibilityLabel(Text(title))
                .frame(minHeight: 44)
        }
    }
}
