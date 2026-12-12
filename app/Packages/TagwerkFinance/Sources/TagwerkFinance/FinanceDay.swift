import Foundation

/// A calendar month (proleptic Gregorian) without a `Calendar` object.
public struct FinanceMonth: Sendable, Hashable, Comparable {
    public var year: Int
    public var month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    var index: Int { year * 12 + (month - 1) }

    init(index: Int) {
        let year = Int((Double(index) / 12).rounded(.down))
        self.init(year: year, month: index - year * 12 + 1)
    }

    public func adding(months: Int) -> FinanceMonth { FinanceMonth(index: index + months) }

    /// Signed number of months from this month to `other`.
    public func months(to other: FinanceMonth) -> Int { other.index - index }

    public var numberOfDays: Int {
        switch month {
        case 2: return FinanceMonth.isLeapYear(year) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    public var lastDay: FinanceDay { FinanceDay(year: year, month: month, day: numberOfDays) }

    public static func < (lhs: FinanceMonth, rhs: FinanceMonth) -> Bool { lhs.index < rhs.index }

    static func isLeapYear(_ year: Int) -> Bool {
        (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
    }
}

/// A calendar day without time zone, stored as year, month and day. The app converts from and to its day keys.
public struct FinanceDay: Sendable, Hashable, Comparable {
    public var year: Int
    public var month: Int
    public var day: Int

    /// Creates a day without validating it; use `init?(key:)` for untrusted text.
    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Reads "YYYY-MM-DD"; nil for anything that is not a real calendar day.
    public init?(key: String) {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), day >= 1, day <= FinanceMonth(year: year, month: month).numberOfDays
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// "YYYY-MM-DD".
    public var key: String {
        let yearText = String(year)
        let paddedYear = String(repeating: "0", count: max(0, 4 - yearText.count)) + yearText
        return "\(paddedYear)-\(month < 10 ? "0" : "")\(month)-\(self.day < 10 ? "0" : "")\(self.day)"
    }

    public var monthValue: FinanceMonth { FinanceMonth(year: year, month: month) }

    /// Signed number of days from this day to `other`.
    public func days(to other: FinanceDay) -> Int { other.dayNumber - dayNumber }

    /// Whole months from this day to `other`, counted towards zero. A target on the last day of its month completes a month
    /// even when its day number is smaller (31 January to 28 February is one month).
    public func fullMonths(to other: FinanceDay) -> Int {
        if other < self { return -other.fullMonths(to: self) }
        var months = monthValue.months(to: other.monthValue)
        if other.day < day && other.day != other.monthValue.numberOfDays { months -= 1 }
        return months
    }

    /// Whole years from this day to `other`, counted towards zero.
    public func fullYears(to other: FinanceDay) -> Int { fullMonths(to: other) / 12 }

    public static func < (lhs: FinanceDay, rhs: FinanceDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    /// Days since 1970-01-01 (civil-from-days algorithm by Howard Hinnant).
    var dayNumber: Int {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = (shiftedYear >= 0 ? shiftedYear : shiftedYear - 399) / 400
        let yearOfEra = shiftedYear - era * 400
        let monthIndex = (month + 9) % 12
        let dayOfYear = (153 * monthIndex + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}
