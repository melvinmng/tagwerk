import Foundation

public enum PaymentTiming: String, Sendable, Codable {
    case endOfMonth, startOfMonth
}

/// Input of the savings plan calculator (specification 8.5). Rates are fractions (0.06 is 6 %).
public struct SavingsPlanInput: Sendable, Hashable, Codable {
    public var start: Decimal
    public var monthlyRate: Decimal
    public var yearlyReturn: Decimal
    public var years: Int
    public var timing: PaymentTiming
    public var yearlyIncrease: Decimal
    public var yearlyCosts: Decimal
    public var inflation: Decimal

    public init(start: Decimal, monthlyRate: Decimal, yearlyReturn: Decimal, years: Int, timing: PaymentTiming = .endOfMonth,
                yearlyIncrease: Decimal = 0, yearlyCosts: Decimal = 0, inflation: Decimal = 0) {
        self.start = start
        self.monthlyRate = monthlyRate
        self.yearlyReturn = yearlyReturn
        self.years = years
        self.timing = timing
        self.yearlyIncrease = yearlyIncrease
        self.yearlyCosts = yearlyCosts
        self.inflation = inflation
    }
}

public struct SavingsPlanYear: Sendable, Hashable {
    public var year: Int
    /// Start capital plus all rates paid until the end of this year.
    public var deposits: Money
    public var value: Money
}

public struct SavingsPlanResult: Sendable, Hashable {
    public var futureValue: Money
    public var deposits: Money
    public var gain: Money
    /// Future value in today's purchasing power.
    public var realFutureValue: Money
    /// Yearly return after costs, rounded to six fraction digits.
    public var netReturn: Decimal
    /// Yearly return after costs and inflation, rounded to six fraction digits.
    public var realReturn: Decimal
    public var yearly: [SavingsPlanYear]
}

public enum RequiredRate: Sendable, Hashable {
    case rate(Money)
    case reachedWithoutRates
}

/// Savings plan and savings goal calculators (specification 8.5 and 8.6).
public enum SavingsPlan {
    static let maxYears = 50

    public static func result(_ input: SavingsPlanInput) throws(FinanceInputError) -> SavingsPlanResult {
        try validate(input)
        let netReturn = netReturn(yearlyReturn: input.yearlyReturn, yearlyCosts: input.yearlyCosts)
        let yearFactor = 1 + netReturn
        let monthly = monthlyFactor(netReturn: netReturn)
        // Value at the end of one year of twelve equal rates: end of month sums q^0 ... q^11, start of month shifts every rate by one month.
        var yearlyAnnuity: Decimal = monthly == 1 ? 12 : netReturn / (monthly - 1)
        if input.timing == .startOfMonth { yearlyAnnuity *= monthly }

        var value = input.start
        var deposits = input.start
        var rate = input.monthlyRate
        var yearly: [SavingsPlanYear] = []
        for year in 1...input.years {
            value = value * yearFactor + rate * yearlyAnnuity
            deposits += rate * 12
            yearly.append(SavingsPlanYear(year: year, deposits: Money(rounding: deposits), value: Money(rounding: value)))
            rate *= 1 + input.yearlyIncrease
        }
        let realFactor = (1 + input.inflation).power(input.years)
        let future = Money(rounding: value)
        let invested = Money(rounding: deposits)
        return SavingsPlanResult(futureValue: future, deposits: invested, gain: future - invested,
                                 realFutureValue: Money(rounding: value / realFactor),
                                 netReturn: Money.rounded(netReturn, scale: 6),
                                 realReturn: Money.rounded(yearFactor / (1 + input.inflation) - 1, scale: 6), yearly: yearly)
    }

