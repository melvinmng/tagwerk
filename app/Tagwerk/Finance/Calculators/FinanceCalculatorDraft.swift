import Foundation
import TagwerkFinance

enum FinanceCalculatorField: String, Hashable {
    case start, monthlyRate, target, principal, purchase, surplus, residual, amount
    case years, months, horizon, extraAmount, extraMonth
    case yearlyReturn, yearlyCosts, yearlyIncrease, inflation, yearlyRate, initialRepayment, discountRate
}

enum FinanceCalculatorInputIssue: Error, Equatable {
    case field(FinanceCalculatorField, FinanceInputError)
    case annualPayment(Int)
    case calculation(FinanceInputError)
}

struct FinanceSavingsGoalInput: Codable, Equatable {
    enum Target: Codable, Equatable {
        case monthlyRate(months: Int)
        case duration(monthlyRate: Decimal)
    }

    var targetAmount: Decimal
    var start: Decimal
    var yearlyReturn: Decimal
    var yearlyCosts: Decimal
    var target: Target
}

struct FinancePurchasingPowerInput: Codable, Equatable {
    var amount: Decimal
    var inflation: Decimal
    var years: Int
}

struct FinanceInvestmentDraftInput: Codable, Equatable {
    var purchase: Decimal
    var annualSurplus: Decimal
    var years: Int
    var residual: Decimal
    var perYear: [Int: Decimal]
    var usesAnnualPayments: Bool
    var discountRate: Decimal

    var input: InvestmentInput {
        var series = InvestmentInput.series(purchase: purchase, yearlySurplus: annualSurplus, years: years, residualValue: residual)
        if usesAnnualPayments {
            for (year, payment) in perYear where series.indices.contains(year) && year > 0 {
                series[year] = payment
            }
        }
        return InvestmentInput(cashFlows: series, discountRate: discountRate)
    }
}

/// Only normalized inputs are persisted. Restoring drafts in another locale does not reinterpret any decimal separators.
enum FinanceCalculatorParameters: Codable, Equatable {
    static let version = 1

    case savingsPlan(SavingsPlanInput, deductTax: Bool)
    case savingsGoal(FinanceSavingsGoalInput)
    case loan(LoanInput)
    case investment(FinanceInvestmentDraftInput)
    case purchasingPower(FinancePurchasingPowerInput)

    var kind: FinanceCalculationKind {
        switch self {
        case .savingsPlan: .savingsPlan
        case .savingsGoal: .savingsGoal
        case .loan: .loan
        case .investment: .investment
        case .purchasingPower: .purchasingPower
        }
    }

    static func decode(_ data: Data, version: Int, kind: FinanceCalculationKind) -> Self? {
        guard version == Self.version, let decoded = try? JSONDecoder().decode(Self.self, from: data),
              decoded.kind == kind else { return nil }
        return decoded
    }

    func calculate() throws(FinanceInputError) -> FinanceCalculatorResult {
        switch self {
        case .savingsPlan(let input, _):
            return .savingsPlan(try SavingsPlan.result(input))
        case .savingsGoal(let input):
            switch input.target {
            case .monthlyRate(let months):
                return .requiredRate(try SavingsPlan.requiredRate(target: input.targetAmount, start: input.start, months: months,
                                                                  yearlyReturn: input.yearlyReturn, yearlyCosts: input.yearlyCosts))
            case .duration(let monthlyRate):
                return .requiredMonths(try SavingsPlan.requiredMonths(target: input.targetAmount, start: input.start, monthlyRate: monthlyRate,
                                                                      yearlyReturn: input.yearlyReturn, yearlyCosts: input.yearlyCosts))
            }
        case .loan(let input):
            return .loan(try Loan.result(input))
        case .investment(let input):
            guard (1...40).contains(input.years) else { throw .termOutOfRange }
            return .investment(try InvestmentAppraisal.result(input.input))
        case .purchasingPower(let input):
            guard FinanceLimits.amount.contains(input.amount) else { throw .amountOutOfRange }
            guard FinanceLimits.yearlyRate.contains(input.inflation) else { throw .rateOutOfRange }
            guard (1...50).contains(input.years) else { throw .termOutOfRange }
            return .purchasingPower(value: PurchasingPower.valueToday(of: input.amount, inflation: input.inflation, years: input.years),
                                    needed: PurchasingPower.amountNeeded(for: input.amount, inflation: input.inflation, years: input.years))
        }
    }
}

