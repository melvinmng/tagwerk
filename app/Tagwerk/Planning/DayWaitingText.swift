import Foundation
import TagwerkCore

/// Texts of the day page for tasks with a waiting mark: the section "Nachfassen", the badge in "Heute offen" and "Überfällig", and the
/// line "n wartende Aufgaben ruhen". The person and the note come from the local store only; nothing here goes to a server.
enum DayWaitingText {
    /// The header of the section on today's page.
    static var followUpTitle: String { String(localized: "Nachfassen") }

    /// The footer of the section: due follow-ups are not part of the load until the user plans them.
    static var followUpFooter: String { String(localized: "Zählt erst zur Auslastung, wenn du es einplanst.") }

    /// "Anna Weber · Nachfassen heute", "@jonas-k · Nachfassen seit Fr."; without a person only "Nachfassen heute".
    static func followUpLine(_ info: WaitingInfo, today: PlanDay, calendar: Calendar) -> String {
        let when = followUpWhen(info.followUp, today: today, calendar: calendar)
        let person = info.personName.trimmingCharacters(in: .whitespacesAndNewlines)
        return person.isEmpty ? when : "\(person) · \(when)"
    }

    /// "Nachfassen heute", or "Nachfassen seit Fr." up to six days back and "Nachfassen seit 9. Dez." before.
    static func followUpWhen(_ day: PlanDay?, today: PlanDay, calendar: Calendar) -> String {
        guard let day, day < today else { return String(localized: "Nachfassen heute") }
        let name = day.days(to: today, calendar: calendar) <= 6
            ? DateText.shortWeekday(day, calendar: calendar)
            : dayAndMonth(day, calendar: calendar)
        return String(localized: "Nachfassen seit \(name)")
    }

    /// What follows the usual line of a waiting task in "Heute offen" and "Überfällig": the follow-up line when the follow-up is due
    /// (the task comes back with its own due day as well), "wartet auf Kanzlei Brandt" or "wartet" when only its own due day is reached.
    static func rowNote(state: WaitingState, info: WaitingInfo?, today: PlanDay, calendar: Calendar) -> String? {
        guard let info else { return nil }
        switch state {
        case .none: return nil
        case .followUpDue: return followUpLine(info, today: today, calendar: calendar)
        case .dueReached, .dormant: return waitingBadge(info)
        }
    }

    /// "wartet auf Kanzlei Brandt", or "wartet" when nobody is named.
    static func waitingBadge(_ info: WaitingInfo) -> String {
        let person = info.personName.trimmingCharacters(in: .whitespacesAndNewlines)
        return person.isEmpty ? String(localized: "wartet") : String(localized: "wartet auf \(person)")
    }

    /// The line at the end of the day page: "4 wartende Aufgaben ruhen" / "1 wartende Aufgabe ruht".
    static func hintTitle(count: Int) -> String {
        count == 1 ? String(localized: "1 wartende Aufgabe ruht") : String(localized: "\(count) wartende Aufgaben ruhen")
    }

    /// Its second line: "nächste Wiedervorlage Mi., 16. Dez."; `nil` when no resting task has a follow-up day.
    static func hintNextFollowUp(_ day: PlanDay?, calendar: Calendar) -> String? {
        guard let day else { return nil }
        let date = weekdayAndDate(day, calendar: calendar)
        return String(localized: "nächste Wiedervorlage \(date)")
    }

    /// The summary of the closed panel "Ohne Uhrzeit" of the grid: "2 nachfassen".
    static func panelSummary(count: Int) -> String {
        String(localized: "\(count) nachfassen")
    }

    /// "Mi., 16. Dez."
    static func weekdayAndDate(_ day: PlanDay, calendar: Calendar) -> String {
        day.startDate(in: calendar)
            .formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated))
    }

    /// "9. Dez."
    private static func dayAndMonth(_ day: PlanDay, calendar: Calendar) -> String {
        day.startDate(in: calendar)
            .formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).day().month(.abbreviated))
    }
}
