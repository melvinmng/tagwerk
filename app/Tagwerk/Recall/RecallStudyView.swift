import SwiftUI
import TagwerkCore

/// Can also be presented directly from the daily routine.
struct RecallStudyView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    var deckID: UUID?
    var fromWidget = false
    @State private var session = RecallSession()
    @State private var finished = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            RecallContent(fromWidget: fromWidget) { library in
                if !finished, let card = session.next(in: library, on: environment.recallDay, deckID: deckID) {
                    RecallStudyCard(card: card, session: session) { rating in
                        guard !fromWidget || environment.recallWidget.isAllowed,
                              session.remaining() > 0, !session.reviewed.contains(card.id),
                              card.isDue(on: environment.recallDay) else { return }
                        do {
                            let event = RecallReview(day: environment.recallDay, rating: rating)
                            try environment.recall.review(card, event: event)
                            session.record(card.id)
                        } catch { failure = recallMessage(error) }
                    }
                    .id(card.id)
                } else {
                    List {
                        Text("Übung beendet").font(.title2).accessibilityAddTraits(.isHeader)
                        Text("Bewertete Karten: \(session.reviewed.count)")
                            .accessibilityIdentifier("recall.result")
                        Button("Fertig") { dismiss() }
                    }
                }
            }
            .navigationTitle("Lernkarten")
            .recallSheet(failure: $failure)
            .onChange(of: fromWidget && !environment.recallWidget.isAllowed) { _, revoked in
                if revoked { dismiss() }
            }
            .task {
                do {
                    try await ContinuousClock().sleep(until: session.deadline)
                    finished = true
                } catch { return }
            }
        }
    }
}

private struct RecallStudyCard: View {
    let card: RecallCard
    let session: RecallSession
    let rate: (RecallRating) -> Void
    @State private var flipped = false
    @State private var opening = false
    @AccessibilityFocusState private var focused: Bool

    var body: some View {
        List {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text("Verbleibende Sekunden: \(session.remaining())")
                    .monospacedDigit().foregroundStyle(.secondaryText)
            }
            Section {
                Text(verbatim: flipped ? card.back : card.front)
                    .font(.title2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(flipped ? Text("Rückseite") : Text("Vorderseite"))
                    .accessibilityValue(Text(verbatim: flipped ? card.back : card.front))
                    .accessibilityFocused($focused)
                    .accessibilityIdentifier("recall.side")
            } header: {
                if flipped { Text("Rückseite") } else { Text("Vorderseite") }
            }
            Button {
                flipped.toggle()
                focused = true
            } label: {
                FormActionLabel("Karte umdrehen", systemImage: "arrow.triangle.2.circlepath")
            }
            .accessibilityIdentifier("recall.flip")
            if flipped {
                Section("Wie gut wusstest du die Antwort?") {
                    rating(.again, "Nochmal", symbol: "arrow.counterclockwise")
                    rating(.hard, "Schwer", symbol: "brain")
                    rating(.easy, "Leicht gewusst", symbol: "checkmark")
                }
                if let source = card.source {
                    Button("Quelle öffnen") { opening = true }
                        .sheet(isPresented: $opening) { RecallSourcePage(reference: source) }
                }
            }
        }
        .onAppear { focused = true }
        .onChange(of: card) {
            flipped = false
            opening = false
            focused = true
        }
    }

    private func rating(_ rating: RecallRating, _ title: LocalizedStringResource, symbol: String) -> some View {
        Button { rate(rating) } label: { FormActionLabel(title, systemImage: symbol) }
            .accessibilityIdentifier("recall.rate.\(rating.rawValue)")
    }
}
