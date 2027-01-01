import Foundation
import GitHubKit
import TagwerkCore

/// Calendar demand is personal. A project compares all open project items with the same calendar.
enum DeadlineForecastScope: Equatable {
    case calendar(ClosedRange<PlanDay>)
    case project(ProjectProgressReference, facts: [ProjectItemFact], incomplete: Bool)

    static func month(containing day: PlanDay, calendar: Calendar) -> Self {
        let start = PlanDay(year: day.year, month: day.month, day: 1)
        return .calendar(start...monthEnd(containing: day, calendar: calendar))
    }

    private static func monthEnd(containing day: PlanDay, calendar: Calendar) -> PlanDay {
        let last = calendar.range(of: .day, in: .month, for: day.startDate(in: calendar))?.last ?? day.day
        return PlanDay(year: day.year, month: day.month, day: last)
    }

    var isProject: Bool {
        if case .project = self { return true }
        return false
    }

    /// The project facts contain open items outside the personal task list, including other assignees.
    /// Use project field values, never the estimate or deadline of a different board placement.
    func tasks(from items: [TaskItem]) -> [TaskItem] {
        var seen = Set<TaskID>()
        guard case .project(let reference, let facts, _) = self else {
            return items.filter { !$0.isCompleted && seen.insert($0.id).inserted }
        }
        let source: TaskSource = switch reference.kind {
        case .gitHubProject, .gitHubRepository: .github
        case .jira: .jira
        case .remindersList: .reminders
        case .local: .local
        }
        let personal = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let openFacts = facts.filter { $0.isOpen && !$0.isArchived }
        let epics = openFacts.filter { fact in
            source == .github && (fact.labels.contains(GitHubMapping.epicLabel) || fact.issueType?.lowercased() == "epic")
        }
        let epicByID = Dictionary(epics.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let epicByNumber = Dictionary(grouping: epics, by: \.number)
        return openFacts.compactMap { fact in
            let id = TaskID(source: source, rawValue: fact.id)
            guard personal[id]?.isCompleted != true, seen.insert(id).inserted else { return nil }
            let priority = fact.priorityRank.flatMap(Priority.init(rawValue:))
            var item = personal[id] ?? TaskItem(
                id: id, title: fact.title, notes: nil, due: fact.due, priority: priority, estimateMinutes: fact.estimateMinutes,
                isCompleted: false, container: TaskContainer(id: reference.id, name: reference.title, colorHex: nil),
                url: fact.url, version: fact.sourceVersion ?? "", editableFields: [], labels: fact.labels)
            guard source != .reminders || item.container.id == reference.id else { return nil }
            if epicByID[fact.id] != nil { item.isEpic = true }
            // A personal parent ID is authoritative. Other project cards only carry number
            // and title, so accept a unique matching epic in the same repository.
            var parent = item.epic.flatMap { epicByID[$0.id] }
            if item.epic == nil, let link = fact.parent, let repository = fact.repository {
                let matches = epicByNumber[link.number]?.filter { $0.repository == repository && $0.title == link.title }
                if matches?.count == 1 { parent = matches?.first }
            }
            if let parent, let number = parent.number {
                item.epic = EpicInfo(id: parent.id, number: number, title: parent.title, due: parent.due, isEpic: true)
            }
            if reference.kind == .gitHubProject {
                item.due = fact.due
                item.estimateMinutes = fact.estimateMinutes
                item.priority = priority
            } else {
                item.due = item.due ?? fact.due
                item.estimateMinutes = item.estimateMinutes ?? fact.estimateMinutes
            }
            return item
        }
    }

    /// Include the intervening days even on a later page. The activity chart's retrospective
    /// period never truncates the forward-looking project forecast.
    func interval(today: PlanDay, calendar: Calendar, tasks: [TaskItem]) -> ClosedRange<PlanDay> {
        switch self {
        case .calendar(let range):
            return min(today, range.lowerBound)...max(today, range.upperBound)
        case .project:
            let last = tasks.flatMap { [$0.due, $0.epic?.isEpic == true ? $0.epic?.due : nil] }
                .compactMap { $0.map(PlanDay.init) }.max() ?? today
            // Include linked calendar deadlines this month even if the board has no due dates.
            return today...max(Self.monthEnd(containing: today, calendar: calendar), last)
        }
    }
}

struct DeadlineForecastReport {
    struct Limit: Identifiable {
        var id: DueDate { risk.deadline }
        let risk: DeadlineForecast.Risk
        let balance: DeadlineForecast.Balance
        let tasks: [TaskItem]
        let occurrences: [TaskItem]
        let events: [ImportantDeadline]
        let laterMilestones: [TaskItem]
        let epics: [EpicInfo]
        let placements: [SubContainerStatus]

