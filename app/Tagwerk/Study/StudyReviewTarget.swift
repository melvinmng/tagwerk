import Foundation
import TagwerkCore

/// An immutable selection from the same snapshot that produced the row or plan allocation.
/// This value stays in memory. A restored timer cannot infer a unit from its title or position.
struct StudyReviewTarget: Identifiable, Equatable, Sendable {
    private(set) var id = UUID()
    let original: StudyGoalArchive
    let unit: StudyUnit

    init?(goalID: UUID, unitID: UUID, original: StudyGoalArchive) {
        guard original.id == goalID, let unit = original.goal.units.first(where: { $0.id == unitID }) else { return nil }
        self.original = original
        self.unit = unit
    }

    func forSession(_ sessionID: UUID) -> Self {
        var target = self
        target.id = sessionID
        return target
    }

    func answer(_ rating: RecallRating, on day: PlanDay) -> StudyGoalArchive.Answer {
        .init(id: id, unitID: unit.id, day: day, rating: rating)
    }
}
