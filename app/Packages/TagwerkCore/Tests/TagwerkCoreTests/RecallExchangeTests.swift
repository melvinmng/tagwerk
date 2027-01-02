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
        let future = valid.replacingOccurrences(of: "v1", with: "v3")
            .replacingOccurrences(of: "\"version\":1", with: "\"version\":3")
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

extension RecallExchangeTests {
    @Test func csvStopsAtTheFirstInvalidRecord() throws {
        let header = "tagwerk-recall-v1,id,deckID,nameOrFront,back,source,reviews\r\n"
        let deck = "deck,\(UUID()),,\"A\r\nB\",,,\r\n"
        // A later UTF-8 or quote error must never mask an earlier failure.
        let tail = Data(String(repeating: deck, count: 20_000).utf8) + Data([0xFF, 34])
        let cases: [(String, RecallExchangeError)] = [
            ("bad,header\n", .invalidHeader),
            (String(header.dropLast(2)) + ",", .invalidHeader),
            (header + "card,x\n", .invalidRecord(1)),
            (header + deck + "a,b,c,d,e,f,g,", .invalidRecord(2)),
            (header + deck + "deck,invalid,,Title,,,\n", .invalidIdentifier)
        ]
        for (prefix, error) in cases {
            #expect(throws: error) {
                try RecallExchange.decode(Data(prefix.utf8) + tail, as: .csv)
            }
        }
        #expect(throws: RecallExchangeError.invalidUTF8) {
            try RecallExchange.decode(Data(header.utf8) + Data([0xFF]), as: .csv)
        }
    }

    @Test(arguments: RecallExchange.Format.allCases)
    func archiveRequiresExactIntegerFields(format: RecallExchange.Format) throws {
        let library = try sample()
        let text = String(decoding: try RecallExchange.encode(library, as: format), as: UTF8.self)
        let quote = format == .csv ? "\"\"" : "\""
        func replacing(_ key: String, _ original: Int, with new: String) -> Data {
            let field = quote + key + quote + ":"
            let edited = text.replacingOccurrences(of: field + String(original), with: field + new)
            #expect(edited != text)
            return Data(edited.utf8)
        }
        let tinyFraction = "17." + String(repeating: "0", count: 500) + "1"
        for (key, original, invalid) in [("page", 17, "0.99999999999999999"), ("page", 17, tinyFraction),
                                         ("day", 28, "28.9999999999999999"), ("month", 2, "2.0000000000000001"),
                                         ("year", 2028, "20279999999999999999e-16")] {
            #expect(throws: RecallExchangeError.invalidJSON) {
                try RecallExchange.decode(replacing(key, original, with: invalid), as: format)
            }
        }
        for exact in ["17.00", "1.700e+1", "1700E-2", "0.017e3", "17" + String(repeating: "0", count: 500) + "e-500"] {
            #expect(try RecallExchange.decode(replacing("page", 17, with: exact), as: format) == library)
        }
    }

    @Test func versionCannotRoundToOne() throws {
        for number in ["1.0000000000000001", "1.00000000000000000000000000000000000000000000001",
                       "0.99999999999999999999", "10000000000000001e-16", "1e\(Int.max)", "1e\(Int.min)",
                       "01.0", "1.e0", "1.0e", "1.0e++0", "1.0.0"] {
            let json = #"{"version":\#(number),"decks":[],"cards":[]}"#
            #expect(throws: (any Error).self) { try RecallExchange.decode(Data(json.utf8), as: .json) }
        }
        let valid = #"{"version":10e-1,"decks":[],"cards":[]}"#
        #expect(try RecallExchange.decode(Data(valid.utf8), as: .json) == RecallLibrary())
    }

    @Test(arguments: RecallStudyText.allCases)
    func commentPrefixUsesFirstByte(format: RecallStudyText) throws {
        let separator = format == .anki ? "\t" : " >> "
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Numbers")
        try library.addCard(deckID: deck, front: "A #️⃣", back: "#️⃣ Number")
        let valid = try format.exportSides(from: library, deckID: deck)
        #expect(try format.importSides(valid, deckName: "Copy").cards.first?.back == "#️⃣ Number")
        let card = try library.addCard(deckID: deck, front: "#️⃣ Number", back: "One")
        #expect(throws: RecallExchangeError.unrepresentableCard(card)) {
            try format.exportSides(from: library, deckID: deck)
        }
        #expect(throws: RecallExchangeError.invalidRecord(2)) {
            try format.importSides(valid + Data("#️⃣ Number\(separator)One\n".utf8), deckName: "Copy")
        }
    }

    @Test(arguments: RecallExchange.Format.allCases)
    func largeArchivesPreserveRowsNumbersAndQuotedText(format: RecallExchange.Format) throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Numbers")
        let source = try RecallSource(kind: .book, id: UUID(), page: Int.max)
        let text = String(repeating: "1.0000000000000001, \"day\":28.9999999999999999\r\n", count: 2_500)
        let card = try library.addCard(deckID: deck, front: text, back: "A", source: source)
        for _ in 0..<1_001 {
            try library.review(cardID: card, event: RecallReview(day: day, rating: .again))
        }
        for index in 0..<10_001 {
            try library.addCard(deckID: deck, front: "Q \(index)", back: "A")
        }
        let data = try RecallExchange.encode(library, as: format)
        let restored = try RecallExchange.decode(data, as: format)
        #expect(restored == library)
        #expect(try RecallExchange.encode(restored, as: format) == data)
    }
}

extension RecallExchangeTests {
    @Test(arguments: RecallExchange.Format.allCases)
    func extendedArchiveKeepsBindingsAndScheduling(format: RecallExchange.Format) throws {
        var library = RecallLibrary()
        let batch = UUID()
        let deck = try library.addDeck(name: "Biology", folderID: UUID(), importBatchID: batch)
        let prompt = try #require(LearningOutline.parse([LearningBlock(depth: 0, text: "Q >> A")]).first)
        let metadata = RecallLearning(retentionPercent: 95, suspended: true, prompt: prompt,
                                      importBatchID: batch, externalID: "source/item")
        let card = try library.addCard(deckID: deck, front: "Q", back: "A", source: RecallSource(kind: .note, id: UUID()),
                                       learning: metadata)
        try library.review(cardID: card, event: .init(day: PlanDay(year: 2028, month: 3, day: 1), rating: .good,
                                                      reviewedAtMilliseconds: 1000, durationMilliseconds: 500))
        let data = try RecallExchange.encode(library, as: format)
        #expect(try RecallExchange.decode(data, as: format) == library)
    }
}
