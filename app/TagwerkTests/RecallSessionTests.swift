import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct RecallSessionTests {
    @Test func deadlineIncludesSleepAndNeverRoundsDownEarly() {
        let start = ContinuousClock.Instant.now
        let session = RecallSession(start: start)
        #expect(session.remaining(at: start) == 120)
        #expect(session.remaining(at: start.advanced(by: .milliseconds(119999))) == 1)
        #expect(session.remaining(at: start.advanced(by: .seconds(120))) == 0)
        #expect(session.remaining(at: start.advanced(by: .seconds(300))) == 0)
    }

    @Test func sessionUsesOnlyCurrentVisibleDueCardsAndSkipsReviewedIDs() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Planets")
        let other = try library.addDeck(name: "Stars")
        let first = try library.addCard(deckID: deck, front: "Red", back: "Mars")
        let second = try library.addCard(deckID: other, front: "Day", back: "Sun")
        let day = PlanDay(year: 2028, month: 2, day: 29)
        var session = RecallSession()
        #expect(session.next(in: library, on: day, deckID: nil)?.id == first)
        #expect(session.next(in: RecallLibrary(), on: day, deckID: nil) == nil)
        session.record(first)
        session.record(first)
        #expect(session.reviewed.count == 1)
        #expect(session.next(in: library, on: day, deckID: deck) == nil)
        #expect(session.next(in: library, on: day, deckID: nil)?.id == second)
        try library.review(cardID: second, event: RecallReview(day: day, rating: .again))
        #expect(session.next(in: library, on: day, deckID: nil) == nil)
    }
}
