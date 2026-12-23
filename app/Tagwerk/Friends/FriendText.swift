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

    /// "März": the name of month 1...12 in the language of `locale`, standing alone (the picker of the birthday).
    static func monthName(_ month: Int, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let names = calendar.standaloneMonthSymbols
        return names.indices.contains(month - 1) ? names[month - 1] : ""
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

    // MARK: Lamp

    /// The text of the mark of a level: it always accompanies the form, so the lamp is never only a colour.
    static func levelName(_ level: FriendLampLevel) -> String {
        switch level {
        case .green: String(localized: "Alles gut")
        case .yellow: String(localized: "Bald melden")
        case .red: String(localized: "Melde dich")
        case .open: String(localized: "Noch offen")
        case .paused: String(localized: "Pausiert")
        }
    }

    /// What is left of the rest of a person who is yellow ("noch 4 Tage") or what is overdue of a red one ("seit 7 Tagen dran");
    /// `nil` for the other levels.
    static func restText(_ status: FriendLampStatus) -> String? {
        // A person who was sent away with "Später" shows the day instead ("Später bis …"); counting down to it would say it twice.
        guard let daysLeft = status.daysLeft, !status.isSnoozed else { return nil }
        switch status.level {
        case .yellow:
            return daysLeft == 1 ? String(localized: "noch 1 Tag") : String(localized: "noch \(daysLeft) Tage")
        case .red:
            let overdue = -daysLeft
            if overdue <= 0 { return String(localized: "heute dran") }
            return overdue == 1 ? String(localized: "seit 1 Tag dran") : String(localized: "seit \(overdue) Tagen dran")
        case .green, .open, .paused:
            return nil
        }
    }

    /// "Zuletzt gesehen vor 6 Wochen": the latest meeting, in the unit that fits its age.
    static func lastSeenText(_ lastMet: PlanDay, today: PlanDay, calendar: Calendar) -> String {
        let days = max(0, lastMet.days(to: today, calendar: calendar))
        switch days {
        case 0: return String(localized: "Zuletzt gesehen heute")
        case 1: return String(localized: "Zuletzt gesehen gestern")
        case 2..<14: return String(localized: "Zuletzt gesehen vor \(days) Tagen")
        case 14..<60: return String(localized: "Zuletzt gesehen vor \(days / 7) Wochen")
        case 60..<365: return String(localized: "Zuletzt gesehen vor \(days / 30) Monaten")
        default:
            let years = days / 365
            return years == 1 ? String(localized: "Zuletzt gesehen vor 1 Jahr") : String(localized: "Zuletzt gesehen vor \(years) Jahren")
        }
    }

    /// "Telefoniert am Di.": the contact that decides the lamp when it is not a meeting. A meeting needs no such text; the line
    /// says when it was.
    static func contactText(_ contact: FriendContact, today: PlanDay, calendar: Calendar, locale: Locale) -> String {
        let ago = max(0, contact.day.days(to: today, calendar: calendar))
        let called = contact.kind == .called
        if ago == 0 { return called ? String(localized: "Heute telefoniert") : String(localized: "Heute geschrieben") }
        if ago == 1 { return called ? String(localized: "Gestern telefoniert") : String(localized: "Gestern geschrieben") }
        // The weekday names a day of this week; an older one needs the date.
        let style = ago < 7 ? Date.FormatStyle.dateTime.weekday(.abbreviated) : Date.FormatStyle.dateTime.day().month(.abbreviated)
        let day = formatted(contact.day, style: style, calendar: calendar, locale: locale)
        return called ? String(localized: "Telefoniert am \(day)") : String(localized: "Geschrieben am \(day)")
    }

    /// The second line without the rest: "Telefoniert am Di. · Zuletzt gesehen vor 6 Wochen", or "Noch kein Datum" without any entry.
    static func historyText(_ status: FriendLampStatus, today: PlanDay, calendar: Calendar, locale: Locale) -> String {
        var parts: [String] = []
        if let deciding = status.deciding, deciding.kind != .met {
            parts.append(contactText(deciding, today: today, calendar: calendar, locale: locale))
        }
        if let lastMet = status.lastMet { parts.append(lastSeenText(lastMet, today: today, calendar: calendar)) }
        if status.isSnoozed, let until = status.dueDay { parts.append(snoozeText(until: until, calendar: calendar, locale: locale)) }
        return parts.isEmpty ? String(localized: "Noch kein Datum") : parts.joined(separator: " · ")
    }

    /// "Später bis Mi., 16. Dez.": the day a person who was sent away with "Später" is due again. The weekday alone would be
    /// ambiguous, since the snooze lasts exactly one week.
    static func snoozeText(until day: PlanDay, calendar: Calendar, locale: Locale) -> String {
        let text = formatted(day, style: Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated), calendar: calendar,
                             locale: locale)
        return String(localized: "Später bis \(text)")
    }

    /// "Geburtstag heute", "Geburtstag morgen" or "Geburtstag am Di., 15. Dez.": the birthday that falls into the next days.
    static func upcomingBirthdayText(daysAway: Int, today: PlanDay, calendar: Calendar, locale: Locale) -> String {
        switch daysAway {
        case ..<1: return String(localized: "Geburtstag heute")
        case 1: return String(localized: "Geburtstag morgen")
        default:
            let day = formatted(today.adding(days: daysAway, calendar: calendar),
                                style: Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated), calendar: calendar,
                                locale: locale)
            return String(localized: "Geburtstag am \(day)")
        }
    }

    /// The whole second line of a row: the history, then the rest ("Zuletzt gesehen vor 6 Wochen · seit 7 Tagen dran").
    static func detailLine(_ status: FriendLampStatus, today: PlanDay, calendar: Calendar, locale: Locale) -> String {
        ([historyText(status, today: today, calendar: calendar, locale: locale)] + [restText(status)].compactMap { $0 })
            .joined(separator: " · ")
    }

    /// What VoiceOver reads for a row: "Jonas Weber, Melde dich, seit 7 Tagen dran".
    static func rowLabel(name: String, status: FriendLampStatus) -> String {
        ([name, levelName(status.level)] + [restText(status)].compactMap { $0 }).joined(separator: ", ")
    }

    // MARK: Entries

    static func kindName(_ kind: FriendContactKind) -> String {
        switch kind {
        case .met: String(localized: "Getroffen")
        case .called: String(localized: "Telefoniert")
        case .wrote: String(localized: "Geschrieben")
        }
    }

    /// The choices of "Wann" that name the day: today, yesterday, the day before yesterday.
    static func dayChoiceName(daysAgo: Int) -> String {
        switch daysAgo {
        case 0: String(localized: "Heute")
        case 1: String(localized: "Gestern")
        default: String(localized: "Vorgestern")
        }
    }

    /// "Mo., 14. Dez.", with the year for a day of another year: the day of an entry of the history.
    static func entryDayText(_ day: PlanDay, today: PlanDay, calendar: Calendar, locale: Locale) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated)
        if day.year != today.year { style = style.year() }
        return formatted(day, style: style, calendar: calendar, locale: locale)
    }

    /// "Alle 7 Einträge": opens the whole history.
    static func showAllEntries(count: Int) -> String { String(localized: "Alle \(count) Einträge") }

    static func deleteTitle(name: String) -> String { String(localized: "\(name) löschen?") }

    // MARK: Person

    /// "alle 2 Wochen", "jede Woche", "alle 10 Tage", "jeden Tag": the rhythm of a person in words.
    static func intervalText(days: Int) -> String {
        let days = FriendRhythm.clamped(days)
        if days == 1 { return String(localized: "jeden Tag") }
        if days % 7 == 0 {
            let weeks = days / 7
            return weeks == 1 ? String(localized: "jede Woche") : String(localized: "alle \(weeks) Wochen")
        }
        return String(localized: "alle \(days) Tage")
    }

    /// "Enge Freunde · alle 2 Wochen".
    static func circleLine(_ circle: FriendCircle, rhythmDays: Int) -> String {
        "\(circleName(circle)) · \(intervalText(days: rhythmDays))"
    }

    /// "Wieder dran ab Mi., 16. Dez.": the footer of the sheet that writes an entry.
    static func dueAgainText(_ day: PlanDay, calendar: Calendar, locale: Locale) -> String {
        let text = formatted(day, style: Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated), calendar: calendar,
                             locale: locale)
        return String(localized: "Wieder dran ab \(text)")
    }

    // MARK: Task and prompt (morning start)

    /// "Bei David melden": the title of the task that "Als Aufgabe übernehmen" creates. Only the first name, so the title stays short.
    static func taskTitle(firstName: String) -> String { String(localized: "Bei \(firstName) melden") }

    /// The footer of the section in the morning start: what the button does, and for the case the AI planning is on.
    static func morningFootnote(taskTitle: String) -> String {
        String(localized: "Legt „\(taskTitle)“ für heute in deine Aufgaben. Ist die KI-Planung an, wird die Aufgabe wie jede andere mitgeplant.")
    }

    /// "3 weitere warten in „Freunde“.": the red people who are not the one suggested; `nil` when nobody else is waiting.
    static func othersWaitingText(count: Int) -> String? {
        switch count {
        case ..<1: nil
        case 1: String(localized: "1 weitere Person wartet in „Freunde“.")
        default: String(localized: "\(count) weitere warten in „Freunde“.")
        }
    }

    /// What the section says after the task was created.
    static func adoptedText(taskTitle: String) -> String { String(localized: "Aufgabe „\(taskTitle)“ angelegt.") }

    /// The question above the sheet that opens after the task of a friend was ticked off.
    static func promptTitle(firstName: String) -> String { String(localized: "Kontakt mit \(firstName) festhalten?") }

    // MARK: Entry row of "Aufgaben"

    /// The subtitle of the row "Freunde": who to get in touch with, who is next, or that all is well.
    static func entrySubtitle(hasFriends: Bool, redNames: [String], yellowNames: [String]) -> String {
        guard hasFriends else { return String(localized: "Freunde hinzufügen") }
        if let first = redNames.first {
            switch redNames.count {
            case 1: return String(localized: "\(first) melden")
            case 2: return String(localized: "\(first) und \(redNames[1]) melden")
            default: return String(localized: "\(first), \(redNames[1]) und \(redNames.count - 2) weitere melden")
            }
        }
        if let first = yellowNames.first {
            return yellowNames.count == 1 ? String(localized: "Bald: \(first)")
                : String(localized: "Bald: \(first) und \(yellowNames.count - 1) weitere")
        }
        return String(localized: "Alles gut")
    }

    /// The number at the right of the row: everybody who is red; nothing when nobody is.
    static func entryCount(redCount: Int) -> String? {
        redCount > 0 ? "\(redCount)" : nil
    }

    /// Distinguish the number waiting from the total number of friends on the plugin tile.
    static func waitingText(count: Int) -> String? {
        guard count > 0 else { return nil }
        return count == 1 ? String(localized: "1 wartet") : String(localized: "\(count) warten")
    }

    /// What VoiceOver adds to the subtitle of the row: "4 Personen warten".
    static func entryCountSpoken(redCount: Int) -> String? {
        switch redCount {
        case ..<1: nil
        case 1: String(localized: "1 Person wartet")
        default: String(localized: "\(redCount) Personen warten")
        }
    }

    private static func formatted(_ day: PlanDay, style: Date.FormatStyle, calendar: Calendar, locale: Locale) -> String {
        var style = style.locale(locale)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return day.startDate(in: calendar).formatted(style)
    }
}
