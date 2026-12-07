import SwiftUI
import TagwerkCore

/// The card of the day as a sheet over the tabs (WR2b): the card, and below it the way to the list of all cards. The list and
/// a card chosen there are pages in the stack of this sheet; no sheet opens over a sheet.
struct AdviceSheet: View {
    let model: AdviceModel
    @Environment(\.dismiss) private var dismiss
    @State private var isFlipped = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let card = model.currentCard {
                        AdviceCardView(card: card, model: model, isFlipped: $isFlipped, onShowAnswer: { model.markSeen() })
                        NavigationLink {
                            AdviceListPage(model: model)
                        } label: {
                            HStack {
                                Text("Alle \(model.deck.count) Karten")
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondaryText)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(AccessibilityID.Advice.allCards)
                    } else {
                        Text("Die Karten konnten nicht geladen werden.").foregroundStyle(.secondaryText)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .navigationTitle("Rat des Tages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}
