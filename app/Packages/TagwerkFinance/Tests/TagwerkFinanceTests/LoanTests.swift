import Foundation
import Testing
@testable import TagwerkFinance

func loan(_ principal: String, rate: String, months: Int? = nil, initialRepayment: String? = nil, horizon: Int? = nil,
          extra: String? = nil, extraMonth: Int? = nil) -> LoanInput {
    LoanInput(principal: d(principal), yearlyRate: d(rate),
              term: months.map { .months($0) } ?? .initialRepayment(d(initialRepayment ?? "0.02")),
              horizonMonths: horizon, extraRepayment: extra.map(d), extraRepaymentMonth: extraMonth)
}

struct LoanTests {
    @Test func annuity_fiveYears() throws {
        let result = try Loan.result(loan("20000", rate: "0.05", months: 60))
        #expect(result.monthlyPayment == money("377.42"))
        #expect(result.rows.count == 60)
        let first = result.rows[0]
        #expect(first.month == 1)
        #expect(first.interest == money("83.33"))
        #expect(first.principal == money("294.09"))
        #expect(first.balance == money("19705.91"))
        #expect(result.rows.last?.payment == money("377.74"))
        #expect(result.rows.last?.balance == money("0.00"))
        #expect(result.totalInterest == money("2645.52"))
        #expect(result.monthsToPayOff == 60)
        #expect(!result.neverPaidOff)
    }

    @Test func initialRepayment_tenYears() throws {
        let result = try Loan.result(loan("300000", rate: "0.036", initialRepayment: "0.02", horizon: 120))
        #expect(result.monthlyPayment == money("1400.00"))
        #expect(result.rows[0].interest == money("900.00"))
        #expect(result.rows[0].principal == money("500.00"))
        #expect(result.rows[0].balance == money("299500.00"))
        #expect(result.rows[1].interest == money("898.50"))
        #expect(result.rows[1].principal == money("501.50"))
        #expect(result.balanceAtHorizon == money("227907.12"))
        #expect(result.interestUntilHorizon == money("95907.12"))
        #expect(result.monthsToPayOff == 344)
        #expect(result.rows.count == 344)
    }

    @Test func horizon_isOptional() throws {
        let result = try Loan.result(loan("20000", rate: "0.05", months: 60))
        #expect(result.balanceAtHorizon == nil)
        #expect(result.interestUntilHorizon == nil)
    }

    @Test func horizon_afterThePayoffIsZeroBalance() throws {
        let result = try Loan.result(loan("20000", rate: "0.05", months: 60, horizon: 120))
        #expect(result.balanceAtHorizon == money("0.00"))
        #expect(result.interestUntilHorizon == result.totalInterest)
    }

    @Test func closedForm_isTheCrossCheck() throws {
        let result = try Loan.result(loan("300000", rate: "0.036", initialRepayment: "0.02", horizon: 120))
        let closed = Loan.closedFormBalance(principal: d("300000"), yearlyRate: d("0.036"), payment: d("1400"), months: 120)
        #expect(Money(rounding: closed) == money("227907.14"))
        let planned = try #require(result.balanceAtHorizon)
        #expect(isClose(closed, planned.amount, tolerance: "0.05"))
    }

    @Test func closedForm_zeroInterest() {
        #expect(Loan.closedFormBalance(principal: d("12000"), yearlyRate: 0, payment: d("500"), months: 10) == d("7000"))
    }

    @Test func zeroInterest() throws {
        let result = try Loan.result(loan("12000", rate: "0", months: 24))
        #expect(result.monthlyPayment == money("500.00"))
        #expect(result.totalInterest == money("0.00"))
        #expect(result.rows.count == 24)
        #expect(result.rows.allSatisfy { $0.interest == Money.zero })
    }

    @Test func oneMonth() throws {
        let result = try Loan.result(loan("1000", rate: "0.06", months: 1))
        #expect(result.monthlyPayment == money("1005.00"))
        #expect(result.rows.count == 1)
        #expect(result.rows[0].payment == money("1005.00"))
        #expect(result.rows[0].balance == money("0.00"))
    }

    @Test func paymentDoesNotCoverInterest() throws {
        let result = try Loan.result(loan("100000", rate: "0.06", initialRepayment: "0"))
        #expect(result.neverPaidOff)
        #expect(result.monthsToPayOff == nil)
        #expect(result.monthlyPayment == money("500.00"))
    }

