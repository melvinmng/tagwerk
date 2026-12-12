import Foundation
import Testing
@testable import TagwerkFinance

func series(_ values: String...) -> [Decimal] { values.map(d) }

struct InvestmentAppraisalTests {
    static let reference = series("-10000", "3000", "3000", "3000", "3000")

    @Test func reference() throws {
        let result = try InvestmentAppraisal.result(InvestmentInput(cashFlows: Self.reference, discountRate: d("0.04")))
        #expect(result.netPresentValue == money("889.69"))
        let rate = try #require(result.internalRate)
        #expect(isClose(rate, d("0.077138"), tolerance: "0.0000011"))
        #expect(result.paybackYears == d("3.33"))
        #expect(result.discountedPaybackYears == d("3.65"))
    }

    @Test func irr_makesNetPresentValueZero() throws {
        let cases = [Self.reference, series("-5000", "1000", "1500", "2000", "2500"), series("-20000", "0", "0", "9000", "9000", "9000")]
        for flows in cases {
            let result = try InvestmentAppraisal.result(InvestmentInput(cashFlows: flows, discountRate: d("0.03")))
            let rate = try #require(result.internalRate)
            // The rate is rounded to six fraction digits, so the net present value changes sign within one unit of the last digit.
            let step = d("0.000001")
            #expect(InvestmentAppraisal.netPresentValue(flows, rate: rate - step) > 0)
            #expect(InvestmentAppraisal.netPresentValue(flows, rate: rate + step) < 0)
        }
    }

    @Test func irr_needsExactlyOneSignChange() throws {
        let twoChanges = try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("-1000", "3000", "-2500"), discountRate: d("0.04")))
        #expect(twoChanges.internalRate == nil)
        let allPositive = try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("1000", "2000", "3000"), discountRate: d("0.04")))
        #expect(allPositive.internalRate == nil)
        let allNegative = try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("-1000", "-2000"), discountRate: d("0.04")))
        #expect(allNegative.internalRate == nil)
        #expect(twoChanges.netPresentValue == Money(rounding: InvestmentAppraisal.netPresentValue(series("-1000", "3000", "-2500"), rate: d("0.04"))))
    }

    @Test func irr_zeroPaymentsDoNotCountAsSignChanges() throws {
        let result = try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("-1000", "0", "0", "1500"), discountRate: d("0.04")))
        let rate = try #require(result.internalRate)
        // 1500 / 1000 over three years: 1.5^(1/3) - 1 = 14.4714 %.
        #expect(isClose(rate, d("0.144714"), tolerance: "0.000002"))
    }

    @Test func payback_notWithinTheSeries() throws {
        let result = try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("-10000", "1000", "1000", "1000", "1000"), discountRate: d("0.04")))
        #expect(result.paybackYears == nil)
        #expect(result.discountedPaybackYears == nil)
    }

    @Test func series_fromSimpleInput() {
        let flows = InvestmentInput.series(purchase: d("10000"), yearlySurplus: d("3000"), years: 4, residualValue: d("500"))
        #expect(flows == series("-10000", "3000", "3000", "3000", "3500"))
    }

    @Test func zeroDiscountRate() throws {
        let result = try InvestmentAppraisal.result(InvestmentInput(cashFlows: Self.reference, discountRate: 0))
        #expect(result.netPresentValue == money("2000.00"))
        #expect(result.paybackYears == d("3.33"))
        #expect(result.discountedPaybackYears == result.paybackYears)
    }

    @Test func emptyOrSingleElementSeries() {
        #expect(throws: FinanceInputError.emptySeries) { try InvestmentAppraisal.result(InvestmentInput(cashFlows: [], discountRate: d("0.04"))) }
        #expect(throws: FinanceInputError.emptySeries) { try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("-1000"), discountRate: d("0.04"))) }
    }

    @Test func limits() {
        #expect(throws: FinanceInputError.rateOutOfRange) { try InvestmentAppraisal.result(InvestmentInput(cashFlows: Self.reference, discountRate: d("0.31"))) }
        #expect(throws: FinanceInputError.amountOutOfRange) {
            try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("-100000001", "3000"), discountRate: d("0.04")))
        }
        #expect(throws: FinanceInputError.termOutOfRange) {
            try InvestmentAppraisal.result(InvestmentInput(cashFlows: Array(repeating: d("1"), count: 102), discountRate: d("0.04")))
        }
    }

    @Test func paybackWithinTheFirstYearAndImmediate() throws {
        let fast = try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("-1000", "4000"), discountRate: 0))
        #expect(fast.paybackYears == d("0.25"))
        let free = try InvestmentAppraisal.result(InvestmentInput(cashFlows: series("0", "500"), discountRate: 0))
        #expect(free.paybackYears == 0)
    }

    @Test func inputIsCodable() throws {
        let input = InvestmentInput(cashFlows: Self.reference, discountRate: d("0.04"))
        let data = try JSONEncoder().encode(input)
        #expect(try JSONDecoder().decode(InvestmentInput.self, from: data) == input)
    }
}
