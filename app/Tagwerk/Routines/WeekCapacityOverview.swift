import Foundation
import RemindersKit
import TagwerkCore

/// One row per task across the week. A planned task keeps its due date on the same row.
struct WeekCapacityOverview {
    struct Row: Identifiable {
        var id: TaskID { task.id }
        let task: TaskItem
        let assigned: PlanDay?
        let blocks: [PlanDay]
        let effort: PlanningEffort?
        let choices: [PlanDay]
        let isRecurring: Bool
        let occurrenceMinutes: Int?
    }

    struct Day: Identifiable {
        var id: PlanDay { source.id }
        let source: DeadlineCapacitySnapshot.Day
        let rows: [Row]
        let isPast: Bool
        let events: [ImportantDeadline]

        /// The first visible occurrence carries the task details. Keep later occurrences and
        /// series outside the task list visible without repeating the same deadline.
        var additionalOccurrences: [RecurringItem] {
            let detailed = Set(rows.filter { $0.occurrenceMinutes != nil }.map(\.id))
            return source.occurrences.filter { !detailed.contains($0.taskID) }
        }

        /// Uncovered assigned effort only. Calendar blocks and occurrences already reduced free time.
        var assignedMinutes: Int {
            guard !isPast else { return 0 }
            let total = rows.filter { $0.assigned == id }.reduce(Int128.zero) { $0 + Int128($1.effort?.remainingMinutes ?? 0) }
            return Int(clamping: total)
        }
    }

    let today: PlanDay
    let hasCalendarAccess: Bool
    let days: [Day]
    let earlier: [Row]
    let deadlines: [TaskItem]

    init(snapshot: DeadlineCapacitySnapshot, week: PlanDay, activeIDs: Set<TaskID>,
         otherBlockDays: [TaskID: Set<PlanDay>] = [:]) {
        let calendar = snapshot.calendar
        let range = week...week.adding(days: 6, calendar: calendar)
        let choices = UnplannedDayChoices(range: range, today: snapshot.today, calendar: calendar)
        let tasks = snapshot.tasks.compactMap { original -> TaskItem? in
            var task = original
            task.due = snapshot.deadline(for: original)
            if let due = task.due, snapshot.days.contains(where: {
                $0.id == PlanDay(due) && $0.completedOccurrenceIDs.contains(task.id)
            }) { return nil }
            return task
        }
        let due = WeekPlanningRules.deadlineTasks(tasks, plannedWeek: week, calendar: calendar)
        let dueIDs = Set(due.map(\.id))
        var firstOccurrence: [TaskID: (day: PlanDay, minutes: Int)] = [:]
        for day in snapshot.days {
            for item in day.occurrences where firstOccurrence[item.taskID] == nil {
                firstOccurrence[item.taskID] = (day.id, item.minutes)
            }
        }
        let recurringIDs = snapshot.recurringTaskIDs
        let pendingBlocks = Set(snapshot.days.flatMap(\.pendingBlockTaskIDs))
        let events = snapshot.events.filter { event in
            guard let eventID = event.eventID, let taskID = snapshot.eventLinks[eventID],
                  let linked = due.first(where: { $0.id == taskID }) else { return true }
            return event.title != linked.title || linked.due != snapshot.checkpoint(for: event)
        }
        var byDay: [PlanDay: [Row]] = [:]
        var earlier: [Row] = []
        for task in sortedTasks(tasks, calendar: calendar) {
            let assigned = snapshot.assignments[task.id]
            let inWeek = snapshot.days.filter { $0.blockTaskIDs.contains(task.id) }.map(\.id)
            let outside = otherBlockDays[task.id] ?? []
            let blocks = (inWeek + outside).sorted()
            let recurring = recurringIDs.contains(task.id)
            let occurrence = firstOccurrence[task.id]
            let planned = occurrence?.day ?? assigned.flatMap { range.contains($0) ? $0 : nil } ?? inWeek.first
            guard planned != nil || dueIDs.contains(task.id) else { continue }
            let canAssign = snapshot.hasCalendarAccess && dueIDs.contains(task.id) && (assigned.map { $0 < snapshot.today } ?? true)
                && outside.isEmpty && !pendingBlocks.contains(task.id) && !recurring && activeIDs.contains(task.id)
            let row = Row(task: task, assigned: assigned, blocks: blocks, effort: recurring ? nil : snapshot.effort(for: task),
                          choices: canAssign ? choices.days(for: task) : [], isRecurring: recurring,
                          occurrenceMinutes: occurrence?.minutes)
            if let day = planned ?? task.due.map(PlanDay.init), range.contains(day) {
                byDay[day, default: []].append(row)
            } else {
                earlier.append(row)
            }
        }
        self.today = snapshot.today
        self.hasCalendarAccess = snapshot.hasCalendarAccess
        self.deadlines = due
        self.earlier = earlier
        self.days = snapshot.days.map { day in
            Day(source: day, rows: byDay[day.id] ?? [], isPast: day.id < snapshot.today, events: events.filter { $0.day == day.id })
        }
    }

