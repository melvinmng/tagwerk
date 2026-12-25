import SwiftUI
import TagwerkCore

/// Important deadlines of the coming days (mockup a, DL2): rows open the deadline, holding offers its menu; marks
/// whose event vanished appear as rows to check. Hidden when there is nothing to show.
struct DeadlineCard: View {
    let model: PlanningModel
    let actions: DeadlineActions
    let day: PlanDay
    /// Set in the preview of a neighbour page: the deadlines of that day.
    @Environment(\.dayPageExtras) private var pageExtras

    var body: some View {
        let deadlines = pageExtras?.upcomingDeadlines ?? model.upcomingDeadlines
        let orphans = model.orphanedMarks
        if !deadlines.isEmpty || !orphans.isEmpty {
            let limit = DeadlineText.previewCount(deadlines, through: max(day, model.today.adding(days: 1, calendar: model.calendar)))
            DaySummaryGroup(identifier: AccessibilityID.DayPlanner.deadlines, title: "Deadlines", icon: "flag", day: day,
                            count: deadlines.count + orphans.count, previewCount: limit + orphans.count) { count in
                ForEach(deadlines.prefix(count - orphans.count)) { deadline in
                    DeadlineRowLabel(deadline: deadline, model: model)
                        .deadlineInteractions(deadline, model: model, actions: actions)
                }
                ForEach(orphans) { orphan in OrphanedMarkRow(orphan: orphan, model: model) }
            }
        }
    }
}
