import Foundation
import Testing
@testable import TagwerkFinance

struct MoneyTests {
    @Test func rounding_halfAwayFromZero() {
        #expect(Money(rounding: d("0.005")).cents == 1)
        #expect(Money(rounding: d("0.004")).cents == 0)
        #expect(Money(rounding: d("2.675")).cents == 268)
        #expect(Money(rounding: d("-0.005")).cents == -1)
        #expect(Money(rounding: d("-2.675")).cents == -268)
    }

    @Test func roundedUp_nextCent() {
        #expect(Money.roundedUp(d("1000") / 3) == d("333.34"))
        #expect(Money.roundedUp(d("1200") / 7) == d("171.43"))
        #expect(Money.roundedUp(d("100.00")) == d("100.00"))
    }

    @Test func money_centsRoundTrip() {
        #expect(money("2340.18").cents == 234_018)
        #expect(money("-3200.00").cents == -320_000)
        #expect(money("100000000.00").cents == 10_000_000_000)
        #expect(Money(cents: 234_018).amount == d("2340.18"))
        #expect(Money(cents: -320_000).amount == d("-3200"))
        #expect(Money(cents: 10_000_000_000).amount == d("100000000"))
    }

    @Test func money_arithmeticAndOrder() {
        #expect(Money(cents: 150) + Money(cents: 250) == Money(cents: 400))
        #expect(Money(cents: 150) - Money(cents: 250) == Money(cents: -100))
        #expect(-Money(cents: 150) == Money(cents: -150))
        #expect(Money(cents: 1) < Money(cents: 2))
        #expect([Money(cents: 100), Money(cents: 250)].reduce(Money.zero, +) == Money(cents: 350))
    }

    @Test func money_codableRoundTrip() throws {
        let data = try JSONEncoder().encode(Money(cents: 4_711))
        #expect(try JSONDecoder().decode(Money.self, from: data) == Money(cents: 4_711))
    }

    @Test func limits_matchTheSpecification() {
        #expect(FinanceLimits.amount.lowerBound == d("0.01"))
        #expect(FinanceLimits.amount.upperBound == d("100000000"))
        #expect(FinanceLimits.months == 1...600)
        #expect(FinanceLimits.yearlyRate == d("-0.10")...d("0.30"))
    }
}
