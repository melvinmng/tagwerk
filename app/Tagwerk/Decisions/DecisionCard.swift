import Foundation
import TagwerkCore

/// References carry no display names, external URLs, amounts or calculator inputs.
struct DecisionLinks: Codable, Equatable, Sendable {
    enum Project: Codable, Hashable, Sendable {
        case local
        case remindersList(String)
        case gitHubProject(String)
    }

    var project: Project?
    var localTaskID: UUID?
    var calculationID: UUID?

    var isValid: Bool {
        switch project {
        case .remindersList(let id), .gitHubProject(let id):
            !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .local, nil: true
        }
    }
}

struct DecisionReview: Codable, Equatable, Sendable {
    let completedAt: Date
    let occurred: Bool
    let result: String
    let lessons: String

    var isValid: Bool {
        !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !lessons.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// A forecast remains unchanged once recorded. A review adds the outcome exactly once.
struct DecisionCard: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let createdAt: Date
    let question: String
    let options: [String]
    let choice: Int
    let assumptions: String
    let confidence: Int
    let prediction: String
    let reviewDay: PlanDay
    private(set) var links: DecisionLinks
    var review: DecisionReview?

    var isValid: Bool {
        let cleaned = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard options.count >= 2, options.indices.contains(choice), !cleaned.contains(""),
              Set(cleaned).count == options.count, (0...100).contains(confidence),
              [question, assumptions, prediction].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              links.isValid, review?.isValid != false else { return false }
        return DecisionReviewDate.isValid(reviewDay)
    }

    func replacingProject(_ project: DecisionLinks.Project?) -> Self {
        var copy = self
        copy.links.project = project
        return copy
    }

    func isDue(on day: PlanDay) -> Bool {
        review == nil && reviewDay <= day
    }

    var observation: DecisionCalibration.Observation? {
        guard let review, review.isValid else { return nil }
        return DecisionCalibration.Observation(confidence: confidence, occurred: review.occurred)
    }

    /// The scheduler receives only an identifier and a civil day.
    var pendingReview: DecisionReviewDate? {
        review == nil ? DecisionReviewDate(id: id, day: reviewDay) : nil
    }
}

struct DecisionReviewDate: Identifiable, Equatable, Sendable, Comparable {
    let id: UUID
    let day: PlanDay

    static func isValid(_ day: PlanDay) -> Bool {
        guard (1...9999).contains(day.year), (1...12).contains(day.month), (1...31).contains(day.day) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return PlanDay(date: day.startDate(in: calendar), calendar: calendar) == day
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.day, lhs.id.uuidString) < (rhs.day, rhs.id.uuidString)
    }
}
