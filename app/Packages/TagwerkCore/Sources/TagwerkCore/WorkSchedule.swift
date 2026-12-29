import Foundation

/// Working time of one day in minutes since midnight.
public struct WorkHours: Sendable, Hashable, Codable {
    public var startMinutes: Int
    public var endMinutes: Int

    public init(startMinutes: Int, endMinutes: Int) {
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
    }

    public var minutes: Int { max(0, endMinutes - startMinutes) }
}

/// Working time per weekday (1 = Sunday … 7 = Saturday); a missing weekday is a day off.
public struct WeekSchedule: Sendable, Hashable, Codable {
    public var hoursByWeekday: [Int: WorkHours]

    public struct HoursCopy: Sendable, Equatable {
        public let sourceWeekday: Int
        public let hours: WorkHours
        public let destinationWeekdays: [Int]
    }

    public init(hoursByWeekday: [Int: WorkHours]) {
        self.hoursByWeekday = hoursByWeekday
    }

    /// Monday to Friday 09:00–18:00, weekend off.
    public static let standard = WeekSchedule(hoursByWeekday: Dictionary(
        uniqueKeysWithValues: (2...6).map { ($0, WorkHours(startMinutes: 540, endMinutes: 1080)) }
    ))

    /// The source and scope shown before replacing the hours of the other active weekdays.
    public func hoursCopy(from sourceWeekday: Int) -> HoursCopy? {
        let weekdays = 1...7
        guard weekdays.contains(sourceWeekday), let hours = hoursByWeekday[sourceWeekday],
              hours.startMinutes >= 0, hours.endMinutes < 24 * 60,
              hours.startMinutes < hours.endMinutes else { return nil }
        let destinations = weekdays.filter { $0 != sourceWeekday && hoursByWeekday[$0] != nil }
        guard !destinations.isEmpty else { return nil }
        return HoursCopy(sourceWeekday: sourceWeekday, hours: hours, destinationWeekdays: destinations)
    }

    /// Apply a confirmed copy only while its source hours and active weekdays still match.
    public mutating func applyHoursCopy(_ copy: HoursCopy) -> Bool {
        guard hoursCopy(from: copy.sourceWeekday) == copy else { return false }
        for weekday in copy.destinationWeekdays {
            hoursByWeekday[weekday] = copy.hours
        }
        return true
    }
}

/// Deviation for a single date.
public enum DayOverride: Sendable, Hashable, Codable {
    case off
    case hours(WorkHours)
}

/// Working time on `day`: a date override wins over the weekday schedule; `nil` is a day off.
public func workHours(on day: PlanDay, schedule: WeekSchedule, overrides: [PlanDay: DayOverride],
                      calendar: Calendar) -> WorkHours? {
    switch overrides[day] {
    case .off?: return nil
    case .hours(let hours)?: return hours
    case nil: return schedule.hoursByWeekday[day.weekday(in: calendar)]
    }
}

/// Suggested start of a new time block on `day`: on future days the start of work; today the next
/// full hour, at least the start of work and at most the latest start that still ends by the end of
/// work, but never in the past. Days off use 09:00 (today: the next full hour). The suggestion never leaves
/// `day`: from 23:00 on the next full hour would be midnight (the next day), so today takes the next
/// quarter hour instead, at the latest 23:59.
public func suggestedBlockStart(on day: PlanDay, hours: WorkHours?, minutes: Int, now: Date, calendar: Calendar) -> Date {
    let dayStart = day.startDate(in: calendar)
    let today = PlanDay(date: now, calendar: calendar)
    let fallbackMinutes = 9 * 60
    let dayLength = max(1, day.dayLengthMinutes(in: calendar))
    guard day == today else {
        return day.date(wallMinutes: hours?.startMinutes ?? fallbackMinutes, calendar: calendar)
    }
    let nowMinutes = max(0, Int(now.timeIntervalSince(dayStart) / 60))
    let nextFullHour = (nowMinutes / 60 + 1) * 60
    var start = nextFullHour
    if let hours {
        let workStart = day.elapsedMinutes(forWallMinutes: hours.startMinutes, calendar: calendar)
        let workEnd = day.elapsedMinutes(forWallMinutes: hours.endMinutes, calendar: calendar)
        let latest = max(workStart, ((workEnd - minutes) / 60) * 60)
        start = min(max(nextFullHour, workStart), latest)
        if start < nowMinutes { start = nextFullHour }
    }
    if start >= dayLength {
        let nextQuarterHour = (nowMinutes / 15 + 1) * 15
        start = min(nextQuarterHour, dayLength - 1)
    }
    return dayStart.addingTimeInterval(TimeInterval(start * 60))
}
