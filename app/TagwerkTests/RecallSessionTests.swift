import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct RecallSessionTests {
    @Test func explicitOrderCannotExpandWhenVisibilityChanges() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Terms")
        let first = try library.addCard(deckID: deck, front: "One", back: "1")
        let second = try library.addCard(deckID: deck, front: "Two", back: "2")
        let day = PlanDay(year: 2028, month: 3, day: 1)
        var session = RecallSession(filter: .everything, order: [second, first])
        #expect(session.next(in: library, on: day, deckID: nil)?.id == second)
        session.record(second)
        #expect(session.next(in: library, on: day, deckID: nil, eligible: [second]) == nil)
        #expect(session.next(in: library, on: day, deckID: nil, eligible: [first])?.id == first)
    }

    @Test func changingDefaultsNeverReinterpretsAnExistingCard() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = LearningPreferences(defaults: defaults)
        #expect(first.newCard.scheduler == .fsrs6 && first.newCard.retentionPercent == 90 && first.spaceSiblings)
        defaults.set(95, forKey: LearningPreferences.retentionKey)
        let retained = LearningPreferences(defaults: defaults).newCard
        defaults.set("classic", forKey: LearningPreferences.schedulerKey)
        defaults.set(110, forKey: LearningPreferences.retentionKey)
        defaults.set(false, forKey: LearningPreferences.siblingKey)
        let next = LearningPreferences(defaults: defaults)
        #expect(next.newCard.scheduler == .classic && next.retention == 90 && !next.spaceSiblings)
        #expect(retained.scheduler == .fsrs6 && retained.retentionPercent == 95)
    }

    @Test func unlimitedPracticeStillFiltersByDueStatus() throws {
        let session = RecallSession(minutes: 0)
        #expect(!session.timed)
        #expect(RecallSession(minutes: 2).timed)
        let day = PlanDay(year: 2028, month: 3, day: 1)
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Terms")
        let card = try library.addCard(deckID: deck, front: "Question", back: "Answer")
        try library.review(cardID: card, event: .init(day: day, rating: .easy))
        #expect(session.next(in: library, on: day, deckID: nil) == nil)
        #expect(RecallSession(filter: .everything).next(in: library, on: day, deckID: nil)?.id == card)
    }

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

extension RecallSessionTests {
    @Test func loneLapseReturnsImmediatelyUntilRecalledAndCountsOnce() throws {
        let start = ContinuousClock.Instant.now
        var session = RecallSession(start: start, minutes: 15)
        #expect(session.remaining(at: start) == 900)
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Terms")
        let id = try library.addCard(deckID: deck, front: "A", back: "B", learning: .init())
        let day = PlanDay(year: 2028, month: 3, day: 1)
        for grade in [RecallRating.again, .again, .good] {
            let card = try #require(session.next(in: library, on: day, deckID: deck))
            let event = RecallReview(day: day, rating: grade)
            try library.review(cardID: id, event: event)
            session.record(card, event: event)
            session.record(card, event: event)
            #expect(session.reviewed.count == 1)
            #expect(session.next(in: RecallLibrary(), on: day, deckID: deck) == nil)
        }
        #expect(session.next(in: library, on: day, deckID: deck) == nil)
        #expect(library.card(id: id)?.reviews.count == 3)
    }

    @Test func retryWaitsForThreeUnrelatedCardsAndHonorsScope() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Course")
        let day = PlanDay(year: 2028, month: 3, day: 1)
        let note = try RecallSource(kind: .note, id: UUID())
        for prompt in LearningOutline.parse([LearningBlock(depth: 0, text: "Q <> A")]) {
            try library.addCard(deckID: deck, front: prompt.front, back: prompt.back, source: note,
                                learning: .init(prompt: prompt))
        }
        for index in 1...4 { try library.addCard(deckID: deck, front: String(index), back: "A") }
        var together = RecallSession(spaceSiblings: false)
        let first = try #require(library.cards.first)
        together.record(first, event: .init(day: day, rating: .good))
        #expect(together.next(in: library, on: day, deckID: deck)?.front == "A")
        var session = RecallSession()
        for front in ["Q", "1", "2", "3", "Q"] {
            let card = try #require(session.next(in: library, on: day, deckID: deck))
            #expect(card.front == front)
            let event = RecallReview(day: day, rating: session.reviewed.isEmpty ? .again : .easy)
            try library.review(cardID: card.id, event: event)
            session.record(card, event: event)
        }
        let last = try #require(library.cards.last)
        let scoped = RecallSession(cardIDs: [last.id])
        #expect(scoped.next(in: library, on: day, deckID: deck) == last)
    }
}
