import Foundation
import TagwerkCore

/// The two sections of the waiting marks in the task list (WA2a): "Nachfassen" at the top, "Warte auf" at the end. They follow the
/// source filter like every other section. A task stands in exactly one of the date sections, "Nachfassen" and "Warte auf".
extension TaskListModel {
    /// Tasks whose follow-up day is reached, the longest overdue first. Without a mark nothing is here.
    var followUpItems: [TaskItem] {
        let today = waitingToday
        let rows = sortedTasks(items.filter { filter.sources.contains($0.id.source) && waitingState(of: $0, today: today) == .followUpDue }, calendar: calendar)
        return WaitingRule.followUpOrder(rows) { waitingMarks[$0.id.key]?.followUp }
    }

    /// Resting tasks, the earliest follow-up day first and tasks without a day last.
    var waitingItems: [TaskItem] {
        let today = waitingToday
        let rows = sortedTasks(items.filter { filter.sources.contains($0.id.source) && waitingState(of: $0, today: today) == .dormant }, calendar: calendar)
        return WaitingRule.dormantOrder(rows) { waitingMarks[$0.id.key]?.followUp }
    }

    /// Hint rows of marks whose task is gone and whose follow-up day is reached (A7).
    var followUpDetached: [WaitingMarkValue] {
        let today = waitingToday
        let rows = shownDetachedMarks.filter { ($0.followUp ?? .distantFuture) <= today }
        return WaitingRule.followUpOrder(rows) { $0.followUp }
    }

    /// Hint rows of the other marks whose task is gone.
    var waitingDetached: [WaitingMarkValue] {
        let today = waitingToday
        let rows = shownDetachedMarks.filter { ($0.followUp ?? .distantFuture) > today }
        return WaitingRule.dormantOrder(rows) { $0.followUp }
    }

    /// The tasks a person can see and select: the date sections, "Nachfassen" and, only while it is open, "Warte auf".
    func visibleTaskIDs(waitingExpanded: Bool) -> Set<TaskID> {
        var ids = Set(sections.flatMap(\.1).map(\.id))
        ids.formUnion(followUpItems.map(\.id))
        if waitingExpanded { ids.formUnion(waitingItems.map(\.id)) }
        return ids
    }

    /// The badge of a task row; `nil` without a mark.
    func waitingBadge(for item: TaskItem, locale: Locale = .current) -> WaitingBadge? {
        WaitingText.badge(info: waitingMarks[item.id.key], state: waitingState(of: item), due: item.due, today: waitingToday,
                          calendar: calendar, locale: locale)
    }

    private var shownDetachedMarks: [WaitingMarkValue] {
        detachedWaitingMarks.filter { mark in mark.taskID.map { filter.sources.contains($0.source) } ?? false }
    }
}

private extension PlanDay {
    /// A day after every real one: a mark without a follow-up day never counts as reached.
    static let distantFuture = PlanDay(year: 9999, month: 12, day: 31)
}
