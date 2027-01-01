import SwiftUI
import TagwerkCore

/// Previews a single block on another day and commits only the confirmed interval.
struct BlockDaySheet: View {
    let block: CalendarEvent
    let model: PlanningModel
    let onMoved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var isSaving = false
    @State private var saveError: String?

    init(block: CalendarEvent, model: PlanningModel, onMoved: @escaping () -> Void = {}) {
        self.block = block
        self.model = model
        self.onMoved = onMoved
        _date = State(initialValue: model.calendar.startOfDay(for: block.start))
    }

    var body: some View {
        NavigationStack {
            let calendar = model.calendar
            let target = model.movedBlockInterval(block, on: PlanDay(date: date, calendar: calendar))
            let schedule = EventScheduleText(start: target.start, end: target.end, allDay: false, calendar: calendar)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    WrappingTextLabel(text: block.title, style: .headline)
                    HStack(alignment: .top) {
                        Image(systemName: "calendar")
                            .foregroundStyle(Color.accentColor)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .accessibilityHidden(true)
                        WrappingTextLabel(text: "\(schedule.date) · \(schedule.time)", identifier: "moveBlock.preview")
                    }
                    WrappingTextLabel(text: CapacityText.duration(Int(target.duration / 60)), style: .subheadline,
                                      color: UIColor(Color.secondaryText))
                    if let warning = model.movedBlockWarning(block, at: target) {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.subheadline)
                                .foregroundStyle(Color.orangeText)
                                .accessibilityHidden(true)
                            WrappingTextLabel(text: warning, style: .subheadline, color: UIColor(Color.orangeText),
                                              identifier: "moveBlock.warning", bold: true)
                        }
                    }
                    if let saveError {
                        WrappingTextLabel(text: saveError, color: UIColor(Color.redText))
                    }
                    WrappingRowLayout(spacing: 8) {
                        Button("Morgen") { date = model.planDay(for: .tomorrow).startDate(in: calendar) }
                        Button("Nächster Montag") { date = model.planDay(for: .nextMonday).startDate(in: calendar) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    DatePicker("Tag", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.compact)
                }
                .padding()
                .disabled(isSaving)
            }
            .environment(\.calendar, calendar)
            .environment(\.timeZone, calendar.timeZone)
            .navigationTitle("Auf anderen Tag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                        .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Verschieben", systemImage: "checkmark") { save(target) }
                        .labelStyle(.iconOnly)
                        .accessibilityLabel("Verschieben")
                        .accessibilityShowsLargeContentViewer()
                        .disabled(isSaving)
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
    }

    private func save(_ target: DateInterval) {
        guard !isSaving else { return }
        AppTelemetry.client.record(.planningBlock)
        isSaving = true
        saveError = nil
        Task {
            do {
                try await model.moveBlockReportingErrors(block, to: target)
                dismiss()
                onMoved()
            } catch {
                if case TaskWriteError.notFound = error {
                    saveError = String(localized: "Diesen Termin gibt es nicht mehr.")
                } else {
                    saveError = TaskListModel.message(for: error)
                }
                isSaving = false
            }
        }
    }
}
