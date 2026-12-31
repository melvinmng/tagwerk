import Foundation
import TagwerkCore
import Testing

struct RecallWidgetSnapshotTests {
    @Test func newOverdueAndFutureCardsRollForwardThenExpire() throws {
        let calendar = makeCalendar()
        let now = instant(2028, 2, 28, 17)
        let today = PlanDay(date: now, calendar: calendar)
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Planets")
        try library.addCard(deckID: deck, front: "Red", back: "Mars")
        let overdue = try library.addCard(deckID: deck, front: "Blue", back: "Neptune")
        try library.review(cardID: overdue, event: RecallReview(day: today.adding(days: -2, calendar: calendar), rating: .again))
        let future = try library.addCard(deckID: deck, front: "Rings", back: "Saturn")
        try library.review(cardID: future, event: RecallReview(day: today, rating: .easy))
        let snapshot = RecallWidgetSnapshot(visibleCards: library.cards, now: now, calendar: calendar)
        #expect(snapshot.count(at: now, calendar: calendar) == 2)
        #expect(snapshot.count(at: instant(2028, 2, 29), calendar: calendar) == 3)
        #expect(snapshot.count(at: instant(2028, 3, 5, 23, 59), calendar: calendar) == 3)
        #expect(snapshot.count(at: instant(2028, 3, 6), calendar: calendar) == nil)
        #expect(snapshot.count(at: instant(2028, 2, 27), calendar: calendar) == nil)
        let empty = RecallWidgetSnapshot(visibleCards: [], now: now, calendar: calendar)
        #expect(empty.count(at: now, calendar: calendar) == 0)
    }

    @Test func timelineFollowsLocalMidnightAcrossClockChanges() throws {
        let calendar = makeCalendar()
        for (month, day, hours) in [(3, 29, 23), (10, 25, 25)] {
            let now = instant(2026, month, day - 1, 21, 33)
            let dates = RecallWidgetSnapshot.timelineDates(from: now, calendar: calendar)
            try #require(dates.count == 8)
            #expect(dates.first == now)
            #expect(dates.dropFirst().allSatisfy { calendar.startOfDay(for: $0) == $0 })
            #expect(dates[2].timeIntervalSince(dates[1]) == Double(hours * 3600))
            let snapshot = RecallWidgetSnapshot(visibleCards: [], now: now, calendar: calendar)
            #expect(snapshot.count(at: dates[7], calendar: calendar) == nil)
        }
    }

    @Test func travelLooksUpTheLocalCivilDay() throws {
        let west = makeCalendar("America/Los_Angeles")
        let east = makeCalendar("Asia/Tokyo")
        let now = instant(2028, 2, 28, 17, in: west)
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Planets")
        let card = try library.addCard(deckID: deck, front: "Red", back: "Mars")
        try library.review(cardID: card, event: RecallReview(day: PlanDay(date: now, calendar: west), rating: .hard))
        let snapshot = RecallWidgetSnapshot(visibleCards: library.cards, now: now, calendar: west)
        #expect(snapshot.count(at: now, calendar: west) == 0)
        #expect(snapshot.count(at: now, calendar: east) == 1)
    }

    @Test func onlyDatesAndCountsAreEncodedEvenForLinkedCards() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Synthetic deck")
        let source = try RecallSource(kind: .book, id: UUID(), page: 17)
        try library.addCard(deckID: deck, front: "Question", back: "Answer", source: source)
        let snapshot = RecallWidgetSnapshot(visibleCards: library.cards, now: instant(2027, 1, 1), calendar: makeCalendar())
        let data = try JSONEncoder().encode(snapshot)
        let payload = try #require(try JSONSerialization.jsonObject(with: data) as? [String: [[String: Any]]])
        #expect(Set(payload.keys) == ["days"])
        let rows = try #require(payload["days"])
        #expect(rows.count == 7)
        for row in rows {
            #expect(Set(row.keys) == ["day", "count"])
            #expect(row["count"] as? Int == 1)
            let day = try #require(row["day"] as? [String: Int])
            #expect(Set(day.keys) == ["year", "month", "day"])
        }
        #expect(try JSONDecoder().decode(RecallWidgetSnapshot.self, from: data) == snapshot)
    }

    @Test func linkNeverEncodesOrUsesAnIdentity() throws {
        let url = try #require(URL(string: "tagwerk://recall/study?card=123&deck=456"))
        #expect(AppRoute(url: url) == .recallStudy)
        #expect(AppRoute.recallStudy.url.absoluteString == "tagwerk://recall/study")
        #expect(AppRoute(url: AppRoute.recallStudy.url.appending(path: "123")) == nil)
    }
}
