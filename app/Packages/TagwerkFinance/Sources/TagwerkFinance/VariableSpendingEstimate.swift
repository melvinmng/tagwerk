import Foundation

/// Suggestion for the variable monthly spending from two balance days (specification 8.3).
public enum VariableSpendingEstimate {
    public static let minimumDays = 21

    /// Whole euros per month, never negative; nil when the days are less than `minimumDays` apart.
    /// The remainder that actually occurred between the two days is the balance difference minus everything due in between.
    public static func perMonth(liquidAt first: Money, on firstDay: FinanceDay, liquidAt second: Money, on secondDay: FinanceDay,
                                recurring: [RecurringItem], planned: [PlannedItem]) -> Money? {
        let span = firstDay.days(to: secondDay)
        guard span >= minimumDays else { return nil }
        let occurrences = FinanceRecurrence.occurrences(of: recurring, after: firstDay, through: secondDay)
        let plannedNet = CashflowForecast.includedPlanned(planned, after: firstDay, through: secondDay).reduce(0 as Int64) { $0 + $1.signedCents }
        let actual = first + CashflowForecast.total(occurrences, .income) - CashflowForecast.total(occurrences, .expense)
            - CashflowForecast.total(occurrences, .saving) + Money(cents: plannedNet) - second
        let perMonth = actual.amount / Decimal(span) * 30
        let euros = Money.rounded(perMonth, scale: 0)
        return Money(rounding: max(0, euros))
    }
}
