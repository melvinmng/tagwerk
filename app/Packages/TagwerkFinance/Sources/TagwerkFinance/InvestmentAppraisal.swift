import Foundation

/// Input of the investment appraisal (specification 8.8): yearly payments (year 0 is the purchase, negative) and the discount rate.
public struct InvestmentInput: Sendable, Hashable, Codable {
    public var cashFlows: [Decimal]
    public var discountRate: Decimal

    public init(cashFlows: [Decimal], discountRate: Decimal) {
        self.cashFlows = cashFlows
        self.discountRate = discountRate
    }

    /// The series of the simplified input: the purchase in year 0, then a constant yearly surplus; the residual value comes with the last year.
    public static func series(purchase: Decimal, yearlySurplus: Decimal, years: Int, residualValue: Decimal) -> [Decimal] {
        guard years >= 1 else { return [-purchase] }
        var flows = [-purchase] + Array(repeating: yearlySurplus, count: years)
        flows[flows.count - 1] += residualValue
        return flows
    }
}

public struct InvestmentResult: Sendable, Hashable {
    public var netPresentValue: Money
    /// Internal rate of return as a fraction rounded to six fraction digits; nil unless the series has exactly one sign change.
    public var internalRate: Decimal?
    /// Years until the summed payments reach zero (two fraction digits); nil when they never do within the series.
    public var paybackYears: Decimal?
    public var discountedPaybackYears: Decimal?
}

public enum InvestmentAppraisal {
    static let maxYears = 100

    public static func result(_ input: InvestmentInput) throws(FinanceInputError) -> InvestmentResult {
        guard input.cashFlows.count >= 2 else { throw .emptySeries }
        guard input.cashFlows.count <= maxYears + 1 else { throw .termOutOfRange }
        guard input.cashFlows.allSatisfy({ abs($0) <= FinanceLimits.amount.upperBound }) else { throw .amountOutOfRange }
        guard FinanceLimits.yearlyRate.contains(input.discountRate) else { throw .rateOutOfRange }

        let flows = input.cashFlows
        let discounted = flows.enumerated().map { $1 / (1 + input.discountRate).power($0) }
        return InvestmentResult(netPresentValue: Money(rounding: discounted.reduce(0, +)),
                                internalRate: internalRate(of: flows),
                                paybackYears: payback(of: flows),
                                discountedPaybackYears: payback(of: discounted))
    }

    /// C0 = sum of Z_t / (1 + i)^t. Positive means better than the alternative with rate i.
    public static func netPresentValue(_ cashFlows: [Decimal], rate: Decimal) -> Decimal {
        cashFlows.enumerated().reduce(0) { $0 + $1.element / (1 + rate).power($1.offset) }
    }

    /// Rate at which the net present value is zero, found by bisection between -99 % and +1,000 % down to 0.00001 percentage points.
    /// Only unique when the payments change sign exactly once, so nothing is returned otherwise.
    static func internalRate(of flows: [Decimal]) -> Decimal? {
        let signs = flows.map { $0.isZero ? 0 : ($0 < 0 ? -1 : 1) }.filter { $0 != 0 }
        guard zip(signs, signs.dropFirst()).filter({ $0 != $1 }).count == 1 else { return nil }
        let values = flows.map(\.doubleValue)
        func value(at rate: Double) -> Double {
            values.enumerated().reduce(0) { $0 + $1.element / Foundation.pow(1 + rate, Double($1.offset)) }
        }
        var low = -0.99
        var high = 10.0
        var lowValue = value(at: low)
        guard lowValue.isFinite, value(at: high).isFinite, lowValue * value(at: high) <= 0 else { return nil }
        while high - low > 1e-9 {
            let middle = (low + high) / 2
            let middleValue = value(at: middle)
            if lowValue * middleValue <= 0 {
                high = middle
            } else {
                low = middle
                lowValue = middleValue
            }
        }
        return Money.rounded(Decimal((low + high) / 2), scale: 6)
    }

    /// Time at which the summed payments reach zero, spread linearly inside the year; nil when that never happens.
    static func payback(of flows: [Decimal]) -> Decimal? {
        var cumulative = Decimal(0)
        for (year, flow) in flows.enumerated() {
            let before = cumulative
            cumulative += flow
            if cumulative >= 0 {
                if year == 0 || flow == 0 { return 0 }
                return Money.rounded(Decimal(year - 1) + (-before) / flow, scale: 2)
            }
        }
        return nil
    }
}
