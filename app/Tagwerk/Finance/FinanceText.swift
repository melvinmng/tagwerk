import Foundation
import TagwerkCore

/// The texts of the finance area that rely on a figure or a date. One place formats every amount (`amount`), so no view builds a
/// currency string itself. The functions take the locale and the calendar, so a test pins both.
enum FinanceText {
    /// "10. Dez." (German), "Dec 10" (English): day and month, abbreviated.
    static func shortDate(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        day.startDate(in: calendar)
            .formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated))
    }

    /// "10. Dezember" (German), "December 10" (English): day and month in full, for VoiceOver.
    static func longDate(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        day.startDate(in: calendar)
            .formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).day().month(.wide))
    }

    /// The second line of the row "Finanzen" at the head of "Aufgaben". It never shows an amount, also without the lock: the row
    /// stands outside of the lock and in the app switcher (assumption A4).
    static func entrySubtitle(isConcealed: Bool, hasAccounts: Bool, balancesDay: PlanDay?, calendar: Calendar,
                              locale: Locale = .current) -> String {
        if isConcealed { return String(localized: "Gesperrt") }
        guard hasAccounts else { return String(localized: "Konten anlegen") }
        guard let balancesDay else { return String(localized: "Stände eintragen") }
        return String(localized: "Stände vom \(shortDate(balancesDay, calendar: calendar, locale: locale))")
    }
}
