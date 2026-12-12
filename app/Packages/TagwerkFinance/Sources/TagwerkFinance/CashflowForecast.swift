import Foundation

/// A one-off item the user plans (specification 7); `isIncluded` is the "count it in the forecast" switch.
public struct PlannedItem: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var direction: FinanceDirection
    public var amount: Money
    public var day: FinanceDay
    public var isIncluded: Bool

    public init(id: UUID, direction: FinanceDirection, amount: Money, day: FinanceDay, isIncluded: Bool = true) {
        self.id = id
        self.direction = direction
        self.amount = amount
        self.day = day
        self.isIncluded = isIncluded
    }

    /// Signed effect on the liquid balance: income adds, everything else subtracts.
    var signedCents: Int64 { direction == .income ? amount.cents : -amount.cents }
}

public struct ForecastInput: Sendable, Hashable {
    public var today: FinanceDay
    public var liquidStart: Money
    public var recurring: [RecurringItem]
    public var planned: [PlannedItem]
    public var variablePerMonth: Money
    /// Width of the estimate band in percent of the deducted variable spending (a setting of the design, not a statistical measure).
    public var marginPercent: Int
    public var buffer: Money
    public var months: Int

    public init(today: FinanceDay, liquidStart: Money, recurring: [RecurringItem], planned: [PlannedItem], variablePerMonth: Money,
                marginPercent: Int, buffer: Money, months: Int = 12) {
        self.today = today
        self.liquidStart = liquidStart
        self.recurring = recurring
        self.planned = planned
        self.variablePerMonth = variablePerMonth
        self.marginPercent = marginPercent
        self.buffer = buffer
        self.months = months
    }
}

public struct ForecastMonth: Sendable, Hashable {
    public var month: FinanceMonth
    public var income: Money
    public var expenses: Money
    public var savings: Money
    public var plannedNet: Money
    public var variable: Money
    public var middle: Money
    public var lower: Money
    public var upper: Money
    public var isBelowBuffer: Bool
    public var plannedItemIDs: [UUID]
}

public struct Forecast: Sendable, Hashable {
    public var months: [ForecastMonth]
    public var warningMonth: FinanceMonth?
}

public struct FreeUntilMonthEnd: Sendable, Hashable {
    public var free: Money
    /// Expenses, savings rates and included planned expenses still due until the end of the month.
    public var due: Money
    public var buffer: Money
    /// Income still expected until the end of the month; it does not count towards `free`.
    public var expectedIncome: [FinanceOccurrence]
}

/// Cash-flow forecast and "free until the end of the month" (specification 8.3, assumption A1: what is due today counts as booked).
public enum CashflowForecast {
    public static func forecast(_ input: ForecastInput) -> Forecast {
        let firstMonth = input.today.monthValue
        let margin = Decimal(input.marginPercent) / 100
        var middle = input.liquidStart
        var deductedVariable = Money.zero
        var months: [ForecastMonth] = []
        var warning: FinanceMonth?

        for offset in 0..<max(0, input.months) {
            let month = firstMonth.adding(months: offset)
            let after = offset == 0 ? input.today : month.adding(months: -1).lastDay
            let through = month.lastDay
            let occurrences = FinanceRecurrence.occurrences(of: input.recurring, after: after, through: through)
            let income = total(occurrences, .income)
            let expenses = total(occurrences, .expense)
            let savings = total(occurrences, .saving)
            let plannedItems = includedPlanned(input.planned, after: after, through: through)
            let plannedNet = Money(cents: plannedItems.reduce(0) { $0 + $1.signedCents })
            let variable = offset == 0 ? restOfMonthVariable(input) : input.variablePerMonth

            middle = middle + income - expenses - savings + plannedNet - variable
            deductedVariable = deductedVariable + variable
            let spread = Money(rounding: deductedVariable.amount * margin)
            let lower = middle - spread
            let isBelowBuffer = lower < input.buffer
            if isBelowBuffer && warning == nil { warning = month }
            months.append(ForecastMonth(month: month, income: income, expenses: expenses, savings: savings, plannedNet: plannedNet,
                                        variable: variable, middle: middle, lower: lower, upper: middle + spread,
                                        isBelowBuffer: isBelowBuffer, plannedItemIDs: plannedItems.map(\.id)))
        }
        return Forecast(months: months, warningMonth: warning)
    }

    /// Liquid money minus everything due until the end of the current month minus the buffer. Variable spending is not deducted.
    public static func freeUntilMonthEnd(_ input: ForecastInput) -> FreeUntilMonthEnd {
        let through = input.today.monthValue.lastDay
        let occurrences = FinanceRecurrence.occurrences(of: input.recurring, after: input.today, through: through)
        let plannedItems = includedPlanned(input.planned, after: input.today, through: through)
        let plannedExpenses = Money(cents: plannedItems.filter { $0.direction != .income }.reduce(0) { $0 + $1.amount.cents })
        let due = total(occurrences, .expense) + total(occurrences, .saving) + plannedExpenses
        let plannedIncome = plannedItems.filter { $0.direction == .income }.map {
            FinanceOccurrence(itemID: $0.id, direction: .income, day: $0.day, amount: $0.amount)
        }
        let expectedIncome = (occurrences.filter { $0.direction == .income } + plannedIncome).sorted { $0.day < $1.day }
        return FreeUntilMonthEnd(free: input.liquidStart - due - input.buffer, due: due, buffer: input.buffer, expectedIncome: expectedIncome)
    }

    /// Variable spending of the rest of the first month: pro rata for the days after today, rounded to cents.
    static func restOfMonthVariable(_ input: ForecastInput) -> Money {
        let month = input.today.monthValue
        let remainingDays = month.numberOfDays - input.today.day
        return Money(rounding: input.variablePerMonth.amount * Decimal(remainingDays) / Decimal(month.numberOfDays))
    }

    static func total(_ occurrences: [FinanceOccurrence], _ direction: FinanceDirection) -> Money {
        Money(cents: occurrences.filter { $0.direction == direction }.reduce(0) { $0 + $1.amount.cents })
    }

    static func includedPlanned(_ planned: [PlannedItem], after: FinanceDay, through: FinanceDay) -> [PlannedItem] {
        planned.filter { $0.isIncluded && $0.day > after && $0.day <= through }.sorted { ($0.day, $0.id.uuidString) < ($1.day, $1.id.uuidString) }
    }
}
