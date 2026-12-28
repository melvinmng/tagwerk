import Foundation
import Testing
@testable import TagwerkFinance

struct MoneyEntryTests {
    @Test func entry_germanComma() {
        #expect(MoneyEntry.cents(from: "2.340,18", locale: german, allowsNegative: false) == 234_018)
        #expect(MoneyEntry.cents(from: "2340,18", locale: german, allowsNegative: false) == 234_018)
        #expect(MoneyEntry.cents(from: "0,5", locale: german, allowsNegative: false) == 50)
        #expect(MoneyEntry.cents(from: "12", locale: german, allowsNegative: false) == 1_200)
    }

    /// Assumption A11: a single dot with exactly three digits behind it is a thousands separator, otherwise a decimal point.
    @Test func entry_germanSinglePoint() {
        #expect(MoneyEntry.cents(from: "1.000", locale: german, allowsNegative: false) == 100_000)
        #expect(MoneyEntry.cents(from: "1.5", locale: german, allowsNegative: false) == 150)
        #expect(MoneyEntry.cents(from: "1.50", locale: german, allowsNegative: false) == 150)
        #expect(MoneyEntry.cents(from: "12.345,67", locale: german, allowsNegative: false) == 1_234_567)
        #expect(MoneyEntry.cents(from: "1.234.567", locale: german, allowsNegative: false) == 123_456_700)
    }

    @Test func entry_english() {
        #expect(MoneyEntry.cents(from: "1,234.56", locale: english, allowsNegative: false) == 123_456)
        #expect(MoneyEntry.cents(from: "1234.56", locale: english, allowsNegative: false) == 123_456)
        #expect(MoneyEntry.cents(from: "1,000", locale: english, allowsNegative: false) == 100_000)
    }

    @Test func entry_sign() {
        #expect(MoneyEntry.cents(from: "\u{2212}3200", locale: german, allowsNegative: true) == -320_000)
        #expect(MoneyEntry.cents(from: "-3200", locale: german, allowsNegative: true) == -320_000)
        #expect(MoneyEntry.cents(from: "\u{2212}3200", locale: german, allowsNegative: false) == nil)
        #expect(MoneyEntry.cents(from: "-3200", locale: german, allowsNegative: false) == nil)
    }

    @Test func entry_rejects() {
        #expect(MoneyEntry.cents(from: "", locale: german, allowsNegative: false) == nil)
        #expect(MoneyEntry.cents(from: "abc", locale: german, allowsNegative: false) == nil)
        // Three fraction digits are rejected, never rounded.
        #expect(MoneyEntry.cents(from: "1,234", locale: german, allowsNegative: false) == nil)
        #expect(MoneyEntry.cents(from: "1,2,3", locale: german, allowsNegative: false) == nil)
    }

    @Test(arguments: ["€12,50", " 12,50 € ", "12,50\u{00A0}€", " \u{202F}€\u{202F}12,50\u{00A0}"])
    func entry_readsOneEuroSignAtEitherEdge(_ input: String) {
        #expect(MoneyEntry.cents(from: input, locale: german, allowsNegative: false) == 1_250)
    }

    @Test(arguments: ["-€12.50", "€ -12.50", "−12.50 €", "–\u{202F}€\u{00A0}12.50"])
    func entry_readsSignedEuroAmountsWhereAllowed(_ input: String) {
        #expect(MoneyEntry.cents(from: input, locale: english, allowsNegative: true) == -1_250)
        #expect(MoneyEntry.cents(from: input, locale: english, allowsNegative: false) == nil)
    }

    @Test(arguments: ["12 € 34 €", "12 € 345", "12€34", "€12€", "€€ 12", "12 € €", "12,€50",
                      "-€12€", "€-€12", "-€-12", "12- €", "€", "- €"])
    func entry_rejectsMisplacedEuroSignsAndMinusSigns(_ input: String) {
        #expect(MoneyEntry.cents(from: input, locale: german, allowsNegative: true) == nil)
        #expect(MoneyEntry.cents(from: input, locale: english, allowsNegative: true) == nil)
    }

