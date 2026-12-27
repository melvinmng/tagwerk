import Foundation
import TagwerkCore

/// What a task row says about its waiting mark: the line under the title and the text a screen reader speaks.
struct WaitingBadge: Hashable {
    /// "Anna Weber · Nachfassen heute", "wartet auf Kanzlei Brandt".
    var text: String
    /// The same for a screen reader: "wartet auf Anna Weber, nachfassen Mittwoch, 16. Dezember".
    var spoken: String
    /// The follow-up day is reached: the badge is drawn in the warning tone, always together with the symbol and the words.
    var isDue: Bool
}

/// The texts of the waiting marks. Pure functions of the mark, the day and the calendar, so every surface says the same.
enum WaitingText {
    static func openDependency(for source: TaskSource) -> String {
        source == .jira ? String(localized: "Offene Jira-Abhängigkeit") : String(localized: "Offene GitHub-Abhängigkeit")
    }

    // MARK: Spans of time

    /// "seit heute", "seit gestern", "seit 5 Tagen", "seit 3 Wochen" (whole weeks from 14 days on, rounded down).
    static func since(days: Int) -> String {
        switch days {
        case ..<1: String(localized: "seit heute")
        case 1: String(localized: "seit gestern")
        case 2..<14: String(localized: "seit \(days) Tagen")
        default: String(localized: "seit \(days / 7) Wochen")
        }
    }

    /// "Mi., 16. Dez." (weekday, day, month) in the language of `locale`.
    static func dayText(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        day.startDate(in: calendar).formatted(
            Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated))
    }

    /// "Mittwoch, 16. Dezember" for a screen reader.
    static func spokenDay(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        day.startDate(in: calendar).formatted(
            Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).day().month(.wide))
    }

    /// "Nachfassen heute" on the day itself, "Nachfassen seit Fr." up to six days later, then "Nachfassen seit 03.12.".
    static func followUpDueText(followUp: PlanDay, today: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        let late = followUp.days(to: today, calendar: calendar)
        guard late > 0 else { return String(localized: "Nachfassen heute") }
        let day = late <= 6
            ? DateText.shortWeekday(followUp, calendar: calendar, locale: locale)
            : DateText.numericDay(followUp, calendar: calendar, locale: locale)
        return String(localized: "Nachfassen seit \(day)")
    }

    // MARK: Row badge

    static func waitingLabel(person: String) -> String {
        person.isEmpty ? String(localized: "wartet") : String(localized: "wartet auf \(person)")
    }

    static func followUpLabel(person: String, when: String) -> String {
        person.isEmpty ? when : "\(person) · \(when)"
    }

    /// The badge of a task with a mark; `nil` without one. `due` is the task's own due date.
    static func badge(info: WaitingInfo?, state: WaitingState, due: DueDate?, today: PlanDay, calendar: Calendar,
                      locale: Locale = .current) -> WaitingBadge? {
        guard let info, state != .none else { return nil }
        let person = info.personName.trimmingCharacters(in: .whitespacesAndNewlines)
        let waitsFor = waitingLabel(person: person)
        switch state {
        case .none:
            return nil
        case .dueReached:
            return WaitingBadge(text: waitsFor, spoken: waitsFor, isDue: false)
        case .followUpDue:
            let when: String
            let spokenWhen: String
            if let followUp = info.followUp {
                when = followUpDueText(followUp: followUp, today: today, calendar: calendar, locale: locale)
                let late = followUp.days(to: today, calendar: calendar)
                spokenWhen = late > 0
                    ? String(localized: "nachfassen seit \(spokenDay(followUp, calendar: calendar, locale: locale))")
                    : String(localized: "nachfassen heute")
            } else {
                when = String(localized: "Nachfassen heute")
                spokenWhen = String(localized: "nachfassen heute")
            }
            let text = followUpLabel(person: person, when: when)
            return WaitingBadge(text: text, spoken: "\(waitsFor), \(spokenWhen)", isDue: true)
        case .dormant:
            var parts = [person.isEmpty ? String(localized: "ohne Person") : person]
            let spokenWhen: String
            if let followUp = info.followUp {
                let day = dayText(followUp, calendar: calendar, locale: locale)
                parts.append(String(localized: "Nachfassen \(day)"))
                parts.append(since(days: WaitingRule.waitedDays(since: info.since, today: today, calendar: calendar)))
                spokenWhen = String(localized: "nachfassen \(spokenDay(followUp, calendar: calendar, locale: locale))")
            } else {
                parts.append(String(localized: "ohne Nachfassdatum"))
                if let due {
                    let day = dayText(PlanDay(due), calendar: calendar, locale: locale)
                    parts.append(String(localized: "fällig \(day)"))
                } else {
                    parts.append(since(days: WaitingRule.waitedDays(since: info.since, today: today, calendar: calendar)))
                }
                spokenWhen = String(localized: "ohne Nachfassdatum")
            }
            return WaitingBadge(text: parts.joined(separator: " · "), spoken: "\(waitsFor), \(spokenWhen)", isDue: false)
        }
    }

    // MARK: Section head

    /// The value a screen reader hears at the head of "Warte auf".
    static func headerValue(expanded: Bool) -> String {
        expanded ? String(localized: "aufgeklappt") : String(localized: "eingeklappt")
    }

    /// "Warte auf, 4 Aufgaben" / "Warte auf, 1 Aufgabe".
    static func headerLabel(count: Int) -> String {
        count == 1 ? String(localized: "Warte auf, 1 Aufgabe") : String(localized: "Warte auf, \(count) Aufgaben")
    }

    // MARK: Hint rows of marks whose task is gone

    /// The sentence of a hint row: why the task is no longer in the lists.
    static func detachedReason(_ mark: WaitingMarkValue) -> String {
        switch mark.detachedReason {
        case .handedOver?:
            return mark.detachedDetail.isEmpty
                ? String(localized: "Vergeben · nicht mehr in deinen Listen.")
                : String(localized: "Vergeben an \(mark.detachedDetail) · nicht mehr in deinen Listen.")
        case .noProject?:
            if mark.taskID?.source == .jira { return String(localized: "Nicht mehr in deiner Jira-Auswahl.") }
            return String(localized: "In keinem Projekt mehr.")
        case .doneInSelection?:
            return String(localized: "In der Auswahl erledigt.")
        case nil:
            switch mark.taskID?.source {
            case .reminders?: return String(localized: "Nicht mehr in Erinnerungen: dort erledigt oder gelöscht.")
            case .jira?: return String(localized: "Nicht mehr in deiner Jira-Auswahl.")
            case .github?: return String(localized: "Nicht mehr in deinen GitHub-Listen.")
            default: return String(localized: "Nicht mehr in deinen Listen.")
            }
        }
    }

    /// The line under the sentence: the person and the follow-up day ("Nachfassen war Mi., 16. Dez." once it has passed).
    static func detachedBadge(_ mark: WaitingMarkValue, today: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        var parts: [String] = []
        if !mark.personName.isEmpty { parts.append(mark.personName) }
        if let followUp = mark.followUp {
            let day = dayText(followUp, calendar: calendar, locale: locale)
            parts.append(followUp <= today ? String(localized: "Nachfassen war \(day)") : String(localized: "Nachfassen \(day)"))
        } else {
            parts.append(String(localized: "ohne Nachfassdatum"))
        }
        return parts.joined(separator: " · ")
    }

    /// What the row says as a whole for a screen reader.
    static func detachedSpoken(_ mark: WaitingMarkValue, today: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        "\(mark.title), \(detachedReason(mark)) \(detachedBadge(mark, today: today, calendar: calendar, locale: locale))"
    }
}
