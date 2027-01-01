import SwiftUI
import TagwerkCore

enum DecisionDestination: Hashable {
    case history
    case card(UUID)

    var cardID: UUID? {
        if case .card(let id) = self { return id }
        return nil
    }
}

/// A protected decision log always has the same entrance, even when empty or temporarily unlocked.
struct DecisionReviewSection: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    let scope: DecisionReviewScope
    @Binding var destination: DecisionDestination?

    var body: some View {
        if scenePhase == .active {
            switch environment.decisions.preview(for: scope, calendar: environment.planning.calendar) {
            case .disabled:
                EmptyView()
            case .unavailable:
                Section {
                    Text("Entscheidungen konnten nicht geladen werden.")
                    Button("Entscheidungen öffnen") { destination = .history }
                }
            case .protected:
                Section {
                    Button { destination = .history } label: {
                        Label("Entscheidungen öffnen", systemImage: "lock.fill")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("decision.protectedEntry")
                }
            case .rows(let rows):
                reviewRows(rows).privacySensitive()
            }
        }
    }

    @ViewBuilder private func reviewRows(_ rows: [DecisionReviewPreview.Row]) -> some View {
        let calendar = environment.planning.calendar
        if !rows.isEmpty {
            Section("Entscheidungen") {
                ForEach(rows) { card in
                    Button { destination = .card(card.id) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: card.question).font(.headline)
                            if card.reviewed {
                                Label("Geprüft", systemImage: "checkmark.circle")
                            } else {
                                let date = card.day.startDate(in: calendar).formatted(date: .abbreviated, time: .omitted)
                                Text("Wiedervorlage am \(date)")
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("decision.reviewCard")
                }
            }
        }
    }
}
