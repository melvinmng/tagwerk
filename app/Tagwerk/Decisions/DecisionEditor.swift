import SwiftUI
import TagwerkCore

struct DecisionEditor: View {
    @Binding var draft: DecisionDraft
    let today: PlanDay
    let calendar: Calendar
    let save: (DecisionCard) -> Void

    var body: some View {
        Form {
            Section {
                DecisionInput(label: "Welche Frage möchtest du klären?", text: $draft.question, identifier: "decision.question")
            } footer: {
                Text("Die Karte bleibt nach dem Speichern unverändert. Später ergänzt du das Ergebnis.")
            }
            options
            Section("Deine Wahl") {
                ForEach(draft.options.indices, id: \.self) { index in
                    let value = draft.options[index].trimmingCharacters(in: .whitespacesAndNewlines)
                    FormSelectionButton(isSelected: draft.choice == index, action: { draft.choice = index }) {
                        if value.isEmpty {
                            Text("Option \(index + 1)")
                        } else {
                            Text(verbatim: value).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .disabled(value.isEmpty)
                    .accessibilityIdentifier("decision.choose.\(index)")
                }
            }
            Section("Annahmen und Prognose") {
                DecisionInput(label: "Wovon gehst du aus?", text: $draft.assumptions, identifier: "decision.assumptions")
                DecisionInput(label: "Was wird bis zur Prüfung eintreten?", text: $draft.prediction, identifier: "decision.prediction")
                VStack(alignment: .leading) {
                    Text("Wahrscheinlichkeit der Prognose").fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                    Text(Double(draft.confidence) / 100, format: .percent).accessibilityHidden(true)
                    Stepper("Wahrscheinlichkeit der Prognose", value: $draft.confidence, in: 0...100, step: 5)
                        .labelsHidden()
                        .accessibilityLabel("Wahrscheinlichkeit der Prognose")
                        .accessibilityValue(Text(Double(draft.confidence) / 100, format: .percent))
                        .accessibilityIdentifier("decision.confidence")
                }
            }
            Section("Wiedervorlage") {
                DatePicker("Prüfdatum", selection: reviewDate, in: today.startDate(in: calendar)..., displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .accessibilityLabel("Prüfdatum")
                Button("Heute prüfen") { draft.reviewDay = today }
                    .accessibilityIdentifier("decision.today")
            }
            DecisionLinkFields(links: $draft.links)
            Section {
                Button("Entscheidung speichern") {
                    if let card = draft.card(at: UITestMode.now()) { save(card) }
                }
                .disabled(draft.card(at: UITestMode.now()) == nil || draft.reviewDay < today)
                .accessibilityIdentifier("decision.save")
            } footer: {
                Text("Fülle alle Textfelder aus und wähle eine von mindestens zwei unterschiedlichen Optionen.")
            }
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .scrollDismissesKeyboard(.immediately)
    }

    private var reviewDate: Binding<Date> {
        Binding(get: { draft.reviewDay.startDate(in: calendar) },
                set: { draft.reviewDay = PlanDay(date: $0, calendar: calendar) })
    }

    // A field may lose focus after its row was removed.
    private func option(at index: Int) -> Binding<String> {
        Binding(get: { draft.options.indices.contains(index) ? draft.options[index] : "" },
                set: { if draft.options.indices.contains(index) { draft.options[index] = $0 } })
    }

    private var options: some View {
        Section("Optionen") {
            ForEach(draft.options.indices, id: \.self) { index in
                DecisionInput(label: "Option \(index + 1)", text: option(at: index), identifier: "decision.option.\(index)")
            }
            Button("Option hinzufügen") { draft.options.append("") }
            if draft.options.count > 2 {
                Button("Letzte Option entfernen", role: .destructive) {
                    if draft.choice == draft.options.count - 1 { draft.choice = nil }
                    draft.options.removeLast()
                }
            }
        }
    }
}

/// Keep the question visible while typing and let long labels wrap independently of the field.
struct DecisionInput: View {
    let label: LocalizedStringResource
    @Binding var text: String
    let identifier: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            TextField("", text: $text, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .frame(minHeight: 44)
                .accessibilityLabel(Text(label))
                .accessibilityIdentifier(identifier)
        }
    }
}