    @Test(arguments: [" ", "\u{00A0}", "\u{202F}", "\u{2009}", "\u{2007}"])
    func entry_readsSpaceGroupedThousands(_ separator: String) {
        #expect(MoneyEntry.cents(from: "1\(separator)234", locale: german, allowsNegative: false) == 123_400)
        #expect(MoneyEntry.cents(from: "1\(separator)234.5", locale: german, allowsNegative: false) == 123_450)
        #expect(MoneyEntry.cents(from: "1\(separator)234\(separator)567,89\(separator)€", locale: german,
                                 allowsNegative: false) == 123_456_789)
        #expect(MoneyEntry.cents(from: "€\(separator)1\(separator)234\(separator)567.89", locale: english,
                                 allowsNegative: false) == 123_456_789)
    }

    @Test(arguments: ["12 34", "12\u{00A0}34", "12\u{202F}34", "1234 567", "1  234", "1 23 456", "1 234 56",
                      "1 234 € 56", "1 ,23", "1, 23", "1,2 3", "1,234 567.89", "1.234 567,89",
                      "1 234,567.89", "1 234.567,89", "12\t345", "12\n345"])
    func entry_rejectsMalformedSpaces(_ input: String) {
        #expect(MoneyEntry.cents(from: input, locale: german, allowsNegative: true) == nil)
        #expect(MoneyEntry.cents(from: input, locale: english, allowsNegative: true) == nil)
    }

    @Test func entry_preservesCentsForLargeGroupedAmounts() {
        let input = "−999\u{202F}999\u{202F}999\u{202F}999\u{202F}999,99 €"
        #expect(MoneyEntry.cents(from: input, locale: german, allowsNegative: true) == -99_999_999_999_999_999)
    }

    @Test func entry_rejectsMisplacedGroups() {
        #expect(MoneyEntry.cents(from: "1.23.456", locale: german, allowsNegative: false) == nil)
        #expect(MoneyEntry.cents(from: "1234.567", locale: german, allowsNegative: false) == nil)
        #expect(MoneyEntry.cents(from: "1,234.56", locale: german, allowsNegative: false) == nil)
        #expect(MoneyEntry.cents(from: "1.2345", locale: german, allowsNegative: false) == nil)
    }

    @Test func entry_rejectsOverflow() {
        #expect(MoneyEntry.cents(from: "99999999999999999999", locale: german, allowsNegative: false) == nil)
    }

    @Test func percent_reads() {
        #expect(MoneyEntry.fraction(fromPercent: "6", locale: german) == d("0.06"))
        #expect(MoneyEntry.fraction(fromPercent: "3,6", locale: german) == d("0.036"))
        #expect(MoneyEntry.fraction(fromPercent: "26,375", locale: german) == d("0.26375"))
        #expect(MoneyEntry.fraction(fromPercent: "\u{2212}2", locale: german) == d("-0.02"))
        #expect(MoneyEntry.fraction(fromPercent: "5,5 %", locale: german) == d("0.055"))
    }

    @Test func percent_dotIsADecimalPointNotAThousandsSeparator() {
        #expect(MoneyEntry.fraction(fromPercent: "26.375", locale: german) == d("0.26375"))
        #expect(MoneyEntry.fraction(fromPercent: "3.5", locale: german) == d("0.035"))
    }

    @Test func percent_rejects() {
        #expect(MoneyEntry.fraction(fromPercent: "", locale: german) == nil)
        #expect(MoneyEntry.fraction(fromPercent: "x", locale: german) == nil)
        #expect(MoneyEntry.fraction(fromPercent: "1,2345", locale: german) == nil)
        #expect(MoneyEntry.fraction(fromPercent: "1,2,3", locale: german) == nil)
    }
}