enum FinanceCalculatorResult {
    case savingsPlan(SavingsPlanResult)
    case requiredRate(RequiredRate)
    case requiredMonths(Int?)
    case loan(LoanResult)
    case investment(InvestmentResult)
    case purchasingPower(value: Money, needed: Money)
}

struct FinanceCalculatorDraft {
    private static let nonnegativeAmount: ClosedRange<Decimal> = 0...FinanceLimits.amount.upperBound
    private static let signedAmount = (-FinanceLimits.amount.upperBound)...FinanceLimits.amount.upperBound

    let kind: FinanceCalculationKind
    var fields: [FinanceCalculatorField: String] = [:]
    var timing = PaymentTiming.endOfMonth
    var deductTax = false
    var seeksGoalDuration = false
    var usesInitialRepayment = false
    var usesAnnualPayments = false
    var annualPayments: [Int: String] = [:]

    init(kind: FinanceCalculationKind) { self.kind = kind }

    init(parameters: FinanceCalculatorParameters, locale: Locale = .current) {
        kind = parameters.kind
        func money(_ value: Decimal) -> String {
            FinanceText.fieldText(Int(Money(rounding: value).cents), locale: locale)
        }
        func percent(_ value: Decimal) -> String {
            (100 * value).formatted(Decimal.FormatStyle(locale: locale).grouping(.never).precision(.fractionLength(0...3)))
        }
        switch parameters {
        case .savingsPlan(let input, let deductTax):
            fields = [
                .start: money(input.start), .monthlyRate: money(input.monthlyRate), .years: String(input.years),
                .yearlyReturn: percent(input.yearlyReturn), .yearlyCosts: percent(input.yearlyCosts),
                .yearlyIncrease: percent(input.yearlyIncrease), .inflation: percent(input.inflation)
            ]
            self.deductTax = deductTax
            timing = input.timing
        case .savingsGoal(let input):
            fields = [
                .target: money(input.targetAmount), .start: money(input.start), .yearlyReturn: percent(input.yearlyReturn),
                .yearlyCosts: percent(input.yearlyCosts)
            ]
            switch input.target {
            case .monthlyRate(let months): fields[.months] = String(months)
            case .duration(let monthlyRate):
                seeksGoalDuration = true
                fields[.monthlyRate] = money(monthlyRate)
            }
        case .loan(let input):
            fields = [.principal: money(input.principal), .yearlyRate: percent(input.yearlyRate)]
            fields[.horizon] = input.horizonMonths.map { String($0) }
            fields[.extraAmount] = input.extraRepayment.map(money)
            fields[.extraMonth] = input.extraRepaymentMonth.map { String($0) }
            switch input.term {
            case .months(let months): fields[.months] = String(months)
            case .initialRepayment(let rate):
                usesInitialRepayment = true
                fields[.initialRepayment] = percent(rate)
            }
        case .investment(let input):
            fields = [
                .purchase: money(input.purchase), .surplus: money(input.annualSurplus), .years: String(input.years),
                .residual: money(input.residual), .discountRate: percent(input.discountRate)
            ]
            usesAnnualPayments = input.usesAnnualPayments
            annualPayments = input.perYear.mapValues(money)
        case .purchasingPower(let input):
            fields = [.amount: money(input.amount), .inflation: percent(input.inflation), .years: String(input.years)]
        }
    }

