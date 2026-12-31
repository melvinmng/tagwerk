import Foundation
import TagwerkCore
import TagwerkFinance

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

    static func accountDeletionMessage(linkedGoalCount: Int) -> String {
        switch linkedGoalCount {
        case 0:
            String(localized: "Das Konto und alle seine Stände werden gelöscht.")
        case 1:
            String(localized: "Das Konto und alle seine Stände werden gelöscht. 1 verknüpftes Sparziel bleibt erhalten und verwendet danach den manuell gespeicherten Betrag.")
        default:
            String(localized: "Das Konto und alle seine Stände werden gelöscht. \(linkedGoalCount) verknüpfte Sparziele bleiben erhalten und verwenden danach ihre manuell gespeicherten Beträge.")
        }
    }

    // MARK: Amounts

    /// The one place that formats an amount: "21.850,18 €" (German), "€21,850.18" (English). A negative amount gets the typographic
    /// minus in front ("−3.200,00 €"), so a liability reads as one without a colour. `wholeEuros` drops the cents, for an
    /// estimate whose cents would be false precision.
    static func amount(_ cents: Int, wholeEuros: Bool = false, locale: Locale = .current) -> String {
        let text = Self.magnitude(cents, wholeEuros: wholeEuros)
            .formatted(Decimal.FormatStyle.Currency(code: "EUR", locale: locale)
                .precision(.fractionLength(wholeEuros ? 0 : 2)))
        return cents < 0 ? "\u{2212}" + text : text
    }

    static func balanceChange(_ cents: Decimal?, locale: Locale = .current) -> (visible: String, spoken: String) {
        guard let cents else {
            let text = String(localized: "Kein früherer Stand")
            return (text, text)
        }
        guard cents != 0 else {
            let text = String(localized: "Unverändert")
            return (text, text)
        }
        let euros = abs(cents) / 100
        let currency = Decimal.FormatStyle.Currency(code: "EUR", locale: locale).precision(.fractionLength(2))
        let signed = (cents > 0 ? "+" : "−") + euros.formatted(currency)
        let spoken = euros.formatted(currency.presentation(.fullName))
        return (String(localized: "\(signed) gegenüber dem vorigen Stand"),
                cents > 0 ? String(localized: "\(spoken) mehr als zuvor") : String(localized: "\(spoken) weniger als zuvor"))
    }

    /// Avoid rounding distinct small tick marks to the same zero-thousand label.
    static func axisAmount(_ cents: Int64, locale: Locale = .current) -> String {
        if cents.magnitude < 100_000 {
            return amount(Int(cents), wholeEuros: cents.isMultiple(of: 100), locale: locale)
        }
        let inMillions = cents.magnitude >= 100_000_000
        let scaled = Decimal(cents) / (inMillions ? 100_000_000 : 100_000)
        let number = scaled.formatted(.number.locale(locale).precision(.fractionLength(0...2)))
        return inMillions ? String(localized: "\(number) Mio. €", locale: locale) : String(localized: "\(number) T€", locale: locale)
    }

    /// The amount for VoiceOver: "2.340,18 Euro", "minus 3.200,00 Euro". The words replace the sign, which is read unreliably.
    static func spokenAmount(_ cents: Int, wholeEuros: Bool = false, locale: Locale = .current) -> String {
        let text = Self.magnitude(cents, wholeEuros: wholeEuros)
            .formatted(Decimal.FormatStyle.Currency(code: "EUR", locale: locale)
                .presentation(.fullName)
                .precision(.fractionLength(wholeEuros ? 0 : 2)))
        return cents < 0 ? String(localized: "minus \(text)") : text
    }

    /// A typed amount shown in a field again: "1234,56", with the decimal separator of the locale and no grouping and no sign
    /// of the currency, so `MoneyEntry` reads it back unchanged.
    static func fieldText(_ cents: Int, locale: Locale = .current) -> String {
        let text = Self.magnitude(cents, wholeEuros: false)
            .formatted(Decimal.FormatStyle(locale: locale).grouping(.never).precision(.fractionLength(2)))
        return cents < 0 ? "\u{2212}" + text : text
    }

    private static func magnitude(_ cents: Int, wholeEuros: Bool) -> Decimal {
        let euros = Decimal(cents.magnitude) / 100
        return wholeEuros ? Money.rounded(euros, scale: 0) : euros
    }

    // MARK: Accounts

    /// Name the classification independently of the date so the history can show each date only once.
    static func accountStatus(kind: FinanceAccountKind, countsAsLiquid: Bool) -> String? {
        if kind == .liability { return String(localized: "Schulden") }
        if !countsAsLiquid { return String(localized: "nicht liquide") }
        return nil
    }

    /// The second line of an account row: "nicht liquide · Stand vom 1. Dez.", "Schulden · Stand vom 2. Dez." or "Noch kein Stand".
    /// The words stand in the text, so nothing depends on a colour or a sign.
    static func accountDetail(kind: FinanceAccountKind, countsAsLiquid: Bool, balanceDay: PlanDay?, calendar: Calendar,
                              locale: Locale = .current) -> String {
        var parts: [String] = []
        if let status = accountStatus(kind: kind, countsAsLiquid: countsAsLiquid) { parts.append(status) }
        if let balanceDay {
            parts.append(String(localized: "Stand vom \(shortDate(balanceDay, calendar: calendar, locale: locale))"))
        } else {
            parts.append(String(localized: "Noch kein Stand"))
        }
        return parts.joined(separator: " · ")
    }

    /// What VoiceOver reads for an account row: "Girokonto, 2.340,18 Euro, Stand vom 10. Dezember"; a liability is read with the word
    /// "Schulden" and "minus".
    static func accountSpoken(name: String, kind: FinanceAccountKind, balance: Int?, balanceDay: PlanDay?, calendar: Calendar,
                              locale: Locale = .current) -> String {
        var parts = [name]
        if kind == .liability { parts.append(String(localized: "Schulden")) }
        if let balance { parts.append(spokenAmount(balance, locale: locale)) }
        if let balanceDay {
            parts.append(String(localized: "Stand vom \(longDate(balanceDay, calendar: calendar, locale: locale))"))
        } else {
            parts.append(String(localized: "Noch kein Stand"))
        }
        return parts.joined(separator: ", ")
    }

    /// The name of an account kind, for the menu and the row.
    static func kindName(_ kind: FinanceAccountKind) -> String {
        switch kind {
        case .checking: String(localized: "Girokonto")
        case .savings: String(localized: "Tagesgeld oder Sparen")
        case .cash: String(localized: "Bargeld")
        case .securities: String(localized: "Depot")
        case .liability: String(localized: "Schulden")
        case .other: String(localized: "Sonstiges")
        }
    }
}
