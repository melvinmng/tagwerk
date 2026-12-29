import Foundation

/// A calendar day without time, independent of the time zone (same idea as `DueDate` without time).
public struct PlanDay: Sendable, Hashable, Codable, Comparable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1970, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public init(_ due: DueDate) {
        self.init(year: due.year, month: due.month, day: due.day)
    }

    /// A day-only plan is past due when it falls on a later calendar day.
    public func isAfterDueDate(_ due: DueDate?) -> Bool {
        guard let due else { return false }
        return self > PlanDay(due)
    }

    /// 00:00 of this day in `calendar`.
    public func startDate(in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    /// The calendar day `days` later (or earlier), robust against daylight-saving changes.
    public func adding(days: Int, calendar: Calendar) -> PlanDay {
        let moved = calendar.date(byAdding: .day, value: days, to: startDate(in: calendar)) ?? startDate(in: calendar)
        return PlanDay(date: moved, calendar: calendar)
    }

    /// Calendar days from this day to `other`; negative when `other` lies earlier. Counted by calendar, so a daylight-saving
    /// change inside the span does not shift the result.
    public func days(to other: PlanDay, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: startDate(in: calendar), to: other.startDate(in: calendar)).day ?? 0
    }

    /// 1 = Sunday … 7 = Saturday.
    public func weekday(in calendar: Calendar) -> Int {
        calendar.component(.weekday, from: startDate(in: calendar))
    }

    /// Length of this calendar day in minutes (1380 on spring-forward, 1500 on fall-back, 1440 otherwise).
    public func dayLengthMinutes(in calendar: Calendar) -> Int {
        Int(adding(days: 1, calendar: calendar).startDate(in: calendar).timeIntervalSince(startDate(in: calendar)) / 60)
    }

    /// Instant on `self` corresponding to wall-clock `wallMinutes` since midnight (handles DST gaps/folds cleanly).
    public func date(wallMinutes: Int, calendar: Calendar) -> Date {
        if wallMinutes <= 0 { return startDate(in: calendar) }
        if wallMinutes >= 24 * 60 { return adding(days: 1, calendar: calendar).startDate(in: calendar) }
        return calendar.date(from: DateComponents(year: year, month: month, day: day,
                                                  hour: wallMinutes / 60, minute: wallMinutes % 60))
            ?? startDate(in: calendar).addingTimeInterval(TimeInterval(wallMinutes * 60))
    }

    /// Elapsed minutes from `startDate(in:)` to the instant for `wallMinutes`, clamped to `0...dayLengthMinutes(in:)`.
    public func elapsedMinutes(forWallMinutes wallMinutes: Int, calendar: Calendar) -> Int {
        let dayStart = startDate(in: calendar)
        let dayLength = dayLengthMinutes(in: calendar)
        return min(max(0, Int(date(wallMinutes: wallMinutes, calendar: calendar).timeIntervalSince(dayStart) / 60)), dayLength)
    }

    /// Wall-clock minutes since midnight at `elapsedMinutes` after `startDate(in:)` (the inverse of `elapsedMinutes(forWallMinutes:)`;
    /// 1440 at the end of the day).
    public func wallMinutes(forElapsedMinutes elapsedMinutes: Int, calendar: Calendar) -> Int {
        if elapsedMinutes <= 0 { return 0 }
        if elapsedMinutes >= dayLengthMinutes(in: calendar) { return 24 * 60 }
        let instant = startDate(in: calendar).addingTimeInterval(TimeInterval(elapsedMinutes * 60))
        let parts = calendar.dateComponents([.hour, .minute], from: instant)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    public static func < (lhs: PlanDay, rhs: PlanDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}