    func row(for id: TaskID) -> Row? {
        earlier.first { $0.id == id } ?? days.lazy.compactMap { $0.rows.first { $0.id == id } }.first
    }
}

extension DeadlineCapacityService {
    func weekOverview(start: PlanDay) async throws -> WeekCapacityOverview {
        let range = start...start.adding(days: 6, calendar: planning.calendar)
        let snapshot = try await snapshot(in: range)
        return weekOverview(in: range, snapshot: snapshot)
    }

    private func weekOverview(in range: ClosedRange<PlanDay>, snapshot: DeadlineCapacitySnapshot) -> WeekCapacityOverview {
        // The normal assignment action would ask about moving or deleting a future plan block,
        // even outside this week. Keep those rows informational here and leave the blocks alone.
        let groups = snapshot.hasCalendarAccess ? planning.blocks.blocksByTask(after: snapshot.asOf) : [:]
        let future = groups.values.flatMap { $0 }
        let deadlines = planning.deadlineIDs(in: future, marked: planning.deadlineMarks.markedIDs(in: future))
        var outside: [TaskID: Set<PlanDay>] = [:]
        for (id, blocks) in groups {
            for block in blocks where !block.isCancelled && !block.isAllDay && !deadlines.contains(block.id) {
                let day = PlanDay(date: block.start, calendar: snapshot.calendar)
                if !range.contains(day) { outside[id, default: []].insert(day) }
            }
        }
        let active = Set(planning.taskList.activeItems(in: snapshot.tasks).map(\.id))
        return WeekCapacityOverview(snapshot: snapshot, week: range.lowerBound, activeIDs: active, otherBlockDays: outside)
    }

    /// Recheck the task, calendar and date constraints before the local write. Never move or delete a block.
    func assign(_ task: TaskItem, to day: PlanDay, week: PlanDay, replacing previous: PlanDay? = nil) async throws -> Bool {
        let range = week...week.adding(days: 6, calendar: planning.calendar)
        let snapshot = try await snapshot(in: range)
        let current = weekOverview(in: range, snapshot: snapshot)
        let id = task.id
        guard let row = current.row(for: id), row.task == task, row.assigned == previous,
              row.choices.contains(day), day >= planning.today, planning.canAssign(id, to: day) else { return false }
        // The list fetch may have been in flight during an external edit. Compare the refreshed
        // source task before applying any earlier calendar deadline shown on the row.
        if id.source == .reminders {
            guard planning.reminderStore.accessState == .fullAccess,
                  let source = snapshot.tasks.first(where: { $0.id == id }),
                  currentReminder(planning.reminderStore.reminder(id: id.rawValue), for: source) == source else { return false }
        }
        guard planning.calendarStore.calendarAccessState == .fullAccess,
              try planning.planStore.assignIfUnchanged(id, to: day, replacing: previous) else { return false }
        await planning.reload()
        return true
    }
}