    /// Monthly rate (end of month) that reaches `target` after `months` months.
    public static func requiredRate(target: Decimal, start: Decimal, months: Int, yearlyReturn: Decimal,
                                    yearlyCosts: Decimal) throws(FinanceInputError) -> RequiredRate {
        guard FinanceLimits.amount.contains(target), start >= 0, start <= FinanceLimits.amount.upperBound else { throw .amountOutOfRange }
        guard FinanceLimits.months.contains(months) else { throw .termOutOfRange }
        try validateRates(yearlyReturn, yearlyCosts)
        let netReturn = netReturn(yearlyReturn: yearlyReturn, yearlyCosts: yearlyCosts)
        let monthly = monthlyFactor(netReturn: netReturn)
        let growth = monthly.power(months)
        let startAtTarget = start * growth
        if startAtTarget >= target { return .reachedWithoutRates }
        if monthly == 1 { return .rate(Money(rounding: (target - start) / Decimal(months))) }
        return .rate(Money(rounding: (target - startAtTarget) * (monthly - 1) / (growth - 1)))
    }

    /// Number of months until `target` is reached with a fixed monthly rate; 0 when the start capital already reaches it,
    /// nil when it is not reached within 600 months.
    public static func requiredMonths(target: Decimal, start: Decimal, monthlyRate: Decimal, yearlyReturn: Decimal,
                                      yearlyCosts: Decimal) throws(FinanceInputError) -> Int? {
        guard FinanceLimits.amount.contains(target), start >= 0, start <= FinanceLimits.amount.upperBound,
              monthlyRate >= 0, monthlyRate <= FinanceLimits.amount.upperBound else { throw .amountOutOfRange }
        try validateRates(yearlyReturn, yearlyCosts)
        if start >= target { return 0 }
        let netReturn = netReturn(yearlyReturn: yearlyReturn, yearlyCosts: yearlyCosts)
        let monthly = monthlyFactor(netReturn: netReturn)
        let months: Double
        if monthly == 1 {
            guard monthlyRate > 0 else { return nil }
            months = ((target - start) / monthlyRate).doubleValue
        } else {
            let step = (monthly - 1).doubleValue
            let numerator = target.doubleValue * step + monthlyRate.doubleValue
            let denominator = start.doubleValue * step + monthlyRate.doubleValue
            guard denominator > 0, numerator > 0 else { return nil }
            months = log(numerator / denominator) / log(monthly.doubleValue)
        }
        guard months.isFinite, months >= 0 else { return nil }
        // Round away floating-point noise before taking the ceiling: an exact 36.0000000001 must not become 37.
        let needed = Int(((months * 1e9).rounded() / 1e9).rounded(.up))
        return needed <= FinanceLimits.months.upperBound ? needed : nil
    }

    /// Yearly return after costs: r' = (1 + r) (1 - k) - 1.
    static func netReturn(yearlyReturn: Decimal, yearlyCosts: Decimal) -> Decimal {
        (1 + yearlyReturn) * (1 - yearlyCosts) - 1
    }

    /// Monthly growth factor q = (1 + r') ^ (1 / 12); the only non-integer power, computed in `Double`.
    static func monthlyFactor(netReturn: Decimal) -> Decimal {
        if netReturn == 0 { return 1 }
        return Decimal(Foundation.pow((1 + netReturn).doubleValue, 1.0 / 12))
    }

    private static func validate(_ input: SavingsPlanInput) throws(FinanceInputError) {
        let amounts = 0...FinanceLimits.amount.upperBound
        guard amounts.contains(input.start), amounts.contains(input.monthlyRate) else { throw .amountOutOfRange }
        guard (1...maxYears).contains(input.years) else { throw .termOutOfRange }
        try validateRates(input.yearlyReturn, input.yearlyCosts)
        guard FinanceLimits.yearlyRate.contains(input.yearlyIncrease), FinanceLimits.yearlyRate.contains(input.inflation) else {
            throw .rateOutOfRange
        }
    }

    private static func validateRates(_ yearlyReturn: Decimal, _ yearlyCosts: Decimal) throws(FinanceInputError) {
        guard FinanceLimits.yearlyRate.contains(yearlyReturn), (0...FinanceLimits.yearlyRate.upperBound).contains(yearlyCosts) else {
            throw .rateOutOfRange
        }
    }
}
