import Foundation
import Testing
import TagwerkCore

struct RecallLibraryTests {
    private let day = PlanDay(year: 2028, month: 2, day: 28)

    @Test func dueByLocalDayAndDeck() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Same")
        let other = try library.addDeck(name: "Same")
        let first = try library.addCard(deckID: deck, front: "Q", back: "A")
        let second = try library.addCard(deckID: other, front: "Q", back: "A")
        #expect(library.dueCards(on: day).map(\.id) == [first, second])
        let event = RecallReview(day: day, rating: .easy)
        let schedule = try library.review(cardID: first, event: event)
        #expect(schedule == (try RecallSchedule.review(.easy, on: day)))
        #expect(library.dueCards(on: day, deckID: deck).isEmpty)
        #expect(library.dueCards(on: day).map(\.id) == [second])
        let tomorrow = PlanDay(year: 2028, month: 2, day: 29)
        #expect(library.dueCards(on: tomorrow, deckID: deck).map(\.id) == [first])
        #expect(library.dueCards(on: PlanDay(year: 2028, month: 3, day: 1)).count == 2)
    }

    @Test func rejectsRetriesEvenAcrossCardsAndAllowsNewSameDayEvents() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "One")
        let first = try library.addCard(deckID: deck, front: "Q", back: "A")
        let second = try library.addCard(deckID: deck, front: "Q", back: "B")
        let event = RecallReview(day: day, rating: .easy)
        try library.review(cardID: first, event: event)
        let next = try library.review(cardID: first, event: RecallReview(day: day, rating: .hard))
        #expect(next.intervalDays == 6)
        let before = library
        for id in [first, second] {
            #expect(throws: RecallLibraryError.duplicateReview(event.id)) {
                try library.review(cardID: id, event: event)
            }
        }
        let older = RecallReview(day: PlanDay(year: 2028, month: 2, day: 27), rating: .again)
        #expect(throws: RecallLibraryError.outOfOrderReview(older.id)) {
            try library.review(cardID: first, event: older)
        }
        let invalid = RecallReview(day: PlanDay(year: 2028, month: 2, day: 30), rating: .hard)
        #expect(throws: RecallSchedule.ScheduleError.invalidDay) {
            try library.review(cardID: first, event: invalid)
        }
        #expect(library == before)
        let corrected = RecallReview(id: invalid.id, day: day, rating: .again)
        let restart = try library.review(cardID: first, event: corrected)
        #expect(restart.repetitions == 0)
    }

    @Test func rejectsInvalidContentAndIDs() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "One")
        let card = try library.addCard(deckID: deck, front: "Q", back: "A")
        let before = library
        let absent = UUID()
        #expect(throws: RecallLibraryError.emptyName) { try library.addDeck(name: " \n") }
        #expect(throws: RecallLibraryError.invalidPage) { try RecallSource(kind: .book, id: absent, page: 0) }
        #expect(throws: RecallLibraryError.duplicateDeck(deck)) { try library.addDeck(id: deck, name: "Two") }
        #expect(throws: RecallLibraryError.duplicateCard(card)) {
            try library.addCard(id: card, deckID: deck, front: "X", back: "Y")
        }
        #expect(throws: RecallLibraryError.missingDeck(absent)) {
            try library.addCard(deckID: absent, front: "Q", back: "A")
        }
        #expect(throws: RecallLibraryError.missingCard(absent)) {
            try library.review(cardID: absent, event: RecallReview(day: day, rating: .hard))
        }
        for (front, back) in [("", "A"), ("Q", "\t")] {
            #expect(throws: RecallLibraryError.emptySide) {
                try library.addCard(deckID: deck, front: front, back: back)
            }
        }
        #expect(library == before)
    }

    @Test func noFixedDeckOrCardQuota() throws {
        var library = RecallLibrary()
        for index in 0..<1_001 {
            let deck = try library.addDeck(name: "\(index)")
            for number in 0..<10 {
                try library.addCard(deckID: deck, front: "\(number)", back: "A")
            }
        }
        #expect(library.decks.count == 1_001)
        #expect(library.dueCards(on: day).count == 10_010)
    }
}

extension RecallLibraryTests {
    @Test func standaloneSourceAndReviewRejectRoundedFractions() throws {
        let id = UUID()
        let source = #"{"kind":"book","id":"\#(id)","page":0.99999999999999999}"#
        let review = """
        {"id":"\(id)","day":{"year":2028,"month":2,"day":28.9999999999999999},"rating":"easy"}
        """
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(RecallSource.self, from: Data(source.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(RecallReview.self, from: Data(review.utf8))
        }
    }
}
