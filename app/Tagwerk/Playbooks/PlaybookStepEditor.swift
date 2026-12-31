import SwiftUI
import TagwerkCore

@MainActor
extension PlaybookStep {
    static func sourceName(_ source: TaskSource) -> String {
        switch source {
        case .local: String(localized: "Lokal")
        case .reminders: String(localized: "Erinnerungen")
        case .github: "GitHub"
        case .jira: "Jira"
        }
    }

    var timing: String {
        let offset: String
        switch offsetDays {
        case 0: offset = String(localized: "Am Zieltermin")
        case -1: offset = String(localized: "1 Tag vorher")
        case 1: offset = String(localized: "1 Tag danach")
        case ..<0: offset = String(localized: "\(-offsetDays) Tage vorher")
        default: offset = String(localized: "\(offsetDays) Tage danach")
        }
        return movesToPreviousWorkday ? offset + " · " + String(localized: "Bei Bedarf vorziehen") : offset
    }

    var summary: String {
        [Self.sourceName(source), priority.label, ValueStepper.minutesText(estimateMinutes),
         String(localized: "Anspruch: \(TaskLoadText.choiceName(load))")].joined(separator: " · ")
    }
}

struct PlaybookStepEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PlaybookStep
    @State private var before: Bool
    @State private var days: Int
    @State private var checklist: String
    @State private var note: String
    let isNew: Bool
    let apply: (PlaybookStep?) -> Void

    init(step: PlaybookStep, isNew: Bool, apply: @escaping (PlaybookStep?) -> Void) {
        _draft = State(initialValue: step)
        _before = State(initialValue: step.offsetDays <= 0)
        _days = State(initialValue: abs(step.offsetDays))
        _checklist = State(initialValue: step.checklist.joined(separator: "\n"))
        _note = State(initialValue: step.note ?? "")
        self.isNew = isNew
        self.apply = apply
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField(form: "Schritttitel", text: $draft.title, axis: .vertical)
                    .accessibilityIdentifier("playbooks.step.title")
                Section {
                    ValueStepper("Kalendertage", value: $days, in: 0...PlaybookStep.offsets.upperBound) { String($0) }
                        .accessibilityIdentifier("playbooks.days")
                    FormChoiceRow(title: "Zeitpunkt", selection: $before, options: [true, false]) {
                        $0 ? String(localized: "Vor dem Zieltermin") : String(localized: "Nach dem Zieltermin")
                    }
                    Toggle(isOn: $draft.movesToPreviousWorkday) {
                        Text("Am Wochenende oder Feiertag auf den vorherigen Arbeitstag vorziehen")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("playbooks.rollback")
                } footer: {
                    if days == 0 { Text("Bei 0 Tagen gilt der Zieltermin selbst.") }
                }
                Section {
                    ValueStepper("Aufwand", value: $draft.estimateMinutes, in: PlaybookStep.effortMinutes,
                                 kind: .durationMinutes, buttonStep: 5, display: ValueStepper.minutesText)
                    FormChoiceRow(title: "Anspruch", selection: $draft.load, options: CognitiveLoad.allCases) {
                        TaskLoadText.choiceName($0)
                    }
                    FormChoiceRow(title: "Priorität", selection: $draft.priority, options: Priority.allCases) { $0.label }
                    FormChoiceRow(title: "Zielquelle", selection: $draft.source,
                                  options: [.local, .reminders, .github, .jira]) { PlaybookStep.sourceName($0) }
                }
                Section {
                    TextField(form: "Checkliste", text: $checklist, axis: .vertical)
                        .accessibilityIdentifier("playbooks.checklist")
                } footer: {
                    Text("Ein Eintrag pro Zeile.")
                }
                TextField(form: "Notiz", text: $note, axis: .vertical)
                    .accessibilityIdentifier("playbooks.note")
                if !isNew {
                    Button("Schritt entfernen", role: .destructive) {
                        apply(nil)
                        dismiss()
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Schritt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", action: finish)
                        .disabled(!draft.isValid)
                        .accessibilityIdentifier("playbooks.step.done")
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func finish() {
        var step = draft
        step.offsetDays = before ? -days : days
        step.checklist = checklist.split(whereSeparator: \.isNewline).map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        step.note = note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : note
        apply(step)
        dismiss()
    }
}
