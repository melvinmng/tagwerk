import Foundation
import TagwerkCore

/// An immutable selection from the same snapshot that produced the row or plan allocation.
/// This value stays in memory. A restored timer cannot infer a unit from its title or position.
struct StudyReviewTarget: Identifiable, Equatable, Sendable {
    private(set) var id = UUID()
    let original: StudyGoalArchive
    let unit: StudyUnit
    let booking: StudyBlockFocus?
    private(set) var isSessionReview = false

    init?(goalID: UUID, unitID: UUID, original: StudyGoalArchive, booking: StudyBlockFocus? = nil) {
        guard original.id == goalID, let unit = original.goal.units.first(where: { $0.id == unitID }) else { return nil }
        if let booking {
            guard booking.session.allocation.cards == nil, booking.session.original == original, booking.session.allocation.goalID == goalID,
                  booking.session.allocation.unitID == unitID else { return nil }
        }
        self.booking = booking
        self.original = original
        self.unit = unit
    }

    func forSession(_ sessionID: UUID) -> Self {
        var target = self
        target.id = sessionID
        target.isSessionReview = true
        return target
    }

    func answer(_ rating: RecallRating, on day: PlanDay) -> StudyGoalArchive.Answer {
        .init(id: id, unitID: unit.id, day: day, rating: rating)
    }
}