        var shortage: Int { max(balance.nominalShortfallMinutes, balance.correctedShortfallMinutes) }
    }

    struct Day: Identifiable {
        var id: PlanDay { capacity.day }
        let capacity: DeadlineCapacity
        let assignedMinutes: Int
        let missingCount: Int
        let deadlineShortage: Int
        var assignedOverflow: Int { max(0, assignedMinutes - capacity.freeMinutes) }
        var isTight: Bool { deadlineShortage > 0 || assignedOverflow > 0 || capacity.recurringOverflowMinutes > 0 }
    }

    struct Candidate: Identifiable, Equatable {
        var id: TaskID { task.id }
        let task: TaskItem
        let due: DueDate?
        let assignment: PlanDay?
        let earliest: PlanDay
        let latest: PlanDay
        let hasBlocks: Bool

        func permits(_ day: PlanDay) -> Bool { !hasBlocks && day >= earliest && day <= latest }
    }

    let scope: DeadlineForecastScope
    let today: PlanDay
    let calendar: Calendar
    let last: PlanDay
    let limits: [Limit]
    let days: [Day]
    let candidates: [Candidate]
    let usesHistory: Bool
    let simulation: Int?
    let missingCount: Int
    var tightDays: [Day] { days.filter(\.isTight) }
    var peak: Limit? { limits.max { $0.shortage < $1.shortage } }

