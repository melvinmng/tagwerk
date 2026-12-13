import Foundation
import Testing
@testable import TagwerkFinance

struct PurchasingPowerTests {
    @Test func purchasingPower() {
        #expect(PurchasingPower.valueToday(of: d("1000"), inflation: d("0.02"), years: 20) == money("672.97"))
        #expect(PurchasingPower.amountNeeded(for: d("1000"), inflation: d("0.02"), years: 20) == money("1485.95"))
    }

    @Test func purchasingPower_zeroAndDeflation() {
        #expect(PurchasingPower.valueToday(of: d("1000"), inflation: 0, years: 20) == money("1000.00"))
        #expect(PurchasingPower.amountNeeded(for: d("1000"), inflation: 0, years: 20) == money("1000.00"))
        #expect(PurchasingPower.valueToday(of: d("1000"), inflation: d("-0.01"), years: 10) > money("1000.00"))
        #expect(PurchasingPower.amountNeeded(for: d("1000"), inflation: d("-0.01"), years: 10) < money("1000.00"))
    }

    @Test func purchasingPower_zeroYears() {
        #expect(PurchasingPower.valueToday(of: d("1234.56"), inflation: d("0.05"), years: 0) == money("1234.56"))
    }
}
