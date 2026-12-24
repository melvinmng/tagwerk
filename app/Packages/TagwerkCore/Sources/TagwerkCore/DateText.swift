import Foundation

/// Date and time texts for the screen, formatted for a locale instead of hand-built German patterns.
/// The locale is a parameter (default: the app's), so tests and callers can pass another one.
public enum DateText {
    /// "09:05" in German, "9:05 AM" in US English; `date` is read in the calendar's time zone.
    public static func time(_ date: Date, calendar: Calendar, locale: Locale = .current) -> String {
        date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).hour().minute())
    }

    /// The same for minutes since midnight (a position in the day grid).
    public static func time(minutes: Int, calendar: Calendar, locale: Locale = .current) -> String {
        let clamped = min(max(0, minutes), 24 * 60 - 1)
        let midnight = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        let date = calendar.date(bySettingHour: clamped / 60, minute: clamped % 60, second: 0, of: midnight) ?? midnight
        return time(date, calendar: calendar, locale: locale)
    }

    /// Travel and free slots use elapsed minutes. On clock-change days these differ from clock minutes.
    public static func time(elapsedMinutes: Int, on day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        let instant = day.startDate(in: calendar).addingTimeInterval(TimeInterval(elapsedMinutes) * 60)
        return time(instant, calendar: calendar, locale: locale)
    }

    /// "Sa." in German, "Sat" in English.
    public static func shortWeekday(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        let symbols = localized(calendar, locale).shortWeekdaySymbols
        return symbols[(day.weekday(in: calendar) - 1) % symbols.count]
    }

    /// Day and month in the order and with the separators of the locale: "21.11." in German, "11/21" in US English.
    public static func numericDay(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        day.startDate(in: calendar)
            .formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .day(.twoDigits).month(.twoDigits))
    }

    /// Day, month and year of the locale: "21.11.2027" in German, "11/21/2027" in US English.
    public static func numericDate(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        day.startDate(in: calendar)
            .formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                .day(.twoDigits).month(.twoDigits).year())
    }

    /// The abbreviated weekday names, starting with the calendar's first weekday ("Mo." … "So." for Monday).
    public static func shortWeekdaySymbols(calendar: Calendar, locale: Locale = .current) -> [String] {
        rotated(localized(calendar, locale).shortWeekdaySymbols, calendar)
    }

    /// "Mo", "Di" … without a dot, for column heads (German); "Mon", "Tue" in English.
    public static func shortStandaloneWeekdaySymbols(calendar: Calendar, locale: Locale = .current) -> [String] {
        rotated(localized(calendar, locale).shortStandaloneWeekdaySymbols, calendar)
    }

    /// "Montag" … "Sonntag" in the language of the locale, starting with the calendar's first weekday.
    public static func fullWeekdaySymbols(calendar: Calendar, locale: Locale = .current) -> [String] {
        rotated(localized(calendar, locale).standaloneWeekdaySymbols, calendar)
    }

    private static func rotated(_ symbols: [String], _ calendar: Calendar) -> [String] {
        let first = calendar.firstWeekday - 1
        return Array(symbols[first...] + symbols[..<first])
    }

    private static func localized(_ calendar: Calendar, _ locale: Locale) -> Calendar {
        var copy = calendar
        copy.locale = locale
        return copy
    }
}
