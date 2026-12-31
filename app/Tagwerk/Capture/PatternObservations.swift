import Foundation
import TagwerkCore

/// Only the requested pair can reach a table, including its numeric exports.
struct PatternObservations {
    let window: ClosedRange<PlanDay>
    let calendar: Calendar
    let selected: Set<DailySignal>
    private var values: [PlanDay: [DailySignal: Double]] = [:]
    private var errors: [PlanDay: [Double]] = [:]
    private var ratings: [PlanDay: [CognitiveLoad]] = [:]

    init(window: ClosedRange<PlanDay>, calendar: Calendar, selected: Set<DailySignal>) {
        self.window = window
        self.calendar = calendar
        self.selected = selected
    }

    var interval: DateInterval {
        DateInterval(start: window.lowerBound.startDate(in: calendar),
                     end: window.upperBound.adding(days: 1, calendar: calendar).startDate(in: calendar))
    }

    mutating func add(_ value: Double, for signal: DailySignal, on day: PlanDay) {
        guard selected.contains(signal), window.contains(day) else { return }
        values[day, default: [:]][signal, default: 0] += value
    }

    mutating func addTimers(_ nights: [Night], now: Date) {
        let bounds = interval
        let report = SleepWeek(nights: nights, samples: [], endingIn: bounds.start..<bounds.end, calendar: calendar, now: now)
        guard let bed = report.inBed else { return }
        for (day, duration) in bed.durationsByDay {
            add(duration / 60, for: .inBedMinutes, on: PlanDay(date: day, calendar: calendar))
        }
    }

    mutating func addWork(_ work: DateInterval) {
        let bounds = interval
        var cursor = max(bounds.start, work.start)
        let end = min(bounds.end, work.end)
        while cursor < end {
            let day = PlanDay(date: cursor, calendar: calendar)
            let next = min(day.adding(days: 1, calendar: calendar).startDate(in: calendar), end)
            guard next > cursor else { break }
            add(next.timeIntervalSince(cursor) / 60, for: .focusMinutes, on: day)
            cursor = next
        }
    }

    mutating func addEffort(actual: Int, estimate: Int?, at date: Date) {
        let day = PlanDay(date: date, calendar: calendar)
        guard window.contains(day), selected.contains(.estimationErrorMinutes),
              let estimate, estimate > 0, actual >= 0 else { return }
        errors[day, default: []].append(Double(actual - estimate))
    }

    mutating func addRating(_ level: CognitiveLoad, recorded: Date, completed: Date) {
        let day = PlanDay(date: completed, calendar: calendar)
        guard window.contains(day), selected.contains(.highLoadShare), recorded <= completed else { return }
        ratings[day, default: []].append(level)
    }

    func table(period: SignalTable.Period) throws -> SignalTable {
        var result = values
        for (day, samples) in errors {
            let sorted = samples.sorted()
            let median = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
            result[day, default: [:]][.estimationErrorMinutes] = median
        }
        for (day, samples) in ratings {
            let high = samples.filter { $0 == .high }.count
            result[day, default: [:]][.highLoadShare] = Double(high) / Double(samples.count)
        }
        return try SignalTable(window: window, observations: result, period: period)
    }
}
