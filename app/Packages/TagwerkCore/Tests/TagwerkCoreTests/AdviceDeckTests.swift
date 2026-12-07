import Foundation
import Testing
@testable import TagwerkCore

/// The advice cards (#364): structure of the bundled German and English decks and the language selection.
struct AdviceDeckTests {
    private static let germanDeck = AdviceDeck.load(.de)
    private static let englishDeck = AdviceDeck.load(.en)

    private func deck() throws -> AdviceDeck {
        try #require(Self.germanDeck)
    }

    private func englishDeck() throws -> AdviceDeck {
        try #require(Self.englishDeck)
    }

    private func deck(for language: AdviceLanguage) throws -> AdviceDeck {
        try #require(AdviceDeck.load(language), "deck \(language.rawValue)")
    }

    private func textFields(of card: AdviceCard) -> [String] {
        [card.title, card.question, card.motto, card.idea, card.reason, card.practice]
    }

    // MARK: Structure

    @Test(arguments: AdviceLanguage.allCases)
    func deck_has30CardsNumbered1To30(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        #expect(deck.count == 30)
        #expect(deck.cards.map(\.number) == Array(1...30))
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_hasFourPartsWithExpectedCardCounts(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        #expect(deck.parts.map(\.number) == [1, 2, 3, 4])
        #expect(deck.parts.map { deck.cards(in: $0.number).count } == [3, 6, 12, 9])
        #expect(Set(deck.parts.map(\.name)).count == 4)
    }

    @Test func deck_germanPartNamesAreUnchanged() throws {
        let deck = try deck()
        #expect(deck.parts.map(\.name) == ["Grundregeln im Umgang mit Menschen", "Sechs Wege, sympathisch zu wirken",
                                           "Andere für die eigene Sicht gewinnen", "Führen, ohne zu verletzen"])
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_everyCardBelongsToAnExistingPart(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        for card in deck.cards {
            #expect(deck.part(of: card)?.number == card.part, "card \(card.number)")
        }
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_cardsInPartKeepTheirOrder(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        #expect(deck.cards(in: 1).map(\.number) == [1, 2, 3])
        #expect(deck.cards(in: 9).isEmpty)
    }

    // MARK: Content rules

    @Test(arguments: AdviceLanguage.allCases)
    func deck_noFieldIsEmptyOrBlank(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        for card in deck.cards {
            for text in textFields(of: card) {
                #expect(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "card \(card.number)")
            }
        }
        for part in deck.parts {
            #expect(!part.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "part \(part.number)")
        }
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_respectsLengthLimits(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        for card in deck.cards {
            #expect(card.motto.count <= 32, "motto of card \(card.number)")
            #expect(card.title.count <= 60, "title of card \(card.number)")
            #expect(card.question.count <= 80, "question of card \(card.number)")
            for text in [card.idea, card.reason, card.practice] {
                #expect(text.count <= 130, "body text of card \(card.number)")
            }
        }
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_everyQuestionEndsWithAQuestionMark(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        for card in deck.cards {
            #expect(card.question.hasSuffix("?"), "question of card \(card.number)")
        }
    }

    @Test func deck_card7IsAboutListening() throws {
        let card = try #require(try deck().card(number: 7))
        #expect(card.motto == "Zuhören schlägt Reden")
    }

    @Test func deck_english_card7IsAboutListening() throws {
        let card = try #require(try englishDeck().card(number: 7))
        #expect(card.motto == "Listening beats talking")
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_unknownNumberHasNoCard(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        #expect(deck.card(number: 0) == nil)
        #expect(deck.card(number: 31) == nil)
    }

    // MARK: English deck against the German deck

    @Test func englishDeck_matchesTheGermanStructure() throws {
        let german = try deck()
        let english = try englishDeck()
        #expect(english.cards.map(\.number) == german.cards.map(\.number))
        #expect(english.cards.map(\.part) == german.cards.map(\.part))
        #expect(english.parts.map(\.number) == german.parts.map(\.number))
    }

    @Test func englishDeck_noFieldEqualsItsGermanField() throws {
        let german = try deck()
        let english = try englishDeck()
        for englishCard in english.cards {
            let germanCard = try #require(german.card(number: englishCard.number))
            for (englishText, germanText) in zip(textFields(of: englishCard), textFields(of: germanCard)) {
                #expect(englishText != germanText, "card \(englishCard.number): \(englishText)")
            }
        }
        for (englishPart, germanPart) in zip(english.parts, german.parts) {
            #expect(englishPart.name != germanPart.name, "part \(englishPart.number)")
        }
    }

    @Test func englishDeck_containsNoGermanCharacters() throws {
        let english = try englishDeck()
        let forbidden = CharacterSet(charactersIn: "ßäöüÄÖÜ„")
        let texts = english.cards.flatMap { textFields(of: $0) } + english.parts.map(\.name)
        for text in texts {
            #expect(text.rangeOfCharacter(from: forbidden) == nil, "\(text)")
        }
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

    @Test func shared_english_returnsTheBundledEnglishDeck() throws {
        let english = try englishDeck()
        #expect(AdviceDeck.shared(for: .en) == english)
        #expect(AdviceDeck.shared(for: .en) != AdviceDeck.shared(for: .de))
        #expect(english.card(number: 7)?.title != (try deck()).card(number: 7)?.title)
    }

    @Test func load_returnsNilForAMissingResource() {
        #expect(AdviceDeck.load(.de, bundle: Bundle(for: BundleToken.self)) == nil)
    }

    private final class BundleToken {}
}
