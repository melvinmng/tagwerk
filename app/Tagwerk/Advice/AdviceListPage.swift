import SwiftUI
import TagwerkCore

/// "Alle Karten" (WR4b): the whole deck by part, read only. Today's card carries the mark "Heute" as text. A row opens
/// the card as a page of the stack that holds the list; turning it does not mark anything as seen.
struct AdviceListPage: View {
    let model: AdviceModel
    @State private var query = ""

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = model.deck.cards.filter { card in
            search.isEmpty || [card.title, card.source, model.partText(card)].contains { $0.localizedStandardContains(search) }
        }
        let numbers = Set(matches.map(\.part))
        let parts = model.deck.parts.filter { numbers.contains($0.number) }
        ScrollViewReader { reader in
            List {
                if let today = model.currentCard, matches.contains(where: { $0.number == today.number }) {
                    Button {
                        withAnimation { reader.scrollTo(today.number, anchor: .center) }
                    } label: {
                        Label("Zur heutigen Karte", systemImage: "calendar")
                    }
                }
                ForEach(parts) { part in
                    Section {
                        ForEach(matches.filter { $0.part == part.number }) { card in
                            NavigationLink {
                                AdviceCardPage(card: card, model: model)
                            } label: {
                                row(card)
                            }
                            .id(card.number)
                            .accessibilityIdentifier(card.number == model.currentCard?.number ? AccessibilityID.Advice.todayRow
                                                     : AccessibilityID.Advice.listRow(card.number))
                        }
                    } header: {
                        // Own style instead of the system header: it wraps in large text and uses the app's secondary colour.
                        Text(AdviceModel.partTitle(part))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondaryText)
                            .textCase(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier(AccessibilityID.Advice.part(part.number))
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Titel, Abschnitt oder Quelle")
        .overlay {
            if matches.isEmpty && !search.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .navigationTitle(Text("Alle \(model.deck.count) Karten"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ card: AdviceCard) -> some View {
        let isToday = card.number == model.currentCard?.number
        return HStack(spacing: 8) {
            Text(verbatim: "\(card.ordinal) · \(card.title)").fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if isToday {
                Text("Heute").font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .overlay(Capsule().strokeBorder(Color.accentColor, lineWidth: 1))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

/// A card opened from the list: the same view as the sheet shows, with a turn state of its own.
struct AdviceCardPage: View {
    let card: AdviceCard
    let model: AdviceModel
    @State private var isFlipped = false

    var body: some View {
        ScrollView {
            AdviceCardView(card: card, model: model, isFlipped: $isFlipped)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .navigationTitle(model.positionText(card))
        .navigationBarTitleDisplayMode(.inline)
    }
}
