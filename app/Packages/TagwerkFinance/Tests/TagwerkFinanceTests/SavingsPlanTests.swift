import Foundation
import Testing
@testable import TagwerkFinance

func plan(start: String = "0", rate: String = "0", yearlyReturn: String, years: Int, timing: PaymentTiming = .endOfMonth,
          increase: String = "0", costs: String = "0", inflation: String = "0") -> SavingsPlanInput {
    SavingsPlanInput(start: d(start), monthlyRate: d(rate), yearlyReturn: d(yearlyReturn), years: years, timing: timing,
                     yearlyIncrease: d(increase), yearlyCosts: d(costs), inflation: d(inflation))
}

struct SavingsPlanTests {
    @Test func lumpSum() throws {
        let result = try SavingsPlan.result(plan(start: "10000", yearlyReturn: "0.05", years: 10))
        #expect(result.futureValue == money("16288.95"))
        #expect(result.deposits == money("10000.00"))
        #expect(result.gain == money("6288.95"))
    }

    @Test func monthlyRate_endOfMonth() throws {
        let result = try SavingsPlan.result(plan(rate: "200", yearlyReturn: "0.06", years: 20))
        #expect(result.futureValue == money("90687.73"))
        #expect(result.deposits == money("48000.00"))
        #expect(result.gain == money("42687.73"))
    }

    @Test func monthlyRate_startOfMonth() throws {
        let result = try SavingsPlan.result(plan(rate: "200", yearlyReturn: "0.06", years: 20, timing: .startOfMonth))
        #expect(result.futureValue == money("91129.15"))
        #expect(result.deposits == money("48000.00"))
    }

    @Test func yearlyIncrease() throws {
        let result = try SavingsPlan.result(plan(rate: "200", yearlyReturn: "0.06", years: 20, increase: "0.02"))
        #expect(result.futureValue == money("106081.37"))
        #expect(result.deposits == money("58313.69"))
    }

    @Test func inflation() throws {
        let result = try SavingsPlan.result(plan(rate: "200", yearlyReturn: "0.06", years: 20, inflation: "0.02"))
        #expect(result.futureValue == money("90687.73"))
        #expect(result.realFutureValue == money("61030.24"))
        #expect(isClose(result.realReturn, d("0.039216"), tolerance: "0.0000005"))
    }

    @Test func zeroReturn() throws {
        let result = try SavingsPlan.result(plan(start: "1000", rate: "100", yearlyReturn: "0", years: 2))
        #expect(result.futureValue == money("3400.00"))
        #expect(result.gain == money("0.00"))
        let startOfMonth = try SavingsPlan.result(plan(start: "1000", rate: "100", yearlyReturn: "0", years: 2, timing: .startOfMonth))
        #expect(startOfMonth.futureValue == money("3400.00"))
    }

    @Test func costsReduceTheReturn() throws {
        let result = try SavingsPlan.result(plan(rate: "200", yearlyReturn: "0.06", years: 20, costs: "0.005"))
        #expect(result.netReturn == d("0.0547"))
        let withoutCosts = try SavingsPlan.result(plan(rate: "200", yearlyReturn: "0.06", years: 20))
        #expect(result.futureValue < withoutCosts.futureValue)
    }

    @Test func negativeReturn_isAllowed() throws {
        let result = try SavingsPlan.result(plan(start: "1000", rate: "100", yearlyReturn: "-0.02", years: 5))
        #expect(result.futureValue < result.deposits)
        #expect(result.gain.cents < 0)
    }

    @Test func limits() {
        #expect(throws: FinanceInputError.termOutOfRange) { try SavingsPlan.result(plan(rate: "100", yearlyReturn: "0.05", years: 0)) }
        #expect(throws: FinanceInputError.termOutOfRange) { try SavingsPlan.result(plan(rate: "100", yearlyReturn: "0.05", years: 51)) }
        #expect(throws: FinanceInputError.rateOutOfRange) { try SavingsPlan.result(plan(rate: "100", yearlyReturn: "0.31", years: 10)) }
        #expect(throws: FinanceInputError.rateOutOfRange) { try SavingsPlan.result(plan(rate: "100", yearlyReturn: "-0.11", years: 10)) }
        #expect(throws: FinanceInputError.amountOutOfRange) { try SavingsPlan.result(plan(start: "100000001", yearlyReturn: "0.05", years: 10)) }
        #expect(throws: FinanceInputError.amountOutOfRange) { try SavingsPlan.result(plan(rate: "-1", yearlyReturn: "0.05", years: 10)) }
    }

    @Test func limits_acceptTheBoundaries() throws {
        _ = try SavingsPlan.result(plan(start: "100000000", yearlyReturn: "0.30", years: 50))
        _ = try SavingsPlan.result(plan(rate: "100", yearlyReturn: "-0.10", years: 1))
    }

