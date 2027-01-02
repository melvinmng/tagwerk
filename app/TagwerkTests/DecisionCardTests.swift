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

    @Test func sourceLinksRoundTripWithoutNamesAndPreserveOlderLocalReferences() throws {
        let local = UUID()
        let old = Data("{\"localTaskID\":\"\(local.uuidString)\"}".utf8)
        var links = try JSONDecoder().decode(DecisionLinks.self, from: old)
        #expect(links.taskID == TaskID(source: .local, rawValue: local.uuidString))
        for source in [TaskSource.github, .jira, .reminders] {
            links.taskID = TaskID(source: source, rawValue: "example:42")
            #expect(links.isValid)
            #expect(links.localTaskID == nil)
            let data = try JSONEncoder().encode(links)
            #expect(try JSONDecoder().decode(DecisionLinks.self, from: data) == links)
            #expect(!String(decoding: data, as: UTF8.self).contains("title"))
        }
        links.localTaskID = local
        #expect(!links.isValid)
        links.taskID = TaskID(source: .github, rawValue: " ")
        #expect(!links.isValid)
        links.taskID = nil
        #expect(links == DecisionLinks())
    }

    @Test func morningShowsDueOnlyAndWeekUsesActualCompletionAndCarriesOverOpenCards() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = day.adding(days: -1, calendar: calendar)
        let prior = start.adding(days: -7, calendar: calendar)
        var input = draft
        let due = try #require(input.card(at: now))
        input.reviewDay = prior
        let overdue = try #require(input.card(at: now))
        var closed = try #require(input.card(at: now))
        closed.review = DecisionReview(completedAt: day.startDate(in: calendar), occurred: true, result: "OK", lessons: "Repeat")
        input.reviewDay = start.adding(days: 6, calendar: calendar)
        let future = try #require(input.card(at: now))
        input.reviewDay = start.adding(days: 7, calendar: calendar)
        let next = try #require(input.card(at: now))
        let cards = [due, future, overdue, closed, next]
        #expect(DecisionReviewScope.morning(day).rows(in: cards, calendar: calendar) == [overdue, due])
        let week = DecisionReviewScope.week(start: start, today: day)
        #expect(Set(week.rows(in: cards, calendar: calendar).map(\.id)) == [overdue.id, closed.id, due.id, future.id])
        let previous = DecisionReviewScope.week(start: prior, today: day)
        #expect(previous.rows(in: cards, calendar: calendar) == [overdue])
    }
}
