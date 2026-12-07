import Foundation

/// Which advice card belongs to which calendar day (#364): the cards run in their fixed order, one per day,
/// starting again after the last one. There is no stored progress, so the app and the widget extension
/// compute the same card from the date alone.
public enum AdviceRotation {
    /// Monday 7 December 2026 shows card 1. Days before the anchor run backwards (6 December 2026 is the last
    /// card), so no day is without a card.
    public static let anchor = PlanDay(year: 2026, month: 12, day: 7)

    /// Number (1-based) of the card of `day` for a deck of `count` cards; 1 when the deck is empty.
    public static func cardNumber(on day: PlanDay, count: Int) -> Int {
        guard count >= 1 else { return 1 }
        let offset = daysBetween(anchor, day)
        return ((offset % count) + count) % count + 1
    }

    /// Number of the card shown at `date`: the card of the calendar day of `date` in `calendar`. The widget timeline and its
    /// tests use this one rule.
    public static func cardNumber(at date: Date, calendar: Calendar, count: Int) -> Int {
        cardNumber(on: PlanDay(date: date, calendar: calendar), count: count)
    }

    /// `date` followed by the next `days - 1` midnights in the time zone of `calendar`: the entries of a
    /// widget timeline that changes its card at midnight.
    public static func timelineDates(from date: Date, calendar: Calendar, days: Int = 7) -> [Date] {
        let today = calendar.startOfDay(for: date)
        let midnights = (1..<max(days, 1)).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        return [date] + midnights
    }

    /// Whole calendar days from `start` to `end`. The count uses the Gregorian calendar in UTC, so neither the
    /// time zone of the device nor a daylight-saving change can shift it.
    private static func daysBetween(_ start: PlanDay, _ end: PlanDay) -> Int {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        let startDate = utc.date(from: DateComponents(year: start.year, month: start.month, day: start.day)) ?? .distantPast
        let endDate = utc.date(from: DateComponents(year: end.year, month: end.month, day: end.day)) ?? .distantPast
        return utc.dateComponents([.day], from: startDate, to: endDate).day ?? 0
    }
}
