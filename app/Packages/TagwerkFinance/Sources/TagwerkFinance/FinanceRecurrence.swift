import Foundation

public enum FinanceDirection: String, Sendable, Codable {
    case income, expense, saving
}

/// A recurring item (salary, rent, subscription, savings rate). Specification 8.2.
public struct RecurringItem: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var direction: FinanceDirection
    public var amount: Money
    public var intervalMonths: Int
    public var anchor: FinanceDay
    public var end: FinanceDay?
    public var adjustBasisPointsPerYear: Int?
    public var isPaused: Bool

    public init(id: UUID, direction: FinanceDirection, amount: Money, intervalMonths: Int, anchor: FinanceDay, end: FinanceDay? = nil,
                adjustBasisPointsPerYear: Int? = nil, isPaused: Bool = false) {
        self.id = id
        self.direction = direction
        self.amount = amount
        self.intervalMonths = intervalMonths
        self.anchor = anchor
        self.end = end
        self.adjustBasisPointsPerYear = adjustBasisPointsPerYear
        self.isPaused = isPaused
    }
}

/// One due date of a recurring item with the amount that applies on that day.
public struct FinanceOccurrence: Sendable, Hashable {
    public var itemID: UUID
    public var direction: FinanceDirection
    public var day: FinanceDay
    public var amount: Money

    public init(itemID: UUID, direction: FinanceDirection, day: FinanceDay, amount: Money) {
        self.itemID = itemID
        self.direction = direction
        self.day = day
        self.amount = amount
    }
}

public enum FinanceRecurrence {
    static let intervalRange = 1...24

    /// The due date of `item` in `month`, nil when it is not due, paused or past its end.
    public static func occurrence(of item: RecurringItem, in month: FinanceMonth) -> FinanceOccurrence? {
        guard !item.isPaused else { return nil }
        let interval = clampedInterval(item)
        let distance = item.anchor.monthValue.months(to: month)
        guard ((distance % interval) + interval) % interval == 0 else { return nil }
        let due = FinanceDay(year: month.year, month: month.month, day: min(item.anchor.day, month.numberOfDays))
        if let end = item.end, due > end { return nil }
        return FinanceOccurrence(itemID: item.id, direction: item.direction, day: due, amount: amount(of: item, on: due))
    }

    /// Occurrences with `after < day <= through`, sorted by day; paused items have none.
    public static func occurrences(of items: [RecurringItem], after: FinanceDay, through: FinanceDay) -> [FinanceOccurrence] {
        guard after < through else { return [] }
        var result: [FinanceOccurrence] = []
        var current = after.monthValue
        let last = through.monthValue
        while current <= last {
            for item in items {
                if let found = occurrence(of: item, in: current), found.day > after, found.day <= through { result.append(found) }
            }
            current = current.adding(months: 1)
        }
        return result.sorted { ($0.day, $0.itemID.uuidString) < ($1.day, $1.itemID.uuidString) }
    }

    /// The first occurrence after `after`, nil when the item is paused or ends before it.
    public static func next(of item: RecurringItem, after: FinanceDay) -> FinanceOccurrence? {
        guard !item.isPaused else { return nil }
        var current = after.monthValue
        // The longest interval is 24 months, so one more than that always contains a due month.
        for _ in 0...(intervalRange.upperBound + 1) {
            if let found = occurrence(of: item, in: current), found.day > after { return found }
            current = current.adding(months: 1)
        }
        return nil
    }

    /// The amount of the current rhythm divided by the interval, unrounded ("per month"; longer rhythms pro rata).
    public static func monthlyEquivalent(of item: RecurringItem, on day: FinanceDay) -> Decimal {
        amount(of: item, on: day).amount / Decimal(clampedInterval(item))
    }

    /// Amount in effect on `day` with the yearly adjustment applied once per full year since the anchor (never negative years).
    static func amount(of item: RecurringItem, on day: FinanceDay) -> Money {
        guard let basisPoints = item.adjustBasisPointsPerYear, basisPoints != 0 else { return item.amount }
        let years = max(0, item.anchor.fullYears(to: day))
        let factor = (1 + Decimal(basisPoints) / 10_000).power(years)
        return Money(rounding: item.amount.amount * factor)
    }

    static func clampedInterval(_ item: RecurringItem) -> Int {
        min(max(item.intervalMonths, intervalRange.lowerBound), intervalRange.upperBound)
    }
}
