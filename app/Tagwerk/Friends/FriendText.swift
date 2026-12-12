import Foundation
import TagwerkCore

/// The texts of the friends that are computed from data: the circle, the birthday, the summary of an import. Pure functions, so the
/// wording is covered by unit tests (`FriendTextTests`).
enum FriendText {
    static func circleName(_ circle: FriendCircle) -> String {
        switch circle {
        case .close: String(localized: "Enge Freunde")
        case .friends: String(localized: "Freunde")
        case .acquaintances: String(localized: "Bekannte")
        }
    }

    /// "4. März": day and month of a birthday, in the language of `locale`.
    static func birthdayText(_ birthday: FriendBirthday, locale: Locale) -> String {
        // A leap year, so that the 29th of February is a real date.
        guard let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2000, month: birthday.month, day: birthday.day)) else {
            return ""
        }
        return date.formatted(Date.FormatStyle.dateTime.day().month(.wide).locale(locale))
    }

    /// "Geburtstag 4. März" for the sheet that takes people over.
    static func birthdayLine(_ birthday: FriendBirthday, locale: Locale) -> String {
        String(localized: "Geburtstag \(birthdayText(birthday, locale: locale))")
    }

    /// Up to two letters for the picture of a person without a photo: the first letters of the first and the last word of the name.
    static func initials(of name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
        guard let first = words.first else { return "" }
        let letters = words.count > 1 ? [first, words[words.count - 1]] : [first]
        return letters.compactMap { $0.first.map { String($0).uppercased() } }.joined()
    }

    /// What a take-over did, e.g. "2 übernommen, 1 aktualisiert".
    static func importSummary(_ report: FriendImportReport) -> String {
        var parts: [String] = []
        if report.added > 0 { parts.append(String(localized: "\(report.added) übernommen")) }
        if report.updated > 0 { parts.append(String(localized: "\(report.updated) aktualisiert")) }
        if report.skipped > 0 { parts.append(String(localized: "\(report.skipped) ohne Namen übersprungen")) }
        return parts.isEmpty ? String(localized: "Nichts übernommen") : parts.joined(separator: ", ")
    }

    /// The note under the list of the sheet when contacts without any name were chosen.
    static func withoutNameNote(count: Int) -> String {
        count == 1 ? String(localized: "1 Kontakt ohne Namen wird übersprungen.")
            : String(localized: "\(count) Kontakte ohne Namen werden übersprungen.")
    }

    /// The title of the sheet that takes people over.
    static func importTitle(count: Int) -> String {
        count == 1 ? String(localized: "1 Person übernehmen") : String(localized: "\(count) Personen übernehmen")
    }
}