    func parameters(locale: Locale = .current) throws(FinanceCalculatorInputIssue) -> FinanceCalculatorParameters {
        switch kind {
        case .savingsPlan:
            let start = try amount(.start, range: Self.nonnegativeAmount, default: 0, locale: locale)
            let monthlyRate = try amount(.monthlyRate, range: Self.nonnegativeAmount, locale: locale)
            let years = try term(.years, range: 1...50)
            let yearlyReturn = try rate(.yearlyReturn, locale: locale)
            let yearlyCosts = try rate(.yearlyCosts, nonnegative: true, default: 0, locale: locale)
            let yearlyIncrease = try rate(.yearlyIncrease, default: 0, locale: locale)
            let inflation = try rate(.inflation, default: 0, locale: locale)
            return .savingsPlan(SavingsPlanInput(start: start, monthlyRate: monthlyRate, yearlyReturn: yearlyReturn, years: years,
                                                 timing: timing, yearlyIncrease: yearlyIncrease, yearlyCosts: yearlyCosts, inflation: inflation),
                                deductTax: deductTax)
        case .savingsGoal:
            let goal = try amount(.target, locale: locale)
            let start = try amount(.start, range: Self.nonnegativeAmount, default: 0, locale: locale)
            let target: FinanceSavingsGoalInput.Target
            if seeksGoalDuration {
                target = .duration(monthlyRate: try amount(.monthlyRate, range: Self.nonnegativeAmount, locale: locale))
            } else {
                target = .monthlyRate(months: try term(.months, range: FinanceLimits.months))
            }
            return .savingsGoal(FinanceSavingsGoalInput(targetAmount: goal, start: start, yearlyReturn: try rate(.yearlyReturn, locale: locale),
                                                        yearlyCosts: try rate(.yearlyCosts, nonnegative: true, default: 0, locale: locale),
                                                        target: target))
        case .loan:
            let principal = try amount(.principal, locale: locale)
            let yearlyRate = try rate(.yearlyRate, locale: locale)
            let loanTerm: LoanTerm
            if usesInitialRepayment {
                loanTerm = .initialRepayment(try rate(.initialRepayment, nonnegative: true, locale: locale))
            } else {
                loanTerm = .months(try term(.months, range: FinanceLimits.months))
            }
            let horizon = value(.horizon).isEmpty ? nil : try term(.horizon, range: FinanceLimits.months)
            let extra = value(.extraAmount).isEmpty ? nil : try amount(.extraAmount, range: Self.nonnegativeAmount, locale: locale)
            let extraMonth = (extra ?? 0) > 0 ? try term(.extraMonth, range: 1...12) : nil
            return .loan(LoanInput(principal: principal, yearlyRate: yearlyRate, term: loanTerm, horizonMonths: horizon,
                                    extraRepayment: extra, extraRepaymentMonth: extraMonth))
        case .investment:
            let purchase = try amount(.purchase, locale: locale)
            let yearlySurplus = try amount(.surplus, range: Self.signedAmount, default: usesAnnualPayments ? 0 : nil, locale: locale)
            let years = try term(.years, range: 1...40)
            let residual = try amount(.residual, range: Self.nonnegativeAmount, default: 0, locale: locale)
            var payments: [Int: Decimal] = [:]
            for year in 1...years {
                guard let text = annualPayments[year], !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if let cents = MoneyField.cents(from: text, allowsNegative: true, locale: locale),
                   Self.signedAmount.contains(Decimal(cents) / 100) {
                    payments[year] = Decimal(cents) / 100
                } else if usesAnnualPayments {
                    throw .annualPayment(year)
                }
            }
            return .investment(FinanceInvestmentDraftInput(purchase: purchase, annualSurplus: yearlySurplus, years: years, residual: residual,
                                                            perYear: payments, usesAnnualPayments: usesAnnualPayments,
                                                            discountRate: try rate(.discountRate, locale: locale)))
        case .purchasingPower:
            return .purchasingPower(FinancePurchasingPowerInput(amount: try amount(.amount, locale: locale),
                                                                inflation: try rate(.inflation, locale: locale),
                                                                years: try term(.years, range: 1...50)))
        }
    }

    private func value(_ field: FinanceCalculatorField) -> String {
        fields[field, default: ""].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func amount(_ field: FinanceCalculatorField, range: ClosedRange<Decimal> = FinanceLimits.amount,
                        default defaultValue: Decimal? = nil, locale: Locale) throws(FinanceCalculatorInputIssue) -> Decimal {
        let text = value(field)
        if text.isEmpty, let defaultValue { return defaultValue }
        guard let cents = MoneyField.cents(from: text, allowsNegative: range.lowerBound < 0, locale: locale),
              range.contains(Decimal(cents) / 100) else { throw .field(field, .amountOutOfRange) }
        return Decimal(cents) / 100
    }

    private func term(_ field: FinanceCalculatorField, range: ClosedRange<Int>) throws(FinanceCalculatorInputIssue) -> Int {
        guard let term = Int(value(field)), range.contains(term) else { throw .field(field, .termOutOfRange) }
        return term
    }

    private func rate(_ field: FinanceCalculatorField, nonnegative: Bool = false, default defaultValue: Decimal? = nil,
                      locale: Locale) throws(FinanceCalculatorInputIssue) -> Decimal {
        let text = value(field)
        if text.isEmpty, let defaultValue { return defaultValue }
        guard let rate = PercentField.fraction(from: text, locale: locale), FinanceLimits.yearlyRate.contains(rate),
              !nonnegative || rate >= 0 else { throw .field(field, .rateOutOfRange) }
        return rate
    }
}
