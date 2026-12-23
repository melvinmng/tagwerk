import SwiftUI
import TagwerkCore

/// "Alle Karten" (WR4b): the whole deck by part, read only. Today's card carries the mark "Heute" as text. A row opens
/// the card as a page of the stack that holds the list; turning it does not mark anything as seen.
struct AdviceListPage: View {
    let model: AdviceModel
    @State private var query = ""
    @Environment(\.dynamicTypeSize) private var typeSize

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
                        FormActionLabel("Zur heutigen Karte", systemImage: "calendar")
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
                        WrappingTextLabel(text: AdviceModel.partTitle(part), style: .subheadline,
                                          color: UIColor(Color.secondaryText), identifier: AccessibilityID.Advice.part(part.number), bold: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: typeSize.isAccessibilitySize ? Text("Suchen") : Text("Titel, Abschnitt oder Quelle"))
        .opaqueNavigationBar()
        .scrollEdgeEffectStyle(.hard, for: .top)
        .overlay {
            if matches.isEmpty && !search.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .navigationTitle(Text("Alle \(model.deck.count) Karten"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ card: AdviceCard) -> some View {
        let isToday = card.number == model.currentCard?.number
        let label = "\(card.ordinal) · \(card.title)"
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            HStack(spacing: 8) {
                Text(verbatim: "\(card.ordinal)")
                    .font(.subheadline.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondaryText)
                    .frame(minWidth: 28, minHeight: 28)
                    .padding(.horizontal, 3)
                    .background(Color.secondaryText.opacity(0.10), in: .rect(cornerRadius: 9))
                if isToday {
                    Text("Heute").font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .foregroundStyle(.primary)
                        .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 10))
                }
            }
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
            WrappingTextLabel(text: card.title, bold: isToday)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isToday ? label + ", " + String(localized: "Heute") : label)
    }
}

/// A card opened from the list: the same view as the sheet shows, with a turn state of its own.
struct AdviceCardPage: View {
    let card: AdviceCard
    let model: AdviceModel

    var body: some View {
        AdviceReadingView(card: card, model: model)
            .navigationTitle(model.positionText(card))
            .navigationBarTitleDisplayMode(.inline)
    }
}
