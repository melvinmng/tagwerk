import SwiftUI
import TagwerkCore

/// One card of the daily advice with a front and a back (WR2b). Front: part, position, title, the question and "Antwort zeigen".
/// Back: the motto, then "Kernidee", "Warum es wirkt" and "Heute ausprobieren", and "Frage zeigen" to turn it back.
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
    @AccessibilityFocusState private var isMottoFocused: Bool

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

    // The texts are direct children of one stack per face (no nested stacks): the accessibility audit reports the texts of nested
    // stacks as possibly clipped although they are not (measured on the screens of this card).
    private var front: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.partText(card)).font(.footnote).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
            Text(model.positionText(card)).font(.footnote.monospacedDigit()).foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(String(localized: "Karte \(card.number) von \(model.deck.count)"))
            Text(card.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 10)
            Text(card.question).font(.body).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
            Button { flip(toBack: true) } label: {
                Text("Antwort zeigen").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 10)
            .accessibilityIdentifier(AccessibilityID.Advice.showAnswer)
        }
    }

    private var back: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.motto).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityFocused($isMottoFocused)
                .accessibilityIdentifier(AccessibilityID.Advice.motto)
            heading("Kernidee", identifier: AccessibilityID.Advice.sectionIdea)
            Text(card.idea).font(.body).fixedSize(horizontal: false, vertical: true)
            heading("Warum es wirkt", identifier: AccessibilityID.Advice.sectionReason)
            Text(card.reason).font(.body).fixedSize(horizontal: false, vertical: true)
            heading("Heute ausprobieren", identifier: AccessibilityID.Advice.sectionPractice)
            Text(card.practice).font(.body).fixedSize(horizontal: false, vertical: true)
            Button { flip(toBack: false) } label: {
                Text("Frage zeigen").frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.bordered)
            .padding(.top, 14)
            .accessibilityIdentifier(AccessibilityID.Advice.hideAnswer)
        }
    }

    private func heading(_ title: LocalizedStringKey, identifier: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondaryText)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(identifier)
            .padding(.top, 10)
    }

    // MARK: Turning

    private func flip(toBack: Bool) {
        if toBack { onShowAnswer() }
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .easeInOut(duration: 0.45)) { isFlipped = toBack }
        // The focus follows the new face only after the old one is gone; the motto is what a VoiceOver user wants to hear first.
        guard toBack else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            isMottoFocused = true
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
