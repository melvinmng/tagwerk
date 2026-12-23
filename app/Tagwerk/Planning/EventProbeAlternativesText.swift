import Foundation
import TagwerkCore

/// Texts of the alternatives of the event probe (design 8, mockups TP1, TP2a, TP3b). The strand of the sheet keeps the texts of
/// its own states in `EventProbeText`; the two are merged when the alternatives are built into the sheet.
struct EventProbeAlternativesText {
    let calendar: Calendar
    var locale: Locale = .autoupdatingCurrent

    // MARK: Section

    /// "Alternativen · 2".
    func sectionTitle(count: Int) -> String {
        String(localized: "Alternativen · \(count)")
    }

    /// "Fr., 18. Dez. · 13:30–14:30".
    func when(_ alternative: ProbeAlternative) -> String {
        when(start: alternative.start, end: alternative.end)
    }

    func when(start: Date, end: Date) -> String {
        "\(dayText(start)) · \(clock(start))–\(clock(end))"
    }

    /// "Gleiche Uhrzeit am Montag · keine Folgen", "Nächster freier Platz am selben Tag · nach „Abgabe“ · weniger Folgen".
    /// An alternative that starts after a deadline the draft puts at risk says so.
    func reason(_ alternative: ProbeAlternative, original: ProbeImpact) -> String {
        var parts = [rule(alternative)]
        if let deadline = deadlineBefore(alternative, original: original) {
            parts.append(String(localized: "nach „\(deadline.title)“"))
        }
        parts.append(alternative.impact.hasConsequences ? String(localized: "weniger Folgen") : String(localized: "keine Folgen"))
        return parts.joined(separator: " · ")
    }

    /// The rule that found the place.
    func rule(_ alternative: ProbeAlternative) -> String {
        switch alternative.candidate.rule {
        case .sameTimeOtherDay:
            var style = Date.FormatStyle().weekday(.wide)
            style.timeZone = calendar.timeZone
            style.locale = locale
            return String(localized: "Gleiche Uhrzeit am \(alternative.start.formatted(style))")
        case .sameDayNearest:
            return String(localized: "Nächster freier Platz am selben Tag")
        case .nextFreeSlot:
            return String(localized: "Nächster freier Platz")
        }
    }

    /// The deadline of the original draft that ends before the alternative starts, the latest one.
    private func deadlineBefore(_ alternative: ProbeAlternative, original: ProbeImpact) -> ImportantDeadline? {
        original.deadlineRisks.map(\.deadline)
            .filter { deadline in
                if let time = deadline.time { return time <= alternative.start }
                return deadline.day < alternative.candidate.day
            }
            .max { ($0.time ?? $0.day.startDate(in: calendar)) < ($1.time ?? $1.day.startDate(in: calendar)) }
    }

    /// "In den nächsten 7 Tagen ist sonst keine Strecke von 1 h 40 frei, die keine Frist gefährdet."
    func onlyOne(neededMinutes: Int, days: Int, isExtended: Bool = false) -> String {
        let duration = CapacityText.duration(neededMinutes)
        if isExtended {
            return String(localized: "Im Suchzeitraum von \(days) Tagen ist sonst keine Strecke von \(duration) frei, die keine Frist gefährdet.")
        }
        switch days {
        case 0:
            return String(localized: "Am Tag des Entwurfs ist sonst keine Strecke von \(duration) frei, die keine Frist gefährdet.")
        case 1:
            return String(localized: "Bis zum nächsten Tag ist sonst keine Strecke von \(duration) frei, die keine Frist gefährdet.")
        default:
            return String(localized: "In den nächsten \(days) Tagen ist sonst keine Strecke von \(duration) frei, die keine Frist gefährdet.")
        }
    }

    /// "Setzt den Entwurf auf diese Zeit. Trägt nichts ein." (hint of the button).
    var chooseHint: String {
        String(localized: "Setzt den Entwurf auf diese Zeit. Trägt nichts ein.")
    }

    var chooseButton: String { String(localized: "Diese Zeit probieren") }
    var compareButton: String { String(localized: "Vergleichen") }
    var compareTitle: String { String(localized: "Alternativen") }
    var closeButton: String { String(localized: "Fertig") }
    var draftTitle: String { String(localized: "Dein Entwurf") }
    var footnoteNothingIsWritten: String { String(localized: "Eine Alternative ändert nur den Entwurf. Eingetragen wird nichts.") }
    var searching: String { String(localized: "Suche nach Alternativen …") }

    // MARK: Compare sheet

    /// "Zwei Zeitpunkte mit weniger Folgen" / "Ein Zeitpunkt mit weniger Folgen".
    func compareHeadline(count: Int) -> String {
        count == 1 ? String(localized: "Ein Zeitpunkt mit weniger Folgen") : String(localized: "Zwei Zeitpunkte mit weniger Folgen")
    }

