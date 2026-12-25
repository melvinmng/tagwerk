import SwiftUI
import TagwerkCore

/// Standalone reader. A flip from the bottom of a long card reveals the beginning of the other side.
struct AdviceReadingView: View {
    let card: AdviceCard
    let model: AdviceModel
    var onShowAnswer: () -> Void = {}
    @State private var isFlipped = false

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                AdviceCardView(card: card, model: model, isFlipped: $isFlipped, onShowAnswer: onShowAnswer)
                    .padding(18)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .id(card.number)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .onChange(of: isFlipped) { reader.scrollTo(card.number, anchor: .top) }
        }
    }
}

/// The first section opens the card. The reverse shows the remaining sections in the order of its format.
///
/// The view has no scroll view of its own, so it fits into a form row (morning sheet) as well as into a screen of its own, which
/// wraps it in a `ScrollView`. The card texts come from the deck and are passed on as plain strings, never as keys of the catalog.
struct AdviceCardView: View {
    let card: AdviceCard
    let model: AdviceModel
    @Binding var isFlipped: Bool
    /// Called when "Antwort zeigen" turned the card to its back; the sheet and the morning section of today's card mark it as seen.
    var onShowAnswer: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var isHeadlineFocused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            if isFlipped {
                back.transition(transition(inserting: true))
            } else {
                front.transition(transition(inserting: false))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Faces

    private var front: some View {
        VStack(alignment: .leading, spacing: 14) {
            AdaptiveValueRow {
                HStack(spacing: 8) {
                    Image(systemName: "book.closed.fill")
                        .foregroundStyle(Color.accentColor)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: card.source, style: .subheadline, bold: true)
                }
            } value: {
                WrappingTextLabel(text: model.positionText(card), style: .footnote, color: UIColor(Color.secondaryText),
                                  compact: true, digitWeight: .medium,
                                  spokenText: String(localized: "Karte \(card.number) von \(model.deck.count)"))
            }
            WrappingTextLabel(text: model.partText(card), style: .footnote, color: UIColor(Color.secondaryText))
            WrappingTextLabel(text: card.title, style: .title2, bold: true)
                .accessibilityAddTraits(.isHeader)
            if !card.isCarnegie { heading(card.front) }
            WrappingTextLabel(text: card.front.text)
                .padding(14)
                .background(Color.accentColor.opacity(0.08), in: .rect(cornerRadius: 14))
            Button { flip(toBack: true) } label: {
                (card.isCarnegie ? Text("Antwort zeigen") : Text("Mehr dazu"))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .primaryFormAction()
            .accessibilityIdentifier(AccessibilityID.Advice.showAnswer)
        }
    }

    private var back: some View {
        VStack(alignment: .leading, spacing: 6) {
            WrappingTextLabel(text: card.headline, style: .title3,
                              identifier: card.isCarnegie ? AccessibilityID.Advice.motto : "advice.headline", bold: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityFocused($isHeadlineFocused)
            ForEach(card.back) { section in
                if section.id != "motto" {
                    heading(section)
                    WrappingTextLabel(text: section.text)
                }
            }
            Button { flip(toBack: false) } label: {
                (card.isCarnegie ? Text("Frage zeigen") : Text("Zurück"))
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .secondaryFormAction()
            .padding(.top, 14)
            .accessibilityIdentifier(AccessibilityID.Advice.hideAnswer)
        }
    }

    private func heading(_ section: AdviceSection) -> some View {
        Text(section.heading).font(.subheadline.weight(.semibold)).foregroundStyle(.secondaryText)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("advice.section.\(section.id)")
            .padding(.top, 10)
    }

    // MARK: Turning

    private func flip(toBack: Bool) {
        if toBack { onShowAnswer() }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.45)) { isFlipped = toBack }
        // The focus follows the new face only after the old one is gone; the headline is what a VoiceOver user wants to hear first.
        guard toBack else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            isHeadlineFocused = true
        }
    }

    /// A turn around the vertical axis (each face turns through 90 degrees) or, with "Bewegung reduzieren", a cross-fade.
    private func transition(inserting: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .modifier(active: CardTurn(degrees: inserting ? -90 : 90), identity: CardTurn(degrees: 0)),
                           removal: .modifier(active: CardTurn(degrees: inserting ? 90 : -90), identity: CardTurn(degrees: 0)))
    }
}

/// The 3D turn of a card face; invisible at the edge-on position.
private struct CardTurn: ViewModifier {
    let degrees: Double

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .opacity(degrees == 0 ? 1 : 0)
    }
}
