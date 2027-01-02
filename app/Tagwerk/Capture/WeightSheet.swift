import SwiftUI
import TagwerkCore

/// Enters or edits a body weight (decision KG1c): the last value is filled in, the step is 0.1 kg, the time can be changed, and
/// the body fat is a second field that the settings switch on (decision KG4b).
struct WeightSheet: View {
    let model: CaptureModel
    /// The entry that is edited; `nil` for a new one.
    let existing: WeightValue?
    /// Called after the entry was saved or deleted so the presenting view can refresh.
    var onSaved: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var submission = WeightSubmission()
    @State private var failure: WeightWriteFailure?
    @State private var kilograms: Double
    @State private var date: Date
    @State private var tracksBodyFat: Bool
    @State private var bodyFat: Double
    /// The value the sheet started with, so a late suggestion from Health never replaces something the user already typed.
    private let prefilled: Double

    init(model: CaptureModel, existing: WeightValue?, initialDate: Date? = nil, onSaved: @escaping () -> Void = {}) {
        self.model = model
        self.existing = existing
        self.onSaved = onSaved
        let latest = model.weights.latestOwn()
        let start = existing?.kilograms ?? latest?.kilograms ?? WeightRules.startKilograms
        prefilled = start
        _kilograms = State(initialValue: start)
        _date = State(initialValue: Self.startDate(existing: existing, initialDate: initialDate, now: model.currentDate))
        _tracksBodyFat = State(initialValue: existing?.bodyFatPercent != nil)
        _bodyFat = State(initialValue: existing?.bodyFatPercent ?? latest?.bodyFatPercent ?? 20)
    }

    static func startDate(existing: WeightValue?, initialDate: Date?, now: Date) -> Date {
        existing?.date ?? initialDate ?? now
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if existing == nil, model.weights.latestOwn()?.kilograms == kilograms {
                        Text("Letzter Wert übernommen").font(.subheadline)
                    }
                    ValueStepper("Gewicht", value: $kilograms, in: WeightRules.minimumKilograms...WeightRules.maximumKilograms,
                                 step: WeightRules.stepKilograms, kind: .decimal(fractionDigits: 1), unit: "kg") {
                        WeightFormat.kilograms($0)
                    }
                    .prominentValue()
                    .padding(.vertical, 8)
                    .listRowBackground(Color.teal.opacity(0.10))
                    .accessibilityIdentifier(AccessibilityID.Capture.weightField)
                    FormDateTimePicker(title: "Zeitpunkt", selection: $date, latest: model.currentDate.addingTimeInterval(60))
                    if model.settings.bodyFatEnabled {
                        Toggle("Körperfett", isOn: $tracksBodyFat)
                        if tracksBodyFat {
                            ValueStepper("Körperfettanteil", value: $bodyFat, in: WeightRules.minimumBodyFatPercent...WeightRules.maximumBodyFatPercent,
                                         step: WeightRules.stepBodyFatPercent, kind: .decimal(fractionDigits: 1), unit: "%") {
                                WeightFormat.bodyFat($0)
                            }
                        }
                    }
                } footer: {
                    Text("Für den Verlauf zählt die früheste Messung des Tages. Weitere Messungen am selben Tag bleiben in der Liste.")
                        .foregroundStyle(.secondaryText)
                }
                if let existing {
                    Section {
                        Button("Gewicht löschen", role: .destructive) {
                            guard submission.begin() else { return }
                            Task {
                                let result = await model.deleteWeight(existing)
                                if result == .saved {
                                    finish()
                                } else {
                                    submission.retryAfterFailure()
                                    failure = result == .conflict ? .conflict : .deletion
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Gewicht")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("\(WeightFormat.kilograms(kilograms)) sichern", systemImage: "checkmark", action: save)
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier(AccessibilityID.Capture.weightSave)
                }
            }
            .disabled(submission.busy)
            .interactiveDismissDisabled(submission.busy)
            .alert(item: $failure) { $0.alert }
            .task {
                // Without an own weight yet, a measurement of another app (a scale) is the better starting point than a fixed value.
                guard existing == nil, model.weights.latestOwn() == nil, kilograms == prefilled,
                      let known = await model.latestKnownKilograms() else { return }
                if !submission.attempted, kilograms == prefilled { kilograms = known }
            }
        }
        .formSheetPresentation(requiresFullHeight: existing != nil || model.settings.bodyFatEnabled)
    }

    private func finish() {
        dismiss()
        onSaved()
    }

    private func save() {
        guard submission.begin() else { return }
        // With the switch off the field is not shown, so an edit keeps the body fat the entry already has.
        let fat: Double? = model.settings.bodyFatEnabled ? (tracksBodyFat ? WeightRules.clampedBodyFat(bodyFat) : nil)
                                                         : existing?.bodyFatPercent
        let value = WeightValue(id: existing?.id ?? submission.newID, date: date, kilograms: WeightRules.clamped(kilograms), bodyFatPercent: fat)
        Task {
            let result = await model.saveWeight(value, original: existing, onCommitted: finish)
            if result != .saved {
                submission.retryAfterFailure()
                failure = result == .conflict ? .conflict : .save
            }
        }
    }
}

enum WeightWriteFailure: Identifiable {
    case save, deletion, conflict

    var id: Self { self }

    var alert: Alert {
        switch self {
        case .save:
            Alert(title: Text("Speichern fehlgeschlagen. Bitte erneut versuchen."))
        case .deletion:
            Alert(title: Text("Löschen fehlgeschlagen. Bitte erneut versuchen."))
        case .conflict:
            Alert(title: Text("Die Messung wurde inzwischen geändert oder gelöscht. Öffne sie erneut, falls sie noch vorhanden ist."))
        }
    }
}