    /// The consequence lines of one impact in the compare sheet; "Keine Folgen" for an impact without any.
    func consequenceLines(_ impact: ProbeImpact) -> [String] {
        var lines: [String] = []
        let risks = impact.deadlineRisks.count
        if risks > 0 {
            lines.append(risks == 1 ? String(localized: "1 Frist gefährdet") : String(localized: "\(risks) Fristen gefährdet"))
        }
        let blocks = impact.days.reduce(0) { $0 + $1.displacedBlocks.count }
        if blocks > 0 {
            lines.append(blocks == 1 ? String(localized: "1 Block verdrängt") : String(localized: "\(blocks) Blöcke verdrängt"))
        }
        let overlaps = impact.days.reduce(0) { $0 + $1.overlappedEvents.count }
        if overlaps > 0 {
            lines.append(overlaps == 1 ? String(localized: "1 Termin überschneidet sich") : String(localized: "\(overlaps) Termine überschneiden sich"))
        }
        let overflow = impact.score.addedOverflowMinutes
        if overflow > 0 {
            lines.append(String(localized: "\(CapacityText.duration(overflow)) zu viel ohne Uhrzeit"))
        }
        return lines.isEmpty ? [String(localized: "✓ Keine Folgen")] : lines
    }

    /// "Frei an dem Tag 4 h 35 → 3 h 45" for the day of the draft; `nil` when the day is not in the impact.
    func freeTimeChange(_ impact: ProbeImpact, on day: PlanDay) -> String? {
        guard let entry = impact.days.first(where: { $0.day == day }) else { return nil }
        // A time can wrap onto the next line, but its hour or minute unit must follow the number.
        func duration(_ minutes: Int) -> String {
            CapacityText.duration(max(0, minutes)).replacingOccurrences(of: " ", with: "\u{00a0}")
        }
        let before = duration(entry.before.freeMinutes)
        let after = duration(entry.after.freeMinutes)
        return String(localized: "Frei an dem Tag \(before) → \(after)")
    }

    /// "Fahrzeit 13:10 los · 14:50 zurück".
    func travelLine(leave: Date, back: Date) -> String {
        String(localized: "Fahrzeit \(clock(leave)) los · \(clock(back)) zurück")
    }

    // MARK: No alternative

    var noneTitle: String { String(localized: "Keine Alternative gefunden") }

    /// "In den nächsten 7 Tagen ist keine Strecke von 8 h frei, die keine Frist gefährdet."
    func noneDetail(neededMinutes: Int, days: Int, isExtended: Bool = false) -> String {
        let duration = CapacityText.duration(neededMinutes)
        if isExtended {
            return String(localized: "Im Suchzeitraum von \(days) Tagen ist keine Strecke von \(duration) frei, die keine Frist gefährdet.")
        }
        switch days {
        case 0:
            return String(localized: "Am Tag des Entwurfs ist keine Strecke von \(duration) frei, die keine Frist gefährdet.")
        case 1:
            return String(localized: "Bis zum nächsten Tag ist keine Strecke von \(duration) frei, die keine Frist gefährdet.")
        default:
            return String(localized: "In den nächsten \(days) Tagen ist keine Strecke von \(duration) frei, die keine Frist gefährdet.")
        }
    }

    /// "Suche auf 14 Tage erweitern".
    func extend(toDays days: Int) -> String {
        String(localized: "Suche auf \(days) Tage erweitern")
    }

    var changeInput: String { String(localized: "Dauer oder Fahrzeit ändern") }

    // MARK: Rejected

    /// "Geprüft und verworfen: Do., 17. Dez., 10:30. Die Frist „Abgabe“ bliebe gefährdet (55 min fehlen)."
    /// Several places are joined with "; " and the sentence says that a deadline would stay at risk in each. `nil` without any.
    func rejectedFootnote(_ rejected: [ProbeAlternative]) -> String? {
        guard !rejected.isEmpty else { return nil }
        let places = rejected.map { "\(dayText($0.start)), \(clock($0.start))" }.joined(separator: "; ")
        if rejected.count == 1, let risk = rejected[0].impact.deadlineRisks.first {
            let reason: String
            if let missing = missingMinutes(risk) {
                reason = String(localized: "Die Frist „\(risk.deadline.title)“ bliebe gefährdet (\(CapacityText.duration(missing)) fehlen).")
            } else {
                reason = String(localized: "Die Frist „\(risk.deadline.title)“ bliebe gefährdet.")
            }
            return String(localized: "Geprüft und verworfen: \(places). \(reason)")
        }
        return String(localized: "Geprüft und verworfen: \(places). Eine Frist bliebe jeweils gefährdet.")
    }

    private func missingMinutes(_ risk: ProbeImpact.DeadlineRisk) -> Int? {
        for reason in risk.reasons {
            if case .notEnoughTime(let minutes) = reason { return minutes }
        }
        return nil
    }

    // MARK: Accessibility

    /// "Fr., 18. Dez. · 13:30–14:30, Gleiche Uhrzeit am Freitag · keine Folgen".
    func accessibilityLabel(_ alternative: ProbeAlternative, original: ProbeImpact) -> String {
        "\(when(alternative)), \(reason(alternative, original: original))"
    }

    // MARK: Formats

    /// "Fr., 18. Dez.".
    private func dayText(_ date: Date) -> String {
        var weekday = Date.FormatStyle().weekday(.abbreviated)
        var rest = Date.FormatStyle().day().month(.abbreviated)
        weekday.timeZone = calendar.timeZone
        weekday.locale = locale
        rest.timeZone = calendar.timeZone
        rest.locale = locale
        var weekdayText = date.formatted(weekday)
        // The standalone German abbreviation may omit the period depending on the OS locale data.
        if locale.language.languageCode?.identifier == "de", !weekdayText.hasSuffix(".") {
            weekdayText += "."
        }
        return "\(weekdayText), \(date.formatted(rest))"
    }

    private func clock(_ date: Date) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = calendar.timeZone
        style.locale = locale
        return date.formatted(style)
    }
}