    @Test func properties() throws {
        var previous: Money?
        for percent in [-5, 0, 1, 3, 5, 8, 12, 20] {
            let rate = Decimal(percent) / 100
            let result = try SavingsPlan.result(SavingsPlanInput(start: d("1000"), monthlyRate: d("150"), yearlyReturn: rate, years: 15,
                                                                 timing: .endOfMonth, yearlyIncrease: 0, yearlyCosts: 0, inflation: 0))
            if let previous { #expect(result.futureValue > previous) }
            previous = result.futureValue
        }
        for percent in [0, 2, 6, 11] {
            let rate = Decimal(percent) / 100
            let end = try SavingsPlan.result(plan(start: "500", rate: "120", yearlyReturn: rate.description, years: 12))
            let start = try SavingsPlan.result(plan(start: "500", rate: "120", yearlyReturn: rate.description, years: 12, timing: .startOfMonth))
            #expect(start.futureValue >= end.futureValue)
        }
    }

    @Test func yearly_lastValueIsTheFutureValue_andDepositsAddUp() throws {
        let result = try SavingsPlan.result(plan(start: "1000", rate: "200", yearlyReturn: "0.06", years: 20, increase: "0.02"))
        #expect(result.yearly.count == 20)
        #expect(result.yearly.map(\.year) == Array(1...20))
        #expect(result.yearly.last?.value == result.futureValue)
        #expect(result.yearly.last?.deposits == result.deposits)
        #expect(result.yearly.first?.deposits == money("3400.00"))
        let values = result.yearly.map(\.value)
        #expect(values == values.sorted())
        // Deposits = start + the twenty yearly sums of twelve rates that grow by 2 % each year.
        let rates = (0..<20).reduce(Decimal(0)) { total, year in total + d("2400") * pow(d("1.02"), year) }
        #expect(isClose(result.deposits.amount, d("1000") + rates, tolerance: "0.01"))
    }

    @Test func requiredRate() throws {
        let withReturn = try SavingsPlan.requiredRate(target: d("15000"), start: d("3000"), months: 36, yearlyReturn: d("0.02"), yearlyCosts: 0)
        #expect(withReturn == .rate(money("318.84")))
        let withoutReturn = try SavingsPlan.requiredRate(target: d("15000"), start: d("3000"), months: 36, yearlyReturn: 0, yearlyCosts: 0)
        #expect(withoutReturn == .rate(money("333.33")))
    }

    @Test func requiredRate_reachedWithoutRates() throws {
        let result = try SavingsPlan.requiredRate(target: d("3100"), start: d("3000"), months: 36, yearlyReturn: d("0.02"), yearlyCosts: 0)
        #expect(result == .reachedWithoutRates)
        let equal = try SavingsPlan.requiredRate(target: d("3000"), start: d("3000"), months: 12, yearlyReturn: 0, yearlyCosts: 0)
        #expect(equal == .reachedWithoutRates)
    }

    @Test func requiredRate_limits() {
        #expect(throws: FinanceInputError.termOutOfRange) {
            try SavingsPlan.requiredRate(target: d("15000"), start: 0, months: 0, yearlyReturn: 0, yearlyCosts: 0)
        }
        #expect(throws: FinanceInputError.termOutOfRange) {
            try SavingsPlan.requiredRate(target: d("15000"), start: 0, months: 601, yearlyReturn: 0, yearlyCosts: 0)
        }
        #expect(throws: FinanceInputError.amountOutOfRange) {
            try SavingsPlan.requiredRate(target: 0, start: 0, months: 12, yearlyReturn: 0, yearlyCosts: 0)
        }
        #expect(throws: FinanceInputError.rateOutOfRange) {
            try SavingsPlan.requiredRate(target: d("1000"), start: 0, months: 12, yearlyReturn: d("0.4"), yearlyCosts: 0)
        }
    }

    @Test func requiredRate_costsRaiseTheRate() throws {
        let without = try SavingsPlan.requiredRate(target: d("15000"), start: d("3000"), months: 36, yearlyReturn: d("0.05"), yearlyCosts: 0)
        let with = try SavingsPlan.requiredRate(target: d("15000"), start: d("3000"), months: 36, yearlyReturn: d("0.05"), yearlyCosts: d("0.01"))
        guard case .rate(let low) = without, case .rate(let high) = with else { Issue.record("Expected rates"); return }
        #expect(high > low)
    }

    @Test func requiredMonths() throws {
        let months = try SavingsPlan.requiredMonths(target: d("15000"), start: d("3000"), monthlyRate: d("320"), yearlyReturn: d("0.02"), yearlyCosts: 0)
        #expect(months == 36)
    }

    @Test func requiredMonths_withoutReturn() throws {
        let months = try SavingsPlan.requiredMonths(target: d("1000"), start: 0, monthlyRate: d("100"), yearlyReturn: 0, yearlyCosts: 0)
        #expect(months == 10)
        let rounded = try SavingsPlan.requiredMonths(target: d("1001"), start: 0, monthlyRate: d("100"), yearlyReturn: 0, yearlyCosts: 0)
        #expect(rounded == 11)
    }

    @Test func requiredMonths_never() throws {
        #expect(try SavingsPlan.requiredMonths(target: d("1000"), start: 0, monthlyRate: 0, yearlyReturn: 0, yearlyCosts: 0) == nil)
        // 1 euro a month does not reach one million within 600 months.
        #expect(try SavingsPlan.requiredMonths(target: d("1000000"), start: 0, monthlyRate: 1, yearlyReturn: 0, yearlyCosts: 0) == nil)
    }

    @Test func requiredMonths_alreadyReached() throws {
        let months = try SavingsPlan.requiredMonths(target: d("1000"), start: d("1500"), monthlyRate: 0, yearlyReturn: d("0.02"), yearlyCosts: 0)
        #expect(months == 0)
    }

    @Test func requiredMonths_exactIntegerResultIsNotRoundedUp() throws {
        // 12 deposits of 250 reach exactly 3,000 at 0 %: floating-point noise must not produce 13.
        let months = try SavingsPlan.requiredMonths(target: d("3000"), start: 0, monthlyRate: d("250"), yearlyReturn: 0, yearlyCosts: 0)
        #expect(months == 12)
    }

    @Test func inputIsCodable() throws {
        let input = plan(start: "1000", rate: "200", yearlyReturn: "0.06", years: 20, increase: "0.02", costs: "0.005", inflation: "0.02")
        let data = try JSONEncoder().encode(input)
        #expect(try JSONDecoder().decode(SavingsPlanInput.self, from: data) == input)
    }
}
