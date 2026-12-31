import SwiftUI
import TagwerkCore

/// Different working hours for one date, or a day off (design §11.2).
struct DayOverrideSheet: View {
    let day: PlanDay
    let calendar: Calendar
    let regularHours: WorkHours?
    let hasOverride: Bool
    let onSave: (DayOverride?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var isOff: Bool
    @State private(set) var start: Date
    @State private(set) var end: Date

    init(day: PlanDay, model: PlanningModel, onSave: @escaping (DayOverride?) -> Void) {
        self.init(day: day, calendar: model.calendar, schedule: model.settings.weekSchedule,
                  dayOverride: model.planStore.override(on: day), onSave: onSave)
    }

    init(day: PlanDay, calendar: Calendar, schedule: WeekSchedule, dayOverride: DayOverride?,
         onSave: @escaping (DayOverride?) -> Void) {
        self.day = day
        self.calendar = calendar
        regularHours = schedule.hoursByWeekday[day.weekday(in: calendar)]
        hasOverride = dayOverride != nil
        let current = TagwerkCore.workHours(on: day, schedule: schedule,
                                            overrides: dayOverride.map { [day: $0] } ?? [:], calendar: calendar)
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
                    WrappingTextLabel(text: weeklySummary)
                    WrappingTextLabel(text: hasOverride
                        ? String(localized: "Tagesausnahme gespeichert")
                        : String(localized: "Keine Tagesausnahme gespeichert"),
                        style: .footnote, color: UIColor(Color.secondaryText))
                    Button("Auf Wochenplan zurücksetzen") {
                        onSave(nil)
                        dismiss()
                    }
                    .disabled(!hasOverride)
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
                        AppTelemetry.client.record(.planningWorkday)
                        onSave(isOff ? .off : .hours(editedHours))
                        dismiss()
                    }
                    .disabled(!isOff && editedHours.minutes == 0)
                }
            }
        }
        .formSheetPresentation(requiresFullHeight: true)
    }

    private var weeklySummary: String {
        let weekday = day.startDate(in: calendar).formatted(
            Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide)
        )
        let hours: String
        if let regularHours {
            let start = DateText.time(minutes: regularHours.startMinutes, calendar: calendar)
            let end = DateText.time(minutes: regularHours.endMinutes, calendar: calendar)
            hours = "\(start)–\(end)"
        } else {
            hours = String(localized: "Freier Tag")
        }
        return String(localized: "Wochenplan für \(weekday): \(hours)")
    }

    var editedHours: WorkHours {
        WorkHours(startMinutes: minutes(start), endMinutes: minutes(end))
    }

    private func minutes(_ date: Date) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

struct BlockTiming {
    let start: Date
    let minutes: Int
    let end: Date

    init(start: Date, minutes: Int?) {
        self.start = start
        self.minutes = minutes ?? 60
        end = start.addingTimeInterval(TimeInterval(self.minutes) * 60)
    }

    func exceeds(_ due: DueDate?, calendar: Calendar) -> Bool {
        guard let due else { return false }
        let date = due.startDate(in: calendar)
        if due.hasTime { return end > date }
        // A date-only deadline includes the whole local day, even across a clock change.
        guard let day = calendar.dateInterval(of: .day, for: date) else { return false }
        return end > day.end
    }
}

struct BlockSheetDraft {
    var start: Date
    var minutes: Int?
    private(set) var isSaving = false
    private(set) var errorMessage: String?

    init(start: Date, minutes: Int?) {
        self.start = start
        self.minutes = minutes
    }

    var timing: BlockTiming { BlockTiming(start: start, minutes: minutes) }

    /// Reserve the write synchronously, before the button launches its task.
    mutating func beginSave() -> BlockTiming? {
        guard !isSaving else { return nil }
        isSaving = true
        errorMessage = nil
        return timing
    }

    /// Keep a successful draft locked through the dismissal animation.
    mutating func finishSave(_ result: PlanningModel.BlockCreationResult) -> Bool {
        switch result {
        case .created:
            return true
        case .failed(let message):
            errorMessage = message
            isSaving = false
            return false
        }
    }
}

/// Time and duration for a new block in the plan calendar.
struct BlockSheet: View {
    let task: TaskItem
    let model: PlanningModel
    private var calendar: Calendar { model.calendar }
    let onCreate: @MainActor (Date, Int) async -> PlanningModel.BlockCreationResult
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BlockSheetDraft

    init(task: TaskItem, day: PlanDay, hours: WorkHours?, now: Date, minutes: Int, model: PlanningModel,
         onCreate: @escaping @MainActor (Date, Int) async -> PlanningModel.BlockCreationResult) {
        self.task = task
        self.model = model
        self.onCreate = onCreate
        let start = suggestedBlockStart(on: day, hours: hours, minutes: minutes, now: now, calendar: model.calendar)
        _draft = State(initialValue: BlockSheetDraft(start: start, minutes: minutes))
    }

    var body: some View {
        let timing = draft.timing
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, calendar: calendar, timeZone: calendar.timeZone)
        NavigationStack {
            Form {
                if let message = draft.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Color.redText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                WrappingTextLabel(text: task.title, style: .headline)
                DayTimePickerRow(title: "Beginn", date: $draft.start)
                EstimateField(minutes: $draft.minutes)
                AdaptiveValueRow {
                    WrappingTextLabel(text: String(localized: "Ende"))
                } value: {
                    WrappingTextLabel(text: timing.end.formatted(style),
                                      color: UIColor(Color.secondaryText), compact: true)
                }
                .accessibilityElement(children: .combine)
                if let due = task.due, timing.exceeds(due, calendar: calendar) {
                    let dueStyle = Date.FormatStyle(date: .abbreviated, time: due.hasTime ? .shortened : .omitted,
                                                    calendar: calendar, timeZone: calendar.timeZone)
                    let deadline = due.startDate(in: calendar).formatted(dueStyle)
                    Label("Dieser Zeitblock endet nach der Aufgabenfrist (\(deadline)).", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.redText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let warning = model.newBlockWarning(start: draft.start, end: timing.end) {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(Color.orangeText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if draft.minutes == nil {
                    Text("Ohne Angabe gelten 60 Minuten.").font(.footnote).foregroundStyle(.secondaryText)
                }
            }
            .disabled(draft.isSaving)
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
            .navigationTitle("Zeitblock")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        guard !draft.isSaving else { return }
                        dismiss()
                    }
                    .disabled(draft.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("In Kalender") {
                        guard let request = draft.beginSave() else { return }
                        Task {
                            let result = await onCreate(request.start, request.minutes)
                            if draft.finishSave(result) { dismiss() }
                        }
                    }
                    .disabled(draft.isSaving)
                }
            }
        }
        .interactiveDismissDisabled(draft.isSaving)
        .formSheetPresentation(requiresFullHeight: draft.errorMessage != nil)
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
