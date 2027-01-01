import SwiftUI
import TagwerkCore

/// A manual workout with editable start and end times and optional calories.
struct WorkoutSheet: View {
    let model: CaptureModel
    @State private var existing: WorkoutValue?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: WorkoutDraft
    @State private var original: WorkoutDraft
    @State private var showsDiscardConfirmation = false
    @ScaledMetric(relativeTo: .body) private var energyWidth: CGFloat = 88
    @State private var saving = false
    @State private var showsConflict = false

    /// Siri can prefill the activity and duration. The user still confirms the workout.
    init(model: CaptureModel, existing: WorkoutValue?, initialActivity: WorkoutActivity? = nil, initialMinutes: Int? = nil, locale: Locale = .current) {
        let draft = WorkoutDraft(model: model, existing: existing, initialActivity: initialActivity,
                                 initialMinutes: initialMinutes, locale: locale)
        self.init(model: model, existing: existing, draft: draft)
    }

    init(model: CaptureModel, newDraft: WorkoutDraft) {
        self.init(model: model, existing: nil, draft: newDraft)
    }

    private init(model: CaptureModel, existing: WorkoutValue?, draft: WorkoutDraft) {
        self.model = model
        _existing = State(initialValue: existing)
        // Preserve the opening values when SwiftUI rebuilds the sheet with a later clock reading.
        _original = State(initialValue: draft)
        _draft = State(initialValue: draft)
    }

    var body: some View {
        let hasChanges = draft.hasChanges(from: original)
        let energyError = draft.energy.error
        let now = model.currentDate
        let startError = draft.startError(at: now)
        let isValid = energyError == nil && startError == nil
        NavigationStack {
            Form {
                Section {
                    FormChoiceRow(title: "Art", selection: $draft.activity, options: WorkoutActivity.allCases,
                                  symbol: \.symbolName, name: \.displayName)
                    ValueStepper("Dauer", value: $draft.minutes, in: 5...300, step: 5, kind: .durationMinutes, unit: "min") {
                        IntakeFormat.duration(minutes: $0)
                    }
                    .prominentValue()
                    .listRowBackground(Color.teal.opacity(0.1))
                    // Keep calculated times visible even when they exceed the manual entry limit.
                    FormDateTimePicker(title: "Beginn", selection: $draft.start, latest: max(now, draft.start),
                                       identifier: AccessibilityID.Capture.workoutStart)
                        .accessibilityHint(draft.keepsProposedEnd
                                           ? Text("Aus Ende und Dauer berechnet")
                                           : Text("Bleibt bei Daueränderungen gleich"))
                    FormDateTimePicker(title: "Ende", selection: $draft.end, latest: max(now, draft.end),
                                       identifier: AccessibilityID.Capture.workoutEnd)
                        .accessibilityHint(draft.keepsProposedEnd
                                           ? Text("Bleibt bei Daueränderungen gleich")
                                           : Text("Aus Beginn und Dauer berechnet"))
                    if let startError {
                        WrappingTextLabel(text: startError, style: .footnote, color: UIColor(Color.orangeText))
                    }
                    AdaptiveValueRow {
                        WrappingTextLabel(text: String(localized: "Kalorien (optional)"))
                            .accessibilityHidden(true)
                    } value: {
                        HStack(spacing: 6) {
                            TextField("–", text: $draft.kilocaloriesText, prompt: Text("–").foregroundStyle(.secondaryText))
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
                    VStack(alignment: .leading, spacing: 4) {
                        if draft.keepsProposedEnd {
                            WrappingTextLabel.footnote("Wenn du die Dauer änderst, bleibt das Ende gleich.")
                        } else {
                            WrappingTextLabel.footnote("Wenn du die Dauer änderst, bleibt der Beginn gleich.")
                        }
                        WrappingTextLabel.footnote("Tagwerk schätzt keinen Verbrauch. Ein leeres Feld bleibt leer.")
                    }
                }
                if let warning = model.overlapWarning(start: draft.start, minutes: draft.minutes, excluding: existing?.id) {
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
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if hasChanges {
                            showsDiscardConfirmation = true
                        } else {
                            dismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        guard !saving, isValid else { return }
                        saving = true
                        let workout = draft.value
                        Task {
                            if await model.saveWorkout(workout, original: existing) {
                                dismiss()
                            } else {
                                saving = false
                                showsConflict = true
                            }
                        }
                    }
                    .disabled(saving || !isValid)
                }
            }
            .disabled(saving)
            .interactiveDismissDisabled(hasChanges || saving)
            .alert("Training nicht gesichert", isPresented: $showsConflict) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Das Training wurde inzwischen geändert oder gelöscht. Dein Entwurf bleibt offen. Öffne das Training erneut, falls es noch vorhanden ist.")
            }
            .alert("Ungesicherte Änderungen verwerfen?", isPresented: $showsDiscardConfirmation) {
                Button("Verwerfen", role: .destructive) { dismiss() }
                Button("Weiterbearbeiten", role: .cancel) {}
            }
            .onChange(of: startError ?? energyError) { _, error in
                if let error { AccessibilityNotification.Announcement(error).post() }
            }
        }
    }
}

/// The workout's start or end stays fixed while the duration is edited.
struct WorkoutDraft {
    private enum TimeAnchor {
        /// Both the initial suggestion and an end chosen in the picker anchor the duration.
        case proposedEnd(Date)
        case fixedStart(Date)
    }

