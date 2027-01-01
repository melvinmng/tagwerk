import Foundation

/// Closed schema for already reduced local days. No record identifiers, labels or arbitrary keys.
/// An absent key means unknown. Zero must be explicitly observed.
public enum DailySignal: String, CaseIterable, Sendable {
    /// Time in bed from local timers, merged before assignment to the final end date.
    case inBedMinutes
    case steps
    case eatenKcal
    case waterMilliliters
    /// Work intervals clipped to the local day, excluding breaks.
    case focusMinutes
    /// Median of actual minus estimated minutes for completions with a positive estimate.
    case estimationErrorMinutes
    /// Fraction of rated completions with high load, using ratings at completion.
    case highLoadShare
    /// Distinct manually checked manual habits only. Never include automatic journal fulfilment.
    case manualHabitCount

    fileprivate func accepts(_ value: Double) -> Bool {
        guard value.isFinite, abs(value) <= Double(Int.max) else { return false }
        switch self {
        case .estimationErrorMinutes: return true
        case .highLoadShare: return (0...1).contains(value)
        case .steps, .manualHabitCount: return value >= 0 && value.rounded() == value
        default: return value >= 0
        }
    }
}

public struct SignalTable: Sendable {
    public enum Period: String, Sendable { case day, week }
    public enum InputError: Error, Equatable {
        case invalidDay(PlanDay)
        case outsideWindow(PlanDay)
        case invalidValue(PlanDay, DailySignal)
    }

    public struct Row: Sendable, Equatable {
        /// For weeks this is always Monday, even for a clipped first week.
        public let start: PlanDay
        public let days: ClosedRange<PlanDay>
        public let values: [DailySignal: Double]
    }

    public let period: Period
    public let rows: [Row]
    private let dailyRows: [Row]

    /// The caller assigns timestamps to local days. UTC here only enumerates civil dates.
    /// Weekly cells require all seven days of a Monday–Sunday week and contain their median.
    /// This keeps comparisons on identical dates without imputing days or scaling partial totals.
    public init(window: ClosedRange<PlanDay>, observations: [PlanDay: [DailySignal: Double]],
                period: Period = .day) throws {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .gmt
        func validate(_ day: PlanDay) throws {
            guard (1...9999).contains(day.year), (1...12).contains(day.month), (1...31).contains(day.day),
                  PlanDay(date: day.startDate(in: calendar), calendar: calendar) == day else {
                throw InputError.invalidDay(day)
            }
        }
        try validate(window.lowerBound)
        try validate(window.upperBound)
        for day in observations.keys.sorted() {
            try validate(day)
            guard window.contains(day) else { throw InputError.outsideWindow(day) }
            for signal in DailySignal.allCases {
                if let value = observations[day]?[signal], !signal.accepts(value) {
                    throw InputError.invalidValue(day, signal)
                }
            }
        }
        self.period = period
        var daily: [Row] = []
        var day = window.lowerBound
        while true {
            let values = (observations[day] ?? [:]).mapValues { $0 == 0 ? 0 : $0 }
            daily.append(Row(start: day, days: day...day, values: values))
            if day == window.upperBound { break }
            day = day.adding(days: 1, calendar: calendar)
        }
        dailyRows = daily
        if period == .day {
            rows = daily
            return
        }

        var weeks: [Row] = []
        var index = 0
        while index < daily.count {
            let first = daily[index].start
            let offset = (first.weekday(in: calendar) + 5) % 7
            let start = first.adding(days: -offset, calendar: calendar)
            // PlanDay has no era and would map a Monday before year 1 into the future.
            guard start <= first else { throw InputError.invalidDay(first) }
            let end = min(index + 7 - offset, daily.count)
            var values: [DailySignal: Double] = [:]
            if end - index == 7 {
                for signal in DailySignal.allCases {
                    let samples = daily[index..<end].compactMap { $0.values[signal] }
                    if samples.count == 7 { values[signal] = samples.sorted()[3] }
                }
            }
            weeks.append(Row(start: start,
                             days: first...daily[end - 1].start, values: values))
            index = end
        }
        rows = weeks
    }

    public func missingDays(for signal: DailySignal) -> [PlanDay] {
        dailyRows.compactMap { $0.values[signal] == nil ? $0.start : nil }
    }
}
