import Foundation

public enum LoanTerm: Sendable, Hashable, Codable {
    /// Fixed term in months; the payment follows from it.
    case months(Int)
    /// Initial repayment per year as a fraction of the loan; the payment follows from it.
    case initialRepayment(Decimal)
}

/// Input of the annuity loan calculator (specification 8.7). Rates are fractions (0.05 is 5 %).
public struct LoanInput: Sendable, Hashable, Codable {
    public var principal: Decimal
    public var yearlyRate: Decimal
    public var term: LoanTerm
    /// Fixed-rate period in months; the balance and interest at its end are reported.
    public var horizonMonths: Int?
    /// One extra repayment per loan year.
    public var extraRepayment: Decimal?
    /// Month of the loan year (1...12) in which the extra repayment is made.
    public var extraRepaymentMonth: Int?

    public init(principal: Decimal, yearlyRate: Decimal, term: LoanTerm, horizonMonths: Int? = nil, extraRepayment: Decimal? = nil,
                extraRepaymentMonth: Int? = nil) {
        self.principal = principal
        self.yearlyRate = yearlyRate
        self.term = term
        self.horizonMonths = horizonMonths
        self.extraRepayment = extraRepayment
        self.extraRepaymentMonth = extraRepaymentMonth
    }
}

public struct LoanRow: Sendable, Hashable {
    public var month: Int
    /// Regular payment of this month (interest and principal).
    public var payment: Money
    public var interest: Money
    public var principal: Money
    public var extra: Money
    /// Balance after the payment and the extra repayment.
    public var balance: Money
}

public struct LoanResult: Sendable, Hashable {
    public var monthlyPayment: Money
    /// Schedule until the loan is paid off, at most 600 rows.
    public var rows: [LoanRow]
    public var totalInterest: Money
    public var monthsToPayOff: Int?
    public var balanceAtHorizon: Money?
    public var interestUntilHorizon: Money?
    /// The payment does not cover the monthly interest, so the balance never falls.
    public var neverPaidOff: Bool
}

/// Annuity loan with a repayment schedule (specification 8.7). Interest of each month is rounded to cents; the last payment
/// repays the remaining balance and absorbs the rounding.
public enum Loan {
    public static func result(_ input: LoanInput) throws(FinanceInputError) -> LoanResult {
        guard FinanceLimits.amount.contains(input.principal) else { throw .amountOutOfRange }
        guard FinanceLimits.yearlyRate.contains(input.yearlyRate) else { throw .rateOutOfRange }
        if let extra = input.extraRepayment {
            guard extra >= 0, extra <= FinanceLimits.amount.upperBound else { throw .amountOutOfRange }
        }
        if let month = input.extraRepaymentMonth { guard (1...12).contains(month) else { throw .termOutOfRange } }
        if let horizon = input.horizonMonths { guard FinanceLimits.months.contains(horizon) else { throw .termOutOfRange } }

        let monthlyRate = input.yearlyRate / 12
        let payment: Decimal
        var fixedTerm: Int?
        switch input.term {
        case .months(let months):
            guard FinanceLimits.months.contains(months) else { throw .termOutOfRange }
            fixedTerm = months
            payment = annuity(principal: input.principal, monthlyRate: monthlyRate, months: months)
        case .initialRepayment(let initial):
            guard FinanceLimits.yearlyRate.contains(initial), initial >= 0 else { throw .rateOutOfRange }
            payment = Money.rounded(input.principal * (input.yearlyRate + initial) / 12)
        }

        let extraAmount = input.extraRepayment ?? 0
        let extraMonth = input.extraRepaymentMonth
        var balance = input.principal
        var rows: [LoanRow] = []
        var totalInterest = Decimal(0)
        var balanceAtHorizon: Decimal?
        var interestUntilHorizon: Decimal?
        let neverPaidOff = payment <= Money.rounded(balance * monthlyRate)

        if !neverPaidOff {
            for month in 1...FinanceLimits.months.upperBound {
                let interest = Money.rounded(balance * monthlyRate)
                var principalPart = payment - interest
                var regularPayment = payment
                var extra = Decimal(0)
                if principalPart >= balance || month == fixedTerm {
                    principalPart = balance
                    regularPayment = balance + interest
                } else if let extraMonth, extraAmount > 0, month % 12 == extraMonth % 12 {
                    extra = min(extraAmount, balance - principalPart)
                }
                balance -= principalPart + extra
                totalInterest += interest
                rows.append(LoanRow(month: month, payment: Money(rounding: regularPayment), interest: Money(rounding: interest),
                                    principal: Money(rounding: principalPart), extra: Money(rounding: extra), balance: Money(rounding: balance)))
                if month == input.horizonMonths {
                    balanceAtHorizon = balance
                    interestUntilHorizon = totalInterest
                }
                if balance <= 0 { break }
            }
        }
        let paidOff = rows.last.map { $0.balance == Money.zero } ?? false
        if input.horizonMonths != nil, balanceAtHorizon == nil, paidOff {
            // The loan is paid off before the end of the fixed-rate period.
            balanceAtHorizon = 0
            interestUntilHorizon = totalInterest
        }
        return LoanResult(monthlyPayment: Money(rounding: payment), rows: rows, totalInterest: Money(rounding: totalInterest),
                          monthsToPayOff: paidOff ? rows.count : nil, balanceAtHorizon: balanceAtHorizon.map(Money.init(rounding:)),
                          interestUntilHorizon: interestUntilHorizon.map(Money.init(rounding:)), neverPaidOff: neverPaidOff)
    }

    /// Balance after `months` months without rounding: S q^N - A (q^N - 1) / i. Only a cross-check; the rounded schedule is authoritative.
    public static func closedFormBalance(principal: Decimal, yearlyRate: Decimal, payment: Decimal, months: Int) -> Decimal {
        let monthlyRate = yearlyRate / 12
        if monthlyRate == 0 { return principal - payment * Decimal(months) }
        let growth = (1 + monthlyRate).power(months)
        return principal * growth - payment * (growth - 1) / monthlyRate
    }

    /// A = S i q^N / (q^N - 1), rounded to cents; for an interest-free loan S / N.
    static func annuity(principal: Decimal, monthlyRate: Decimal, months: Int) -> Decimal {
        if monthlyRate == 0 { return Money.rounded(principal / Decimal(months)) }
        let growth = (1 + monthlyRate).power(months)
        return Money.rounded(principal * monthlyRate * growth / (growth - 1))
    }
}
