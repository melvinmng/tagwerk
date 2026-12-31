import Foundation
import SwiftData
import TagwerkCore

/// A snapshot of local records. No Health store or remote provider is needed.
@MainActor
struct PatternSignalReader {
    let context: ModelContext
    let calendar: Calendar
    let sleepSession: SleepSession?
    let now: Date
    let countsForeignNutrition: Bool
    let steps: [PlanDay: Int]
    let excludedTaskKeys: () throws -> Set<String>

    enum Failure: Error { case unavailable }

    func table(window: ClosedRange<PlanDay>, selected: Set<DailySignal>, period: SignalTable.Period) throws -> SignalTable {
        var result = PatternObservations(window: window, calendar: calendar, selected: selected)
        if selected.contains(.inBedMinutes) {
            guard let sleepSession, let query = SleepWeek.queryInterval(for: result.interval, calendar: calendar) else {
                throw Failure.unavailable
            }
            try sleepSession.requireCompleteHistory()
            let nights = try sleepSession.history.nights(endingIn: query.start..<query.end)
            result.addTimers(nights, now: now)
        }
        if selected.contains(.steps) {
            for (day, count) in steps { result.add(Double(count), for: .steps, on: day) }
        }
        if !selected.isDisjoint(with: [.waterMilliliters, .eatenKcal]) {
            addNutrition(to: &result)
        }
        if selected.contains(.manualHabitCount) {
            let manual = HabitSource.manual.rawValue
            let records = try context.fetch(FetchDescriptor<HabitRecord>(predicate: #Predicate { $0.source == manual }))
            let ids = Set(records.map(\.id))
            for (id, days) in HabitStore(context: context).checks(in: window) where ids.contains(id) {
                for day in days { result.add(1, for: .manualHabitCount, on: day) }
            }
        }
        if !selected.isDisjoint(with: [.focusMinutes, .estimationErrorMinutes, .highLoadShare]) {
            try addTaskSignals(to: &result)
        }
        return try result.table(period: period)
    }

    private func addNutrition(to result: inout PatternObservations) {
        let intake = IntakeStore(context: context)
        if result.selected.contains(.waterMilliliters) {
            for drink in intake.drinks(in: result.interval) {
                result.add(Double(drink.milliliters), for: .waterMilliliters, on: PlanDay(date: drink.date, calendar: calendar))
            }
        }
        if result.selected.contains(.eatenKcal) {
            for meal in intake.meals(in: result.interval) where !meal.items.isEmpty {
                result.add(meal.kcal, for: .eatenKcal, on: PlanDay(date: meal.date, calendar: calendar))
            }
        }
        guard countsForeignNutrition else { return }
        let window = result.window
        for reading in DayHealthStore(context: context).values(from: window.lowerBound, to: window.upperBound) {
            if let water = reading.foreign.waterMilliliters { result.add(water, for: .waterMilliliters, on: reading.day) }
            if let kcal = reading.foreign.kcal { result.add(kcal, for: .eatenKcal, on: reading.day) }
        }
    }

    private func addTaskSignals(to result: inout PatternObservations) throws {
        let excluded = try excludedTaskKeys()
        var local = FetchDescriptor<LocalTask>()
        local.propertiesToFetch = [\.id, \.isCompleted, \.completedAt]
        let tasks = try context.fetch(local)
        let allowed = Set(tasks.map { TaskID(source: .local, rawValue: $0.id.uuidString).key }).subtracting(excluded)
        let interval = result.interval
        let start = interval.start, end = interval.end
        if result.selected.contains(.focusMinutes) {
            var descriptor = FetchDescriptor<FocusSessionRecord>(predicate: #Predicate {
                $0.start < end && $0.endedAt != nil
            })
            descriptor.propertiesToFetch = [\.taskKey, \.blockEventID, \.start, \.endedAt, \.outcomeRaw,
                                            \.settingsJSON, \.pausesJSON, \.skipsJSON, \.pausedSince]
            for session in try context.fetch(descriptor) {
                guard let stop = session.endedAt, stop > start,
                      session.outcome == .completed || session.outcome == .aborted,
                      session.taskKey.map(allowed.contains) ?? (session.blockEventID == nil) else { continue }
                for work in FocusTimerRules.workIntervals(of: session.state) { result.addWork(work) }
            }
        }
        if result.selected.contains(.estimationErrorMinutes) {
            for sample in FocusStore(context: context).samples(in: interval)
            where sample.sourceRaw == TaskSource.local.rawValue && allowed.contains(sample.taskKey) {
                result.addEffort(actual: sample.actualMinutes, estimate: sample.estimateMinutes, at: sample.completedAt)
            }
        }
        guard result.selected.contains(.highLoadShare) else { return }
        // A later edit cannot reconstruct an old rating. Pruned ratings remain unknown.
        var completions: [TaskID: Set<Date>] = [:]
        func include(_ uuid: UUID, _ date: Date) {
            let id = TaskID(source: .local, rawValue: uuid.uuidString)
            guard allowed.contains(id.key), date >= start, date < end else { return }
            completions[id, default: []].insert(date)
        }
        for task in tasks where task.isCompleted {
            if let date = task.completedAt { include(task.id, date) }
        }
        let descriptor = FetchDescriptor<LocalOccurrenceCompletion>(predicate: #Predicate {
            $0.completedAt >= start && $0.completedAt < end
        })
        for occurrence in try context.fetch(descriptor) { include(occurrence.taskID, occurrence.completedAt) }
        let loads = TaskLoadStore(context: context).stored(for: Set(completions.keys))
        for (id, dates) in completions {
            guard let rating = loads[id], rating.source == .manual else { continue }
            for date in dates { result.addRating(rating.level, recorded: rating.updatedAt, completed: date) }
        }
    }
}
