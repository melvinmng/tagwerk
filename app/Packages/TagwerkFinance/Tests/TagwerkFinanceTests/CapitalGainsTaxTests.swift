import Foundation
import Testing
@testable import TagwerkFinance

struct CapitalGainsTaxTests {
    static func settings(rate: String = "0.26375", allowance: String = "1000", exemption: String = "0.30") -> CapitalGainsTaxSettings {
        CapitalGainsTaxSettings(rate: d(rate), allowance: d(allowance), partialExemption: d(exemption))
    }

    @Test func reference() {
        #expect(CapitalGainsTax.tax(gain: d("20000"), settings: Self.settings()) == money("3428.75"))
    }

    @Test func gainBelowAllowance_isTaxFree() {
        #expect(CapitalGainsTax.tax(gain: d("1000"), settings: Self.settings()) == Money.zero)
        // 1,428.57 * 0.7 = 999.999: still below the allowance.
        #expect(CapitalGainsTax.tax(gain: d("1428.57"), settings: Self.settings()) == Money.zero)
    }

    @Test func loss_isTaxFree() {
        #expect(CapitalGainsTax.tax(gain: d("-500"), settings: Self.settings()) == Money.zero)
    }

    @Test func noExemption() {
        #expect(CapitalGainsTax.tax(gain: d("2000"), settings: Self.settings(exemption: "0")) == money("263.75"))
    }

    @Test func largerAllowance_forJointAssessment() {
        // 20,000 x 0.7 = 14,000; less 2,000 = 12,000; x 26.375 % = 3,165.00.
        #expect(CapitalGainsTax.tax(gain: d("20000"), settings: Self.settings(allowance: "2000")) == money("3165.00"))
    }

    @Test func defaults_areGermany2026() {
        let settings = CapitalGainsTaxSettings.germany2026
        #expect(settings.rate == d("0.26375"))
        #expect(settings.allowance == d("1000"))
        #expect(settings.partialExemption == d("0.30"))
        #expect(CapitalGainsTaxSettings.partialExemptionSteps == [d("0"), d("0.15"), d("0.30")])
    }

    @Test func settingsAreCodable() throws {
        let data = try JSONEncoder().encode(CapitalGainsTaxSettings.germany2026)
        #expect(try JSONDecoder().decode(CapitalGainsTaxSettings.self, from: data) == .germany2026)
    }

    @Test func rateComposition_isTheFlatTaxWithSolidaritySurcharge() {
        // 25 % flat tax plus 5.5 % solidarity surcharge on it: 25 % x 1.055 = 26.375 %.
        #expect(d("0.25") * d("1.055") == d("0.26375"))
    }
}
