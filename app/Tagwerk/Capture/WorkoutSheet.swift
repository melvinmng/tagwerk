import SwiftUI
import TagwerkCore

/// A manual workout (mockup E5a): type, duration, start, optional calories.
struct WorkoutSheet: View {
    let model: CaptureModel
    let existing: WorkoutValue?
    /// Values from Siri ("Training erfassen"); the user still confirms with "Sichern".
    var initialActivity: WorkoutActivity? = nil
    var initialMinutes: Int? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var activity: WorkoutActivity = .strength
    @State private var minutes = 45
    @State private var start = Date()
    @ScaledMetric(relativeTo: .body) private var energyWidth: CGFloat = 88
    @State private var kilocaloriesText = ""
    @State private var prepared = false
    @State private var workoutID = UUID().uuidString
    @State private var saving = false

    var body: some View {
        let energy = WorkoutEnergyInput(kilocaloriesText, locale: locale)
        let energyError = energy.error
        NavigationStack {
            Form {
                Section {
                    let end = start.addingTimeInterval(Double(minutes) * 60)
                    FormChoiceRow(title: "Art", selection: $activity, options: WorkoutActivity.allCases,
                                  symbol: \.symbolName, name: \.displayName)
                    ValueStepper("Dauer", value: $minutes, in: 5...300, step: 5, kind: .durationMinutes, unit: "min") {
                        IntakeFormat.duration(minutes: $0)
                    }
                    .prominentValue()
                    .listRowBackground(Color.teal.opacity(0.1))
                    FormDateTimePicker(title: "Beginn", selection: $start, latest: model.currentDate)
                    AdaptiveValueRow {
                        WrappingTextLabel(text: String(localized: "Ende"))
                    } value: {
                        WrappingRowLayout(spacing: 6) {
                            if !Calendar.current.isDate(start, inSameDayAs: end) { Text(end, style: .date) }
                            Text(end, style: .time).monospacedDigit()
                        }
                        .foregroundStyle(.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Aus der Dauer berechnet")
                    AdaptiveValueRow {
                        WrappingTextLabel(text: String(localized: "Kalorien (optional)"))
                            .accessibilityHidden(true)
                    } value: {
                        HStack(spacing: 6) {
                            TextField("–", text: $kilocaloriesText, prompt: Text("–").foregroundStyle(.secondaryText))
                                .keyboardType(.decimalPad)
                                .keyboardDoneButton()
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: energyWidth, minHeight: 44)
                                .accessibilityLabel("Kalorien (optional)")
                                .accessibilityHint(Text(verbatim: energyError ?? ""))
                            Text("kcal")
                                .foregroundStyle(.secondaryText)
                                .fixedSize(horizontal: true, vertical: false)
                                .accessibilityHidden(true)
                        }
                    }
                    if let energyError {
                        WrappingTextLabel(text: energyError, style: .footnote, color: UIColor(Color.orangeText))
                    }
                } footer: {
                    WrappingTextLabel.footnote("Der Beginn ist so vorbelegt, dass das Training jetzt endet. Tagwerk schätzt keinen Verbrauch; ein leeres Feld bleibt leer.")
                }
                if let warning = model.overlapWarning(start: start, minutes: minutes) {
                    Section {
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orangeText)
                            .font(.subheadline)
                    }
                }
                if let existing, let id = UUID(uuidString: existing.id) {
                    Section {
                        Button("Training löschen", role: .destructive) {
                            Task {
                                await model.delete(id)
                                dismiss()
                            }
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Training")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        guard prepared, !saving, energyError == nil else { return }
                        saving = true
                        let workout = makeWorkout(kilocalories: energy.kilocalories)
                        let isNew = existing == nil
                        Task { await model.saveWorkout(workout, isNew: isNew) }
                        dismiss()
                    }
                    .disabled(!prepared || saving || energyError != nil)
                }
            }
            .onAppear(perform: prepare)
            .onChange(of: energyError) { _, error in
                if let error { AccessibilityNotification.Announcement(error).post() }
            }
        }
    }

    private func prepare() {
        guard !prepared else { return }
        prepared = true
        if let existing {
            workoutID = existing.id
            activity = existing.activity
            minutes = existing.minutes
            start = existing.start
            kilocaloriesText = WorkoutEnergyInput.editingText(existing.kilocalories, locale: locale)
        } else {
            let defaults = model.workoutDefaults
            activity = initialActivity ?? defaults.activity
            minutes = initialMinutes ?? defaults.minutes
            start = model.entryDate.addingTimeInterval(TimeInterval(-minutes * 60))
        }
    }

    /// The ID is fixed per sheet, so a second tap can never create a second workout.
    private func makeWorkout(kilocalories: Double?) -> WorkoutValue {
        WorkoutValue(id: workoutID, activity: activity, start: start, minutes: minutes,
                     kilocalories: kilocalories, sourceName: nil, isOwn: true)
    }
}
