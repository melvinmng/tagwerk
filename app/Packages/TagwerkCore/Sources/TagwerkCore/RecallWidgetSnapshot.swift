import Foundation

/// A short forecast for the home screen. Input must already exclude inaccessible and private sources.
/// Persist civil days, not instants: travelling does not move a card's due date.
public struct RecallWidgetSnapshot: Codable, Equatable, Sendable {
    public static let kind = "tagwerk.recall"
    private static let horizon = 7

    private struct Day: Codable, Equatable, Sendable {
        let day: PlanDay
        let count: Int
    }

    private let days: [Day]

    public init(visibleCards: [RecallCard], now: Date, calendar: Calendar) {
        days = Self.timelineDates(from: now, calendar: calendar).prefix(Self.horizon).map { date in
            let day = PlanDay(date: date, calendar: calendar)
            return Day(day: day, count: visibleCards.count { $0.isDue(on: day) })
        }
    }

    public func count(at date: Date, calendar: Calendar) -> Int? {
        let day = PlanDay(date: date, calendar: calendar)
        guard days.count == Self.horizon, days.allSatisfy({ $0.count >= 0 }),
              zip(days, days.dropFirst()).allSatisfy({ $0.day < $1.day && $0.count <= $1.count }) else { return nil }
        return days.first { $0.day == day }?.count
    }

    /// The last midnight clears the previous count even if the app has not run for a week.
    public static func timelineDates(from now: Date, calendar: Calendar) -> [Date] {
        var dates = [now]
        for _ in 0..<horizon {
            guard let last = dates.last, let next = calendar.dateInterval(of: .day, for: last)?.end, next > last else { break }
            dates.append(next)
        }
        return dates
    }
}