    @Test func extraRepayment_shortensTheTerm() throws {
        let result = try Loan.result(loan("300000", rate: "0.036", initialRepayment: "0.02", horizon: 120, extra: "5000", extraMonth: 12))
        let balance = try #require(result.balanceAtHorizon)
        #expect(balance < money("227907.12"))
        let months = try #require(result.monthsToPayOff)
        #expect(months < 344)
        let repaid = result.rows.reduce(Money.zero) { $0 + $1.principal + $1.extra }
        #expect(repaid == money("300000.00"))
        #expect(result.rows[11].extra == money("5000.00"))
        #expect(result.rows[10].extra == Money.zero)
        #expect(result.rows[23].extra == money("5000.00"))
    }

    @Test func extraRepayment_isCappedAtTheBalance() throws {
        let result = try Loan.result(loan("1000", rate: "0", months: 12, extra: "5000", extraMonth: 2))
        #expect(result.rows.count == 2)
        // 12,000 / 12 = 83.33 a month; after two payments 833.34 is left and the extra repayment is capped at that.
        #expect(result.rows[1].extra == money("833.34"))
        #expect(result.rows.last?.balance == Money.zero)
        let repaid = result.rows.reduce(Money.zero) { $0 + $1.principal + $1.extra }
        #expect(repaid == money("1000.00"))
    }

    /// Ten fixed cases (amount, yearly rate, months): the schedule invariants hold for all of them.
    static let cases: [(String, String, Int)] = [
        ("20000", "0.05", 60), ("250000", "0.0375", 120), ("1500", "0.099", 18), ("73456.78", "0.0123", 84), ("100000", "0.07", 36),
        ("999.99", "0.02", 7), ("45000", "0.0449", 96), ("12345.67", "0.0875", 48), ("300000", "0.03", 100), ("5000", "0", 13)
    ]

    @Test(arguments: cases) func properties(_ principal: String, _ rate: String, _ months: Int) throws {
        let result = try Loan.result(loan(principal, rate: rate, months: months))
        let repaid = result.rows.reduce(Money.zero) { $0 + $1.principal + $1.extra }
        #expect(repaid == money(principal))
        #expect(result.rows.last?.balance == Money.zero)
        #expect(result.rows.count == months)
        var previous = money(principal)
        for row in result.rows {
            #expect(row.principal.cents >= 0)
            #expect(row.payment.cents >= 0)
            #expect(row.interest.cents >= 0)
            #expect(row.balance <= previous)
            previous = row.balance
        }
        #expect(result.totalInterest == result.rows.reduce(Money.zero) { $0 + $1.interest })
        let last = try #require(result.rows.last)
        #expect(last.payment.cents <= result.monthlyPayment.cents + 100)
    }

    @Test func limits() {
        #expect(throws: FinanceInputError.amountOutOfRange) { try Loan.result(loan("0", rate: "0.05", months: 12)) }
        #expect(throws: FinanceInputError.amountOutOfRange) { try Loan.result(loan("100000001", rate: "0.05", months: 12)) }
        #expect(throws: FinanceInputError.termOutOfRange) { try Loan.result(loan("1000", rate: "0.05", months: 601)) }
        #expect(throws: FinanceInputError.termOutOfRange) { try Loan.result(loan("1000", rate: "0.05", months: 0)) }
        #expect(throws: FinanceInputError.rateOutOfRange) { try Loan.result(loan("1000", rate: "0.31", months: 12)) }
        #expect(throws: FinanceInputError.rateOutOfRange) { try Loan.result(loan("1000", rate: "0.05", initialRepayment: "0.5")) }
        #expect(throws: FinanceInputError.amountOutOfRange) { try Loan.result(loan("1000", rate: "0.05", months: 12, extra: "-1", extraMonth: 1)) }
    }

    @Test func inputIsCodable() throws {
        let input = loan("300000", rate: "0.036", initialRepayment: "0.02", horizon: 120, extra: "5000", extraMonth: 12)
        let data = try JSONEncoder().encode(input)
        #expect(try JSONDecoder().decode(LoanInput.self, from: data) == input)
        let monthsInput = loan("1000", rate: "0.05", months: 12)
        let monthsData = try JSONEncoder().encode(monthsInput)
        #expect(try JSONDecoder().decode(LoanInput.self, from: monthsData) == monthsInput)
    }
}