    let id: String
    private var timeAnchor: TimeAnchor
    var activity: WorkoutActivity
    var minutes: Int
    private let locale: Locale
    var kilocaloriesText: String
    var energy: WorkoutEnergyInput { WorkoutEnergyInput(kilocaloriesText, locale: locale) }

    @MainActor
    init(model: CaptureModel, existing: WorkoutValue?, initialActivity: WorkoutActivity? = nil, initialMinutes: Int? = nil, locale: Locale = .current) {
        self.locale = locale
        if let existing {
            id = existing.id
            timeAnchor = .fixedStart(existing.start)
            activity = existing.activity
            minutes = existing.minutes
            kilocaloriesText = WorkoutEnergyInput.editingText(existing.kilocalories, locale: locale)
        } else {
            id = UUID().uuidString
            timeAnchor = .proposedEnd(model.entryDate)
            let defaults = model.workoutDefaults
            activity = initialActivity ?? defaults.activity
            minutes = initialMinutes ?? defaults.minutes
            kilocaloriesText = ""
        }
    }

    /// Only activity and duration carry over, even when the diary shows a different day.
    @MainActor
    init?(model: CaptureModel, template: WorkoutValue, locale: Locale = .current) {
        guard template.isOwn else { return nil }
        self.locale = locale
        id = UUID().uuidString
        timeAnchor = .proposedEnd(model.currentDate)
        activity = template.activity
        minutes = template.minutes
        kilocaloriesText = ""
    }

    func hasChanges(from original: WorkoutDraft) -> Bool {
        // The pickers expose minutes. Start and duration determine the end, regardless of the anchor.
        activity != original.activity || minutes != original.minutes ||
            !Calendar.current.isDate(start, equalTo: original.start, toGranularity: .minute) ||
            kilocaloriesText != original.kilocaloriesText
    }

    var keepsProposedEnd: Bool {
        if case .proposedEnd = timeAnchor { return true }
        return false
    }

    private var duration: TimeInterval { TimeInterval(minutes) * 60 }

    var start: Date {
        get {
            switch timeAnchor {
            case .proposedEnd(let end): end.addingTimeInterval(-duration)
            case .fixedStart(let start): start
            }
        }
        set {
            guard newValue != start else { return }
            timeAnchor = .fixedStart(newValue)
        }
    }

    var end: Date {
        get {
            switch timeAnchor {
            case .proposedEnd(let end): end
            case .fixedStart(let start): start.addingTimeInterval(duration)
            }
        }
        set {
            guard newValue != end else { return }
            timeAnchor = .proposedEnd(newValue)
        }
    }

    func startError(at now: Date) -> String? {
        guard start > now else { return nil }
        return String(localized: "Der Beginn darf nicht in der Zukunft liegen.")
    }

    var value: WorkoutValue {
        WorkoutValue(id: id, activity: activity, start: start, minutes: minutes,
                     kilocalories: energy.kilocalories, sourceName: nil, isOwn: true)
    }
}
