import Foundation
import TagwerkCore

/// Only the complete list has offsets that can be used to change the stored order.
struct HabitListSearch {
    let query: String
    let results: [Habit]

    var canReorder: Bool { query.isEmpty && results.count > 1 }

    init(habits: [Habit], query: String) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !self.query.isEmpty else {
            results = habits
            return
        }

        let needle = SearchText.fold(self.query)
        results = habits.filter { habit in
            if SearchText.fold(habit.name).contains(needle) { return true }
            guard habit.source != .manual else { return false }
            return SearchText.fold(HabitText.sourceTitle(habit.source)).contains(needle)
        }
    }
}
