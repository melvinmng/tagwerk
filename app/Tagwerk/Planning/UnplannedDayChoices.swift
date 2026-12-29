import Foundation
import TagwerkCore

/// Calendar days the drawer can offer for the shown week or month.
struct UnplannedDayChoices {
    let daysFromToday: [PlanDay]

    init(range: ClosedRange<PlanDay>, today: PlanDay, calendar: Calendar, monthContaining anchor: PlanDay? = nil) {
        var choices: [PlanDay] = []
        var day = max(range.lowerBound, today)
        while day <= range.upperBound {
            if anchor.map({ day.year == $0.year && day.month == $0.month }) ?? true {
                choices.append(day)
            }
            day = day.adding(days: 1, calendar: calendar)
        }
        daysFromToday = choices
    }

    func days(for task: TaskItem) -> [PlanDay] {
        guard task.id.source == .github, let start = task.earliestStartDay else { return daysFromToday }
        return daysFromToday.filter { $0 >= start }
    }
}
