import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The texts of the finance area that format a figure or a date. All names and amounts are invented.
struct FinanceTextTests {
    let calendar = testCalendar()
    let german = Locale(identifier: "de_DE")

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
}
