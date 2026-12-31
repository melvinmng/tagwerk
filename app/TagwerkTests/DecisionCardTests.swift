import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct DecisionCardTests {
    private let day = PlanDay(year: 2028, month: 2, day: 29)
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

    private var draft: DecisionDraft {
        DecisionDraft(question: "  Route? ", options: [" River", "Hill "], choice: 1,
                      assumptions: "Dry", prediction: "Back by noon", confidence: 80, reviewDay: day)
    }

    @Test func trimsInputsAndRejectsAmbiguousOrInvalidForecasts() throws {
        var input = draft
        let card = try #require(input.card(at: now))
        #expect(card.question == "Route?")
        #expect(card.options == ["River", "Hill"])
        #expect(card.choice == 1)
        input.choice = nil
        #expect(input.card(at: now) == nil)
        input.choice = 2
        #expect(input.card(at: now) == nil)
        input.choice = 0
        for options in [["Only"], ["A", " a "], ["A", " \n "]] {
            input.options = options
            #expect(input.card(at: now) == nil)
        }
        input = draft
        input.reviewDay.year = 2027
        #expect(input.card(at: now) == nil)
        input = draft
        input.links.project = .remindersList(" ")
        #expect(input.card(at: now) == nil)
        input = draft
        input.assumptions = "  "
        #expect(input.card(at: now) == nil)
        input = draft
        input.confidence = -1
        #expect(input.card(at: now) == nil)
    }

    @Test func roundTripContainsOnlyReferenceIDsAndReviewRequiresAnExplicitOutcome() throws {
        var input = draft
        input.links = DecisionLinks(project: .gitHubProject("P01"), localTaskID: UUID(), calculationID: UUID())
        var card = try #require(input.card(at: now))
        let encoded = try JSONEncoder().encode(card)
        #expect(try JSONDecoder().decode(DecisionCard.self, from: encoded) == card)
        let json = String(decoding: encoded, as: UTF8.self)
        #expect(!json.contains("title"))
        #expect(!json.contains("parameters"))
        #expect(card.pendingReview == DecisionReviewDate(id: card.id, day: day))
        #expect(card.observation == nil)
        #expect(!card.isDue(on: PlanDay(year: 2028, month: 2, day: 28)))
        #expect(card.isDue(on: day))
        #expect(card.isDue(on: PlanDay(year: 2028, month: 3, day: 1)))
        var review = DecisionReviewDraft(result: "Late", lessons: "Start earlier")
        #expect(review.review(at: now) == nil)
        review.occurred = false
        let completed = try #require(review.review(at: now))
        card.review = completed
        #expect(card.pendingReview == nil)
        #expect(!card.isDue(on: day))
        #expect(card.observation == DecisionCalibration.Observation(confidence: 80, occurred: false))
        review.lessons = " "
        #expect(review.review(at: now) == nil)
    }

    @Test func onlyCompletedReviewsContributeToTheThreshold() throws {
        var cards = try (0..<11).map { _ in try #require(draft.card(at: now)) }
        let review = DecisionReview(completedAt: now, occurred: true, result: "On time", lessons: "Repeat")
        for index in 0..<9 { cards[index].review = review }
        #expect(DecisionCalibration.bins(for: cards.compactMap(\.observation)).isEmpty)
        cards[9].review = review
        let bins = DecisionCalibration.bins(for: cards.compactMap(\.observation))
        #expect(bins.first?.hits == 10)
        #expect(cards.compactMap(\.pendingReview).map(\.id) == [cards[10].id])
    }
}
