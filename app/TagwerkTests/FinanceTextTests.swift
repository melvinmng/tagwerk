import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The texts of the finance area that format a figure or a date. All names and amounts are invented.
struct FinanceTextTests {
    let calendar = testCalendar()
    let german = Locale(identifier: "de_DE")

    @Test func accountDeletionMessageReflectsLinkedGoalCount() {
        #expect(FinanceText.accountDeletionMessage(linkedGoalCount: 0) == "Das Konto und alle seine Stände werden gelöscht.")
        #expect(FinanceText.accountDeletionMessage(linkedGoalCount: 1) == "Das Konto und alle seine Stände werden gelöscht. 1 verknüpftes Sparziel bleibt erhalten und verwendet danach den manuell gespeicherten Betrag.")
        #expect(FinanceText.accountDeletionMessage(linkedGoalCount: 12) == "Das Konto und alle seine Stände werden gelöscht. 12 verknüpfte Sparziele bleiben erhalten und verwenden danach ihre manuell gespeicherten Beträge.")
    }

    @Test func balanceChange_distinguishesDirectionNoChangeAndMissingHistory() {
        let increase = FinanceText.balanceChange(123, locale: german)
        let decrease = FinanceText.balanceChange(-123, locale: german)
        #expect(increase.visible.hasPrefix("+1,23"))
        #expect(decrease.visible.hasPrefix("−1,23"))
        #expect(increase.spoken.hasSuffix("mehr als zuvor"))
        #expect(decrease.spoken.hasSuffix("weniger als zuvor"))
        #expect(plain(decrease.spoken).contains("1,23 Euro"))
        #expect(FinanceText.balanceChange(0).visible == "Unverändert")
        #expect(FinanceText.balanceChange(nil).spoken == "Kein früherer Stand")
        #expect(FinanceText.balanceChange(1, locale: Locale(identifier: "en_US")).visible.hasPrefix("+€0.01"))
    }

    @Test func axisAmount_distinguishesSmallBalancesAndUsesCompactUnitsForLargeValues() {
        let ticks: [Int64] = [-12_500, 0, 12_500, 25_000, 100_000, 150_000, 100_000_000]
        let labels = ticks.map { FinanceText.axisAmount($0, locale: german) }
        #expect(Set(labels).count == ticks.count)
        #expect(labels[0].hasPrefix("−125"))
        #expect(labels[2].hasPrefix("125"))
        #expect(labels[5].contains("1,5"))
        #expect(FinanceText.axisAmount(156, locale: german).contains("1,56"))
        #expect(!labels[6].contains("1.000.000"))
    }

    // MARK: Entry row

    @Test func entrySubtitle_neverShowsAnAmount() {
        let day = PlanDay(year: 2026, month: 12, day: 10)
        let concealed = FinanceText.entrySubtitle(isConcealed: true, hasAccounts: true, balancesDay: day, calendar: calendar, locale: german)
        let noAccounts = FinanceText.entrySubtitle(isConcealed: false, hasAccounts: false, balancesDay: nil, calendar: calendar, locale: german)
        let withBalances = FinanceText.entrySubtitle(isConcealed: false, hasAccounts: true, balancesDay: day, calendar: calendar, locale: german)
        #expect(concealed == "Gesperrt")
        #expect(noAccounts == "Konten anlegen")
        #expect(withBalances.hasPrefix("Stände vom 10."))
        for text in [concealed, noAccounts, withBalances] {
            #expect(!text.contains("€") && !text.contains("EUR"), "\(text) names a currency")
        }
    }

    @Test func entrySubtitle_accountsWithoutABalance_askForBalances() {
        let text = FinanceText.entrySubtitle(isConcealed: false, hasAccounts: true, balancesDay: nil, calendar: calendar, locale: german)
        #expect(text == "Stände eintragen")
    }

    @Test func dates_areShortAndLong() {
        let day = PlanDay(year: 2026, month: 12, day: 10)
        #expect(FinanceText.shortDate(day, calendar: calendar, locale: german) == "10. Dez.")
        #expect(FinanceText.longDate(day, calendar: calendar, locale: german) == "10. Dezember")
    }

    // MARK: Amounts

