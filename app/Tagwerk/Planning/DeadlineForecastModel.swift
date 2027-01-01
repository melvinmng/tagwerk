import Foundation
import Observation
import RemindersKit
import TagwerkCore

extension DeadlineCapacityService {
    enum ForecastError: Error { case noCalendar, changed }

    func report(for scope: DeadlineForecastScope, simulate: Bool) async throws -> DeadlineForecastReport {
        guard planning.calendarStore.calendarAccessState == .fullAccess else { throw ForecastError.noCalendar }
        let now = planning.now()
        let calendar = planning.calendar
        let today = PlanDay(date: now, calendar: calendar)
        let tasks = scope.tasks(from: planning.taskList.items)
        let range = scope.interval(today: today, calendar: calendar, tasks: tasks)
        let snapshot = try await snapshot(in: range, asOf: now, forecastTasks: scope.isProject ? tasks : nil)
        try Task.checkCancellation()
        guard snapshot.hasCalendarAccess else { throw ForecastError.noCalendar }
        guard tasks == scope.tasks(from: planning.taskList.items), calendar == snapshot.calendar, today == planning.today else {
            throw ForecastError.changed
        }
        let settings = planning.settings
        let blocks = planning.blocks.blocksByTask(after: now)
        let deadlines = planning.deadlineEventIDs(among: blocks.values.flatMap { $0 })
        let blocked = Set(blocks.compactMap { id, events in
            events.contains { !$0.isCancelled && !$0.isAllDay && !deadlines.contains($0.id) } ? id : nil
        })
        // Project-only rows contribute demand, but only personal tasks can be advanced.
        let reminders = Dictionary(uniqueKeysWithValues: snapshot.tasks.filter { $0.id.source == .reminders }.map { ($0.id, $0) })
        let personal = planning.taskList.items.compactMap { task in
            task.id.source == .reminders ? reminders[task.id] : task
        }
        return try DeadlineForecastReport(snapshot: snapshot, scope: scope, active: planning.taskList.activeItems(in: personal),
                                          blockIDs: blocked, usesHistory: settings.effortHistoryInPlanning,
                                          simulation: simulate ? settings.defaultTaskMinutes : nil)
    }

    /// Move only a local day assignment. Editing blocks goes through the full task editor instead.
    func advance(_ candidate: DeadlineForecastReport.Candidate, to day: PlanDay, in scope: DeadlineForecastScope) async throws {
        let fresh = try await report(for: scope, simulate: false)
        guard let current = fresh.candidates.first(where: { $0.id == candidate.id }),
              current == candidate, current.permits(day), planning.canAssign(current.id, to: day),
              planning.reminderTasks.current(current.task) == current.task,
              try planning.planStore.assignIfUnchanged(current.id, to: day, replacing: current.assignment) else {
            throw ForecastError.changed
        }
        await planning.reload()
    }
}

@Observable @MainActor
final class DeadlineForecastModel {
    enum State {
        case loading, noCalendar, failed
        case loaded(DeadlineForecastReport)
    }

    private(set) var state: State = .loading
    var simulate = false
    var refresh = 0
    @ObservationIgnored private var version = 0
    @ObservationIgnored private var lastScope: DeadlineForecastScope?

    func load(scope: DeadlineForecastScope, service: DeadlineCapacityService) async {
        version += 1
        let current = version
        if lastScope != scope {
            state = .loading
            lastScope = scope
        }
        do {
            let report = try await service.report(for: scope, simulate: simulate)
            guard version == current, !Task.isCancelled else { return }
            state = .loaded(report)
        } catch {
            guard version == current, !Task.isCancelled else { return }
            if case DeadlineCapacityService.ForecastError.noCalendar = error {
                state = .noCalendar
            } else {
                state = .failed
            }
        }
    }
}
