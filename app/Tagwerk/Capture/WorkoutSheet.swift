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
    @State private var activity: WorkoutActivity = .strength
    @State private var minutes = 45
    @State private var start = Date()
    @ScaledMetric(relativeTo: .body) private var energyWidth: CGFloat = 88
    @State private var kilocaloriesText = ""
    @State private var prepared = false
    @State private var workoutID = UUID().uuidString
    @State private var saving = false

    var body: some View {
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
                                .keyboardType(.numberPad)
                                .keyboardDoneButton()
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: energyWidth, minHeight: 44)
                                .accessibilityLabel("Kalorien (optional)")
                            Text("kcal").foregroundStyle(.secondaryText)
                        }
                    }
                } footer: {
                    WrappingTextLabel.footnote("Der Beginn ist so vorbelegt, dass das Training jetzt endet. Tagwerk schätzt keinen Verbrauch; ein leeres Feld bleibt leer.")
                }
                if let warning = model.overlapWarning(start: start, minutes: minutes, excluding: existing?.id) {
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
                        guard !saving else { return }
                        saving = true
                        let workout = makeWorkout()
                        let isNew = existing == nil
                        Task { await model.saveWorkout(workout, isNew: isNew) }
                        dismiss()
                    }
                    .disabled(saving)
                }
            }
            .onAppear(perform: prepare)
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
            kilocaloriesText = existing.kilocalories.map { String(Int($0.rounded())) } ?? ""
        } else {
            let defaults = model.workoutDefaults
            activity = initialActivity ?? defaults.activity
            minutes = initialMinutes ?? defaults.minutes
            start = model.entryDate.addingTimeInterval(TimeInterval(-minutes * 60))
        }
    }

    /// The ID is fixed per sheet, so a second tap can never create a second workout.
    private func makeWorkout() -> WorkoutValue {
        let kilocalories = Double(kilocaloriesText.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        return WorkoutValue(id: workoutID, activity: activity, start: start, minutes: minutes,
                            kilocalories: kilocalories, sourceName: nil, isOwn: true)
    }
}
