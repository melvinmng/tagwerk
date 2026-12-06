import Foundation
import Testing
@testable import TagwerkCore

/// The advice cards (#364): structure of the bundled German deck and the language selection.
struct AdviceDeckTests {
    private static let germanDeck = AdviceDeck.load(.de)

    private func deck() throws -> AdviceDeck {
        try #require(Self.germanDeck)
    }

    // MARK: Structure

    @Test func deck_has30CardsNumbered1To30() throws {
        let deck = try deck()
        #expect(deck.count == 30)
        #expect(deck.cards.map(\.number) == Array(1...30))
    }

    @Test func deck_hasFourPartsWithExpectedCardCounts() throws {
        let deck = try deck()
        #expect(deck.parts.map(\.number) == [1, 2, 3, 4])
        #expect(deck.parts.map { deck.cards(in: $0.number).count } == [3, 6, 12, 9])
        #expect(deck.parts.map(\.name) == ["Grundregeln im Umgang mit Menschen", "Sechs Wege, sympathisch zu wirken",
                                           "Andere für die eigene Sicht gewinnen", "Führen, ohne zu verletzen"])
    }

    @Test func deck_everyCardBelongsToAnExistingPart() throws {
        let deck = try deck()
        for card in deck.cards {
            #expect(deck.part(of: card)?.number == card.part, "card \(card.number)")
        }
    }

    @Test func deck_cardsInPartKeepTheirOrder() throws {
        let deck = try deck()
        #expect(deck.cards(in: 1).map(\.number) == [1, 2, 3])
        #expect(deck.cards(in: 9).isEmpty)
    }

    // MARK: Content rules

    @Test func deck_noFieldIsEmptyOrBlank() throws {
        let deck = try deck()
        for card in deck.cards {
            for text in [card.title, card.question, card.motto, card.idea, card.reason, card.practice] {
                #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "card \(card.number)")
            }
        }
        for part in deck.parts {
            #expect(!part.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "part \(part.number)")
        }
    }

    @Test func deck_respectsLengthLimits() throws {
        let deck = try deck()
        for card in deck.cards {
            #expect(card.motto.count <= 32, "motto of card \(card.number)")
            #expect(card.title.count <= 60, "title of card \(card.number)")
            #expect(card.question.count <= 80, "question of card \(card.number)")
            for text in [card.idea, card.reason, card.practice] {
                #expect(text.count <= 130, "body text of card \(card.number)")
            }
        }
    }

    @Test func deck_card7IsAboutListening() throws {
        let card = try #require(try deck().card(number: 7))
        #expect(card.motto == "Zuhören schlägt Reden")
    }

    @Test func deck_unknownNumberHasNoCard() throws {
        let deck = try deck()
        #expect(deck.card(number: 0) == nil)
        #expect(deck.card(number: 31) == nil)
    }

    // MARK: Language

    @Test func language_followsTheFirstPreferredLocalization() {
        #expect(AdviceLanguage(preferredLocalizations: ["en-GB", "de"]) == .en)
        #expect(AdviceLanguage(preferredLocalizations: ["en"]) == .en)
        #expect(AdviceLanguage(preferredLocalizations: ["de-DE", "en"]) == .de)
        #expect(AdviceLanguage(preferredLocalizations: ["fr"]) == .de)
        #expect(AdviceLanguage(preferredLocalizations: []) == .de)
    }

    @Test func resolve_fallsBackToGermanWhenTheLanguageHasNoDeck() throws {
        let german = try deck()
        let resolved = AdviceDeck.resolve(.en) { language in language == .de ? german : nil }
        #expect(resolved == german)
    }

    @Test func resolve_returnsAnEmptyDeckWhenNothingLoads() {
        let resolved = AdviceDeck.resolve(.de) { _ in nil }
        #expect(resolved.count == 0)
        #expect(resolved.card(number: 1) == nil)
    }

    @Test func shared_returnsTheBundledGermanDeck() throws {
        #expect(AdviceDeck.shared(for: .de) == (try deck()))
    }

    /// Until the English deck is bundled, English falls back to the German deck. Switch this to the English deck
    /// once `AdviceCards.en.json` exists.
    @Test func shared_english_fallsBackToGermanWithoutAnEnglishFile() {
        #expect(AdviceDeck.shared(for: .en) == AdviceDeck.shared(for: .de))
    }

    @Test func load_returnsNilForAMissingResource() {
        #expect(AdviceDeck.load(.de, bundle: Bundle(for: BundleToken.self)) == nil)
    }

    private final class BundleToken {}
}