    /// The text of an amount without the no-break spaces of the locale, so the digits and the sign are compared on their own.
    private func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
    }

    @Test func amount_formatsWithTwoDigits_andWholeEurosForEstimates() {
        let exact = plain(FinanceText.amount(2_185_018, locale: german))
        #expect(exact.hasPrefix("21.850,18") && exact.hasSuffix("€"))
        let whole = plain(FinanceText.amount(2_185_018, wholeEuros: true, locale: german))
        #expect(whole.hasPrefix("21.850") && !whole.contains(",") && whole.hasSuffix("€"))
        // Whole euros round half away from zero.
        #expect(plain(FinanceText.amount(2_308_474, wholeEuros: true, locale: german)).hasPrefix("23.085"))
        #expect(plain(FinanceText.amount(0, locale: german)).hasPrefix("0,00"))
    }

    @Test func amount_ofADebt_hasAMinusInFront() {
        let debt = plain(FinanceText.amount(-320_000, locale: german))
        #expect(debt.hasPrefix("\u{2212}3.200,00"))
        // The sign of a negative amount appears once.
        #expect(!debt.dropFirst().contains("\u{2212}") && !debt.contains("-"))
    }

    @Test func minimumCentBalanceKeepsItsMagnitudeAndSign() {
        let digits = "92.233.720.368.547.758,08"
        #expect(FinanceText.amount(.min, locale: german).hasPrefix("−" + digits))
        #expect(FinanceText.spokenAmount(.min, locale: german).hasPrefix("minus " + digits))
    }

    @Test func liability_isSpokenAsDebt() {
        let day = PlanDay(year: 2026, month: 12, day: 10)
        let spoken = FinanceText.accountSpoken(name: "Studienkredit", kind: .liability, balance: -320_000, balanceDay: day,
                                               calendar: calendar, locale: german)
        #expect(spoken.hasPrefix("Studienkredit, Schulden, minus 3.200,00"))
        #expect(spoken.contains("Euro") && spoken.hasSuffix("Stand vom 10. Dezember"))
        let checking = FinanceText.accountSpoken(name: "Girokonto", kind: .checking, balance: 234_018, balanceDay: day,
                                                 calendar: calendar, locale: german)
        #expect(checking == "Girokonto, 2.340,18 Euro, Stand vom 10. Dezember")
        let empty = FinanceText.accountSpoken(name: "Bausparer", kind: .savings, balance: nil, balanceDay: nil, calendar: calendar,
                                              locale: german)
        #expect(empty == "Bausparer, Noch kein Stand")
    }

    @MainActor @Test func detailTitlesMoveIntoThePageBeforeTheyCompeteWithToolbarButtons() {
        let short = DetailNavigationTitle.requiredWidth(for: "Girokonto")
        let long = DetailNavigationTitle.requiredWidth(for: "Gemeinsame Rücklagen für das nächste Studienjahr")
        #expect(short <= 320)
        #expect(long > 430)
    }

    @Test func accountDetail_namesNonLiquidAndDate() {
        let day = PlanDay(year: 2026, month: 12, day: 1)
        #expect(FinanceText.accountDetail(kind: .securities, countsAsLiquid: false, balanceDay: day, calendar: calendar, locale: german)
                == "nicht liquide · Stand vom 1. Dez.")
        #expect(FinanceText.accountDetail(kind: .checking, countsAsLiquid: true, balanceDay: day, calendar: calendar, locale: german)
                == "Stand vom 1. Dez.")
        #expect(FinanceText.accountDetail(kind: .liability, countsAsLiquid: false, balanceDay: day, calendar: calendar, locale: german)
                == "Schulden · Stand vom 1. Dez.")
        #expect(FinanceText.accountDetail(kind: .cash, countsAsLiquid: true, balanceDay: nil, calendar: calendar, locale: german)
                == "Noch kein Stand")
    }

    @Test func fieldText_isReadBackUnchanged() {
        for cents in [0, 5, 123_456, -320_000, 100_000_000] {
            let text = FinanceText.fieldText(cents, locale: german)
            #expect(MoneyField.cents(from: text, allowsNegative: true, locale: german) == cents, "\(text)")
        }
        #expect(FinanceText.fieldText(123_456, locale: german) == "1234,56")
    }

    @Test func moneyField_rejectsWhatIsNotAnAmount() {
        #expect(MoneyField.isInvalid("12,345", allowsNegative: true, locale: german))
        #expect(MoneyField.isInvalid("abc", allowsNegative: true, locale: german))
        #expect(MoneyField.isInvalid("-5", allowsNegative: false, locale: german))
        #expect(!MoneyField.isInvalid("", allowsNegative: true, locale: german))
        #expect(MoneyField.isInvalid("\u{2212}", allowsNegative: true, locale: german))
        #expect(MoneyField.isInvalid("-", allowsNegative: true, locale: german))
        #expect(!MoneyField.isInvalid("\u{2212}12,50", allowsNegative: true, locale: german))
        #expect(!MoneyField.isInvalid("1.234,56", allowsNegative: true, locale: german))
        #expect(MoneyField.cents(from: "1.234,56", allowsNegative: true, locale: german) == 123_456)
        #expect(MoneyField.cents(from: "\u{2212}3.200", allowsNegative: true, locale: german) == -320_000)
    }

    @Test func moneyField_validatesAndSavesTheSamePastedText() {
        let pasted = "\t12,34 €\n"
        #expect(!MoneyField.isInvalid(pasted, allowsNegative: true, locale: german))
        #expect(MoneyField.cents(from: pasted, allowsNegative: true, locale: german) == 1_234)
        for invalid in ["12 € 34 €", "12 34", "12\n34", "--12"] {
            #expect(MoneyField.isInvalid(invalid, allowsNegative: true, locale: german))
            #expect(MoneyField.cents(from: invalid, allowsNegative: true, locale: german) == nil)
            #expect(MoneyField.togglingSign(of: invalid, locale: german) == invalid)
        }
    }

    @Test func moneyField_togglesEveryAcceptedMinusPosition() {
        #expect(MoneyField.togglingSign(of: "") == "−")
        #expect(MoneyField.togglingSign(of: "−") == "")
        for amount in ["€ -12,34", "–12,34 €", "− € 12,34", "€−12,34", "\t−12,34\n"] {
            let positive = MoneyField.togglingSign(of: amount, locale: german)
            #expect(MoneyField.cents(from: positive, allowsNegative: true, locale: german) == 1_234)
            let negative = MoneyField.togglingSign(of: positive, locale: german)
            #expect(MoneyField.cents(from: negative, allowsNegative: true, locale: german) == -1_234)
        }
    }

    @Test func percentField_readsAPercentage() {
        #expect(PercentField.fraction(from: "3,6", locale: german) == Decimal(string: "0.036"))
        #expect(PercentField.isInvalid("x", locale: german))
        #expect(!PercentField.isInvalid("", locale: german))
    }
}