    init(snapshot: DeadlineCapacitySnapshot, scope: DeadlineForecastScope, active: [TaskItem],
         blockIDs: Set<TaskID>, usesHistory: Bool, simulation: Int?) throws {
        self.scope = scope
        today = snapshot.today
        calendar = snapshot.calendar
        let end = snapshot.days.last?.id ?? snapshot.today
        last = end
        self.usesHistory = usesHistory
        self.simulation = simulation
        let tasks = snapshot.tasks
        let ids = Set(tasks.map(\.id))
        let events = snapshot.events.filter { event in
            guard scope.isProject else { return true }
            guard let key = event.eventID, let task = snapshot.eventLinks[key] else { return false }
            return ids.contains(task)
        }
        let byEvent = Dictionary(grouping: events, by: snapshot.checkpoint(for:))
        var byMilestone: [DueDate: [TaskItem]] = [:]
        var byEpic: [DueDate: [EpicInfo]] = [:]
        var byPlacement: [DueDate: [SubContainerStatus]] = [:]
        let ownEpics = Dictionary(tasks.filter(\.isEpic).map { ($0.id, $0.due) }, uniquingKeysWith: { first, _ in first })
        var seenEpics = Set<TaskID>()
        for item in tasks {
            if let epic = item.epic, epic.isEpic, let due = epic.due, PlanDay(due) <= end {
                let parent = TaskID(source: item.id.source, rawValue: epic.id)
                if ownEpics[parent] != due, seenEpics.insert(parent).inserted {
                    byEpic[due, default: []].append(epic)
                }
            }
            if !scope.isProject {
                for placement in item.statuses {
                    guard let due = placement.due, PlanDay(due) <= end else { continue }
                    if byPlacement[due]?.contains(where: { $0.subContainerID == placement.subContainerID }) != true {
                        byPlacement[due, default: []].append(placement)
                    }
                }
            }
        }
        // A task contributes demand once, at its earliest effective deadline. Later board,
        // epic and calendar limits remain independent checkpoints for the cumulative balance.
        let recurring = snapshot.recurringTaskIDs
        let selected = tasks.compactMap { original -> TaskItem? in
            var task = original
            if !scope.isProject {
                for placement in task.statuses { task.due = earlierLimit(task.due, placement.due) }
            }
            guard let due = snapshot.deadline(for: task), PlanDay(due) <= end else { return nil }
            if original.priority == .p1 || original.isEpic, let own = original.due, PlanDay(own) <= end,
               own != due || recurring.contains(original.id) || original.recurrence != nil {
                byMilestone[own, default: []].append(original)
            }
            return task
        }
        let checkpoints = Set(byEvent.keys).union(byEpic.keys).union(byPlacement.keys).union(byMilestone.keys)
        let forecast = try snapshot.forecast(for: selected, checkpoints: Array(checkpoints), defaultTaskMinutes: simulation)
        let lookup = Dictionary(selected.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let personal = Dictionary(active.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let blocked = blockIDs.union(snapshot.days.flatMap(\.pendingBlockTaskIDs))
        var shortages: [PlanDay: Int] = [:]
        var missing = Set<TaskID>()
        var choices: [Candidate] = []
        func addChoice(_ id: TaskID, due: DueDate?) {
            guard let task = personal[id], !task.isCompleted else { return }
            let assigned = snapshot.assignments[id]
            let current = assigned.flatMap { $0 >= snapshot.today ? $0 : nil } ?? due.map(PlanDay.init)
            guard let current else { return }
            let first = max(snapshot.today, task.id.source == .github ? task.earliestStartDay ?? snapshot.today : snapshot.today)
            let previous = current.adding(days: -1, calendar: snapshot.calendar)
            let last = min(previous, max(due.map(PlanDay.init) ?? end, snapshot.today))
            guard first <= last || blocked.contains(id) else { return }
            choices.append(Candidate(task: task, due: due, assignment: assigned, earliest: first, latest: last,
                                     hasBlocks: blocked.contains(id)))
        }
        var rows: [Limit] = []
        for risk in forecast.risks {
            let due = risk.deadline
            let day = PlanDay(due)
            let milestones = byMilestone[due] ?? []
            let flagged = Set(milestones.map(\.id))
            let occurrences = risk.occurrenceIDs.filter { !flagged.contains($0) }.compactMap { lookup[$0] }
            let row = Limit(risk: risk, balance: risk.simulated ?? risk.known, tasks: risk.taskIDs.compactMap { lookup[$0] },
                            occurrences: occurrences, events: byEvent[due] ?? [], laterMilestones: milestones,
                            epics: byEpic[due] ?? [], placements: byPlacement[due] ?? [])
            rows.append(row)
            shortages[day] = max(shortages[day] ?? 0, row.shortage)
            for id in risk.taskIDs {
                if (lookup[id]?.estimateMinutes ?? 0) <= 0 { missing.insert(id) }
                addChoice(id, due: due)
            }
        }
        limits = rows
        // Untimed assignments are a separate day-level warning, never a second capacity deduction.
        var missingByDay: [PlanDay: Int] = [:]
        var assigned: [PlanDay: Int] = [:]
        for var task in tasks where !recurring.contains(task.id) && task.recurrence == nil {
            guard let day = snapshot.assignments[task.id], day >= snapshot.today, day <= end else { continue }
            // An undated assignment can overbook a day even without a deadline in the interval.
            if lookup[task.id] == nil { addChoice(task.id, due: snapshot.deadline(for: task)) }
            if (task.estimateMinutes ?? 0) <= 0 {
                missing.insert(task.id)
                missingByDay[day, default: 0] += 1
                task.estimateMinutes = simulation
            }
            let remaining = snapshot.effort(for: task).remainingMinutes ?? 0
            let (total, overflow) = (assigned[day] ?? 0).addingReportingOverflow(remaining)
            guard !overflow else { throw DeadlineForecast.CalculationError.minuteOverflow }
            assigned[day] = total
        }
        candidates = choices
        missingCount = missing.count
        days = forecast.days.map {
            Day(capacity: $0, assignedMinutes: assigned[$0.day] ?? 0, missingCount: missingByDay[$0.day] ?? 0,
                deadlineShortage: shortages[$0.day] ?? 0)
        }
    }
}
