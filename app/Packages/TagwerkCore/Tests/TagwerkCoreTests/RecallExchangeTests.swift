import Foundation
import TagwerkCore
import Testing

struct RecallExchangeTests {
    private let day = PlanDay(year: 2028, month: 2, day: 28)

    private func sample() throws -> RecallLibrary {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "  日本語, \"A\"\r\n📚  ")
        let other = try library.addDeck(name: "Same")
        try library.addDeck(name: "Same")
        let book = try RecallSource(kind: .book, id: UUID(), page: 17)
        let note = try RecallSource(kind: .note, id: UUID())
        let front = "\u{301}A\"\u{301},\n\n## Card \r\n~~~\n&#13; &amp; e\u{301}\rZ\n"
        let first = try library.addCard(deckID: deck, front: front, back: "\"\" \t🧑🏽‍💻\n", source: book)
        try library.addCard(deckID: other, front: "Q", back: "A", source: note)
        try library.addCard(deckID: deck, front: "Q", back: "A")
        for rating in [RecallRating.easy, .again, .hard] {
            try library.review(cardID: first, event: RecallReview(day: day, rating: rating))
        }
        return library
    }

    @Test(arguments: RecallExchange.Format.allCases)
    func archivePreservesContentOrderAndReviewIdentity(format: RecallExchange.Format) throws {
        var library = try sample()
        let data = try RecallExchange.encode(library, as: format)
        var restored = try RecallExchange.decode(Data([0xEF, 0xBB, 0xBF]) + data, as: format)
        #expect(restored == library)
        #expect(try RecallExchange.encode(restored, as: format) == data)
        let first = try #require(library.cards.first)
        let original = try #require(first.reviews.first)
        #expect(throws: RecallLibraryError.duplicateReview(original.id)) {
            try restored.review(cardID: first.id, event: original)
        }
        let next = RecallReview(day: day, rating: .easy)
        try restored.review(cardID: first.id, event: next)
        try library.review(cardID: first.id, event: next)
        #expect(restored == library)
        let empty = try RecallExchange.encode(RecallLibrary(), as: format)
        #expect(try RecallExchange.decode(empty, as: format) == RecallLibrary())
    }

    @Test(arguments: RecallExchange.Format.allCases)
    func badArchiveCannotReplaceLibrary(format: RecallExchange.Format) throws {
        let original = try sample()
        var target = original
        let valid = String(decoding: try RecallExchange.encode(original, as: format), as: UTF8.self)
        let first = original.cards[0]
        let duplicate = valid.replacingOccurrences(of: original.cards[2].id.uuidString, with: first.id.uuidString)
        let collision = valid.replacingOccurrences(of: first.reviews[2].id.uuidString, with: first.reviews[0].id.uuidString)
        let broken = valid.replacingOccurrences(of: "again", with: "unknown")
        let future = valid.replacingOccurrences(of: "v1", with: "v2")
            .replacingOccurrences(of: "\"version\":1", with: "\"version\":2")
        for input in [duplicate, collision, broken, future, valid + "garbage", ""] {
            #expect(throws: (any Error).self) {
                target = try RecallExchange.decode(Data(input.utf8), as: format)
            }
            #expect(target == original)
        }
        #expect(throws: RecallExchangeError.invalidUTF8) {
            try RecallExchange.decode(Data([0xFF]), as: format)
        }
    }

    @Test(arguments: RecallExchange.Format.allCases)
    func rejectsIdentifiersWithHiddenSuffix(format: RecallExchange.Format) throws {
        let library = try sample()
        let text = String(decoding: try RecallExchange.encode(library, as: format), as: UTF8.self)
        let card = library.cards[0]
        let source = try #require(card.source)
        for id in [card.id, card.deckID, source.id, card.reviews[0].id] {
            let nested = format == .json || id == source.id || id == card.reviews[0].id
            let suffix = nested ? "\\u0000more" : "\0more"
            let invalid = text.replacingOccurrences(of: id.uuidString, with: id.uuidString + suffix)
            #expect(throws: RecallExchangeError.invalidIdentifier) {
                try RecallExchange.decode(Data(invalid.utf8), as: format)
            }
        }
    }

    @Test(arguments: RecallStudyText.allCases)
    func textSeparatorsUseExactBytes(format: RecallStudyText) throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "One")
        let answer = "\u{301}A🧑🏽‍💻"
        try library.addCard(deckID: deck, front: "Q", back: answer)
        let data = try format.exportSides(from: library, deckID: deck)
        let restored = try format.importSides(data, deckName: "Two")
        #expect(restored.cards.first?.back == answer)
        let ambiguous = format == .anki ? "\"quoted\"" : "a >>\u{301} b"
        let bad = try library.addCard(deckID: deck, front: ambiguous, back: "A")
        #expect(throws: RecallExchangeError.unrepresentableCard(bad)) {
            try format.exportSides(from: library, deckID: deck)
        }
    }

    @Test func fixedJSONAndInvalidMembers() throws {
        let valid = #"{"version":1,"decks":[],"cards":[]}"#
        #expect(try RecallExchange.decode(Data(valid.utf8), as: .json) == RecallLibrary())
        for extra in [",", ",\"cards\":[]", ",\"ignored\":0", ",\"version\":1"] {
            let input = valid.dropLast() + extra + "}"
            #expect(throws: (any Error).self) { try RecallExchange.decode(Data(input.utf8), as: .json) }
        }
        let archive = try RecallExchange.encode(sample(), as: .json)
        let text = String(decoding: archive, as: UTF8.self)
        for (old, new) in [("\"page\":17", "\"page\":0"), ("\"day\":28", "\"day\":31"),
                           ("\"deckID\":\"", "\"deckID\":\"!"), ("\"source\":", "\"extra\":")] {
            let changed = text.replacingOccurrences(of: old, with: new)
            #expect(throws: (any Error).self) { try RecallExchange.decode(Data(changed.utf8), as: .json) }
        }
    }

    @Test func csvRejectsBrokenQuotesWidthsAndReferencesAfterValidDeck() throws {
        let deck = UUID()
        let prefix = "tagwerk-recall-v1,id,deckID,nameOrFront,back,source,reviews\ndeck,\(deck),,Name,,,\n"
        let good = "card,\(UUID()),\(deck),\"Q,\"\"!\"\"\",A,,[]"
        let library = try RecallExchange.decode(Data((prefix + good).utf8), as: .csv)
        #expect(library.cards.first?.front == "Q,\"!\"")
        for row in ["\"open", "a\"b", "\"closed\"x", good + ",", good + "\r", "\n",
                    "card,\(UUID()),\(UUID()),Q,A,,[]", "deck,\(UUID()),,Name,,,extra", "card,x"] {
            #expect(throws: (any Error).self) { try RecallExchange.decode(Data((prefix + row).utf8), as: .csv) }
        }
    }

    @Test func markdownSidesAreEditable() throws {
        let data = try RecallExchange.encode(sample(), as: .markdown)
        let edited = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "    Q\n", with: "    Frage\n    Teil 2\n")
            .replacingOccurrences(of: "\n", with: "\r\n")
        let library = try RecallExchange.decode(Data(edited.utf8), as: .markdown)
        #expect(library.cards.last?.front == "Frage\nTeil 2")
    }

    @Test(arguments: RecallStudyText.allCases)
    func textIsExplicitlyOneDeckOfUnseenSides(format: RecallStudyText) throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "One")
        let card = try library.addCard(deckID: deck, front: "Größe", back: "日本語")
        try library.review(cardID: card, event: RecallReview(day: day, rating: .hard))
        let other = try library.addDeck(name: "Two")
        try library.addCard(deckID: other, front: "Q", back: "A")
        let text = try format.exportSides(from: library, deckID: deck)
        let expected = format == .anki ? "Größe\t日本語\n" : "Größe >> 日本語\n"
        #expect(text == Data(expected.utf8))
        let imported = try format.importSides(text, deckName: "New")
        #expect(imported.cards.count == 1)
        #expect(imported.cards.first?.front == "Größe")
        #expect(imported.cards.first?.back == "日本語")
        #expect(imported.cards.first?.id != card)
        #expect(imported.cards.first?.schedule == nil)
        for tail in ["invalid", "a >> b >> c", "a\tb\tc", "\n"] {
            #expect(throws: RecallExchangeError.invalidRecord(2)) {
                try format.importSides(text + Data(tail.utf8), deckName: "New")
            }
        }
        let bad = try library.addCard(deckID: deck, front: "Q\n2", back: "A")
        #expect(throws: RecallExchangeError.unrepresentableCard(bad)) {
            try format.exportSides(from: library, deckID: deck)
        }
    }
}
