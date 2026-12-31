import Foundation
import TagwerkCore

struct DecisionDraft: Equatable {
    var question = ""
    var options = ["", ""]
    var choice: Int?
    var assumptions = ""
    var prediction = ""
    var confidence = 50
    var reviewDay: PlanDay
    var links = DecisionLinks()

    func card(at date: Date) -> DecisionCard? {
        guard let choice else { return nil }
        let card = DecisionCard(id: UUID(), createdAt: date, question: question.trimmedInput,
                                options: options.map(\.trimmedInput), choice: choice,
                                assumptions: assumptions.trimmedInput, confidence: confidence,
                                prediction: prediction.trimmedInput, reviewDay: reviewDay, links: links)
        return card.isValid ? card : nil
    }
}

struct DecisionReviewDraft: Equatable {
    var occurred: Bool?
    var result = ""
    var lessons = ""

    func review(at date: Date) -> DecisionReview? {
        guard let occurred else { return nil }
        let review = DecisionReview(completedAt: date, occurred: occurred,
                                    result: result.trimmedInput, lessons: lessons.trimmedInput)
        return review.isValid ? review : nil
    }
}

private extension String {
    var trimmedInput: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
