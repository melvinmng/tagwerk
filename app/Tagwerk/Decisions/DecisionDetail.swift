import SwiftUI
import TagwerkCore

struct DecisionDetail: View {
    let card: DecisionCard
    let calendar: Calendar
    let startReview: () -> Void
    let delete: () -> Void
    @State private var confirmsDelete = false

    var body: some View {
        List {
            Section("Frage") {
                Text(verbatim: card.question).font(.headline)
                Text(card.createdAt, style: .date)
            }
            Section("Optionen") {
                ForEach(card.options.indices, id: \.self) { index in
                    if card.choice == index {
                        Label {
                            Text(verbatim: card.options[index])
                        } icon: { Image(systemName: "checkmark.circle.fill") }
                        .accessibilityLabel("Deine Wahl: \(card.options[index])")
                    } else {
                        Text(verbatim: card.options[index])
                    }
                }
            }
            Section("Annahmen") { Text(verbatim: card.assumptions) }
            Section("Prognose") {
                Text(verbatim: card.prediction)
                let percent = (Double(card.confidence) / 100).formatted(.percent)
                Text("Wahrscheinlichkeit: \(percent)")
                let day = card.reviewDay.startDate(in: calendar).formatted(date: .abbreviated, time: .omitted)
                Text("Wiedervorlage am \(day)")
            }
            if card.links != DecisionLinks() {
                Section("Verknüpfungen") { DecisionLinkSummary(links: card.links) }
            }
            if let review = card.review {
                Section("Tatsächliches Ergebnis") {
                    Text(review.completedAt, style: .date)
                    if review.occurred { Text("Prognose eingetroffen") } else { Text("Prognose nicht eingetroffen") }
                    Text(verbatim: review.result).accessibilityIdentifier("decision.savedResult")
                }
                Section("Was ich gelernt habe") {
                    Text(verbatim: review.lessons).accessibilityIdentifier("decision.savedLessons")
                }
            } else {
                Button("Entscheidung prüfen", action: startReview)
                    .accessibilityIdentifier("decision.review")
            }
            Button("Entscheidung löschen", role: .destructive) { confirmsDelete = true }
                .accessibilityIdentifier("decision.delete")
        }
        .alert("Entscheidung endgültig löschen?", isPresented: $confirmsDelete) {
            Button("Endgültig löschen", role: .destructive, action: delete)
            Button("Abbrechen", role: .cancel) {}
        }
    }
}

struct DecisionReviewEditor: View {
    let card: DecisionCard
    @Binding var draft: DecisionReviewDraft
    let save: (DecisionReview) -> Void

    var body: some View {
        Form {
            Section("Deine Wahl") { Text(verbatim: card.options[card.choice]) }
            Section("Prognose") { Text(verbatim: card.prediction) }
            Section("Ist die Prognose eingetroffen?") {
                FormSelectionButton(isSelected: draft.occurred == true, action: { draft.occurred = true }) {
                    Text("Ja")
                }
                .accessibilityIdentifier("decision.hit")
                FormSelectionButton(isSelected: draft.occurred == false, action: { draft.occurred = false }) {
                    Text("Nein")
                }
                .accessibilityIdentifier("decision.miss")
            }
            Section("Tatsächliches Ergebnis") {
                DecisionInput(label: "Was ist passiert?", text: $draft.result, identifier: "decision.result")
                DecisionInput(label: "Was hast du gelernt?", text: $draft.lessons, identifier: "decision.lessons")
            }
            Section {
                Button("Prüfung abschließen") {
                    if let review = draft.review(at: UITestMode.now()) { save(review) }
                }
                .disabled(draft.review(at: UITestMode.now()) == nil)
                .accessibilityIdentifier("decision.finish")
            } footer: {
                Text("Das Ergebnis kann danach nicht mehr geändert werden.")
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }
}
