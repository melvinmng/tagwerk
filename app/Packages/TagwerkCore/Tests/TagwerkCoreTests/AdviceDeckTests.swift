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
        [card.title, card.front.text] + card.back.map(\.text)
    }

    // MARK: Structure

    @Test(arguments: AdviceLanguage.allCases)
    func deck_preservesCarnegieAndHasOneCardPerSourceNumber(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        #expect(deck.cards.map(\.number) == Array(1...deck.count))
        #expect(deck.parts.map(\.number) == Array(1...deck.parts.count))
        #expect(deck.parts.prefix(4).map { deck.cards(in: $0.number).count } == [3, 6, 12, 9])
        #expect(Set(deck.parts.map(\.name)).count == deck.parts.count)
        let counts: [AdviceFormat: Int] = [
            .carnegie: 30, .habit: 30, .power: 48, .nature: 18,
            .profile: 9, .anti: 8, .receptive: 18, .strategy: 24
        ]
        #expect(Set(counts.keys) == Set(AdviceFormat.allCases))
        for (format, count) in counts {
            let cards = deck.cards.filter { $0.format == format }
            #expect(cards.map(\.ordinal) == Array(1...count), "Missing or duplicate entry in \(format)")
            #expect(Set(cards.map(\.title)).count == count)
        }
        let carnegieNumbers = deck.cards.filter { $0.isCarnegie }.map(\.number)
        #expect(carnegieNumbers == Array(1...30))
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_usesTheSectionsOfEachFormat(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        for card in deck.cards {
            let sections = [card.front] + card.back
            #expect(sections.map(\.id) == card.format.keys)
            #expect(!card.source.isEmpty)
            if !card.isCarnegie {
                for section in sections {
                    #expect(!section.heading.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                #expect(card.headline == card.title)
                #expect(card.subtitle == card.source)
            }
        }
        #expect(deck.card(number: 61)?.format == .power)
        #expect(deck.card(number: 108)?.ordinal == 48)
        #expect(deck.card(number: 109)?.format == .nature)
        #expect(deck.card(number: 126)?.ordinal == 18)
    }

    @Test func deck_germanPartNamesAreUnchanged() throws {
        let deck = try deck()
        #expect(deck.parts.prefix(4).map(\.name) == ["Grundregeln im Umgang mit Menschen", "Sechs Wege, sympathisch zu wirken",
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
        #expect(deck.cards(in: deck.parts.count + 1).isEmpty)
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
            #expect(card.headline.count <= 32, "headline of card \(card.number)")
            #expect(card.title.count <= 60, "title of card \(card.number)")
            #expect(card.front.text.count <= (card.isCarnegie ? 80 : 130), "question of card \(card.number)")
            for text in card.back.map(\.text) {
                #expect(text.count <= 130, "body text of card \(card.number)")
            }
        }
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_everyCarnegieQuestionEndsWithAQuestionMark(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        for card in deck.cards where card.isCarnegie {
            #expect(card.front.text.hasSuffix("?"), "question of card \(card.number)")
        }
    }

    @Test func deck_card7IsAboutListening() throws {
        let card = try #require(try deck().card(number: 7))
        #expect(card.headline == "Zuhören schlägt Reden")
    }

    @Test func deck_english_card7IsAboutListening() throws {
        let card = try #require(try englishDeck().card(number: 7))
        #expect(card.headline == "Listening beats talking")
    }

    @Test(arguments: AdviceLanguage.allCases)
    func deck_unknownNumberHasNoCard(language: AdviceLanguage) throws {
        let deck = try deck(for: language)
        #expect(deck.card(number: 0) == nil)
        #expect(deck.card(number: deck.count + 1) == nil)
    }

    // MARK: English deck against the German deck

    @Test func englishDeck_matchesTheGermanStructure() throws {
        let german = try deck()
        let english = try englishDeck()
        #expect(english.cards.map(\.number) == german.cards.map(\.number))
        #expect(english.cards.map(\.part) == german.cards.map(\.part))
        #expect(english.parts.map(\.number) == german.parts.map(\.number))
    }

    @Test func englishDeck_hasTranslatedContentForEachSection() throws {
        let german = try deck()
        let english = try englishDeck()
        for englishCard in english.cards {
            let germanCard = try #require(german.card(number: englishCard.number))
            #expect(englishCard.format == germanCard.format)
            #expect(englishCard.ordinal == germanCard.ordinal)
            #expect(englishCard.back.map(\.id) == germanCard.back.map(\.id))
            for (englishText, germanText) in zip(textFields(of: englishCard), textFields(of: germanCard)) {
                if englishText == englishCard.title && ["Aggression", "Isolation"].contains(englishText) { continue }
                #expect(englishText != germanText, "card \(englishCard.number): \(englishText)")
            }
        }
        for (englishPart, germanPart) in zip(english.parts, german.parts) {
            if englishPart.name == "Atomic Habits" { continue }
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
