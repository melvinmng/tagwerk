import Foundation

/// What counts as an unplanned task. The drawer "Ungeplant" of "Planen" and the widget of the same name use this
/// one rule, so they can never name different numbers.
public enum UnplannedRule {
    /// A task is unplanned without a day, and again when its day lies before `today` ("liegen geblieben").
    public static func isUnplanned(assignedDay: PlanDay?, today: PlanDay) -> Bool {
        assignedDay.map { $0 < today } ?? true
    }
}

/// The unplanned tasks as the widget shows them: how many there are and the titles of the first two.
public struct SnapshotUnplanned: Sendable, Hashable, Codable {
    public var count: Int
    public var titles: [String]

    /// Titles the small widget has room for.
    public static let maximumTitles = 2

    public init(count: Int, titles: [String]) {
        self.count = count
        self.titles = titles
    }

    /// `open` are the open tasks, `assignments` the days they are planned for. The titles follow the app-wide
    /// task order (`sortedTasks`).
    public static func make(open: [TaskItem], assignments: [TaskID: PlanDay], today: PlanDay, calendar: Calendar) -> SnapshotUnplanned {
        let unplanned = open.filter { UnplannedRule.isUnplanned(assignedDay: assignments[$0.id], today: today) }
        let titles = sortedTasks(unplanned, calendar: calendar).prefix(maximumTitles).map(\.title)
        return SnapshotUnplanned(count: unplanned.count, titles: Array(titles))
    }
}
