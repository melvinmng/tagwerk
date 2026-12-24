import Foundation
import TagwerkCore

/// Every sentence of the event probe as a pure function of the result, so the texts can be tested without a view (design
/// section 9.4 and 10). Durations are written with `CapacityText.duration`, so the free time reads like the capacity card.
/// The counted hours and minutes of a day are `Calendar` based: a day is a `PlanDay`, a time of the day is minutes since its start.
enum EventProbeText {
    // MARK: Result sentence

    /// How many time blocks the draft displaces, over all days.
    static func displacedBlockCount(_ impact: ProbeImpact) -> Int {
        impact.days.reduce(0) { $0 + $1.displacedBlocks.count }
    }

    /// How many tasks without a time of day no longer fit in, over all days.
    static func unfittingTaskCount(_ impact: ProbeImpact) -> Int {
        impact.days.reduce(0) { $0 + $1.newlyUnfitting.count }
    }

    /// "1 Frist gefährdet · 1 Block verdrängt · 50 min weniger frei", or "Passt ohne Folgen." Lost free time alone is no
    /// consequence: a draft in a free stretch fits.
    static func summary(_ impact: ProbeImpact) -> String {
        summaryParts(impact).joined(separator: " · ")
    }

    /// Keep each consequence independent so accessibility sizes can show one fact at a time.
    static func summaryParts(_ impact: ProbeImpact) -> [String] {
        guard impact.hasConsequences else { return [String(localized: "Passt ohne Folgen.")] }
        var parts: [String] = []
        let risks = impact.deadlineRisks.count
        if risks > 0 { parts.append(risks == 1 ? String(localized: "1 Frist gefährdet") : String(localized: "\(risks) Fristen gefährdet")) }
        let blocks = displacedBlockCount(impact)
        if blocks > 0 { parts.append(blocks == 1 ? String(localized: "1 Block verdrängt") : String(localized: "\(blocks) Blöcke verdrängt")) }
        let events = impact.score.overlappedEvents
        if events > 0 { parts.append(events == 1 ? String(localized: "1 Termin überschnitten") : String(localized: "\(events) Termine überschnitten")) }
        let overflow = impact.score.addedOverflowMinutes
        if overflow > 0 { parts.append(String(localized: "\(CapacityText.duration(overflow)) zu viel ohne Uhrzeit")) }
        let lost = impact.score.lostFreeMinutes
        if lost > 0 { parts.append(String(localized: "\(CapacityText.duration(lost)) weniger frei")) }
        return parts
    }

    /// The same result as one sentence for VoiceOver and the announcement after every computation: durations in words.
    static func spokenSummary(_ impact: ProbeImpact) -> String {
        guard impact.hasConsequences else { return String(localized: "Passt ohne Folgen.") }
        var parts: [String] = []
        let risks = impact.deadlineRisks.count
        if risks > 0 { parts.append(risks == 1 ? String(localized: "1 Frist gefährdet") : String(localized: "\(risks) Fristen gefährdet")) }
        let blocks = displacedBlockCount(impact)
        if blocks > 0 { parts.append(blocks == 1 ? String(localized: "1 Zeitblock verdrängt") : String(localized: "\(blocks) Zeitblöcke verdrängt")) }
        let events = impact.score.overlappedEvents
        if events > 0 { parts.append(events == 1 ? String(localized: "1 Termin überschnitten") : String(localized: "\(events) Termine überschnitten")) }
        let overflow = impact.score.addedOverflowMinutes
        if overflow > 0 { parts.append(String(localized: "\(spoken(minutes: overflow)) zu viel ohne Uhrzeit")) }
        let lost = impact.score.lostFreeMinutes
        if lost > 0 { parts.append(String(localized: "\(spoken(minutes: lost)) weniger frei")) }
        return String(localized: "Probe gerechnet: \(parts.joined(separator: ", ")).")
    }

    /// Minutes in words: "50 Minuten", "1 Stunde 5 Minuten", "2 Stunden".
    static func spoken(minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        let hourText = hours == 1 ? String(localized: "1 Stunde") : String(localized: "\(hours) Stunden")
        let minuteText = rest == 1 ? String(localized: "1 Minute") : String(localized: "\(rest) Minuten")
        switch (hours, rest) {
        case (0, _): return minuteText
        case (_, 0): return hourText
        default: return hourText + " " + minuteText
        }
    }

    // MARK: Draft block

    /// What VoiceOver reads for the draft block of the timeline (AK29): the word "Entwurf" and "nicht im Kalender" stand in the
    /// text, not only in the colour and the dashes.
    static func draftLabel(title: String, start: Date, end: Date, calendar: Calendar, displaced: [(title: String, minutes: Int)] = [],
                           overlappedEvents: [String] = []) -> String {
        var label = String(localized: "Entwurf, \(title), \(clock(start, calendar: calendar)) bis \(clock(end, calendar: calendar)), nicht im Kalender")
        for block in displaced {
            label += ", " + String(localized: "überschneidet \(block.title) um \(spoken(minutes: block.minutes))")
        }
        for event in overlappedEvents { label += ", " + String(localized: "überschneidet \(event)") }
        return label
    }

    // MARK: Free time

    /// "4 h 35 frei von 7 h 05" for the day before and after, the same sentence as the capacity card.
    static func freeTime(_ capacity: DayCapacity) -> String { CapacityText.summary(capacity) }

    /// "davon 50 min für verdrängte Blöcke nötig"; `nil` when no block is displaced on the day.
    static func neededForDisplacedBlocks(_ day: ProbeImpact.Day) -> String? {
        let minutes = day.displacedBlocks.reduce(0) { $0 + $1.overlapMinutes }
        guard minutes > 0 else { return nil }
        return String(localized: "davon \(CapacityText.duration(minutes)) für verdrängte Blöcke nötig")
    }

    /// "Frei vorher 4 Stunden 35 Minuten von 7 Stunden 5 Minuten, nachher 3 Stunden 45 Minuten von 5 Stunden 25 Minuten."
    static func spokenFreeTime(_ day: ProbeImpact.Day) -> String {
        if day.before.isDayOff && day.after.isDayOff { return String(localized: "Kein Arbeitstag.") }
        func part(_ capacity: DayCapacity) -> String {
            if capacity.isDayOff { return String(localized: "kein Arbeitstag") }
            if capacity.isOverbooked { return String(localized: "\(spoken(minutes: -capacity.freeMinutes)) zu viel") }
            return String(localized: "\(spoken(minutes: capacity.freeMinutes)) von \(spoken(minutes: capacity.availableMinutes))")
        }
        return String(localized: "Frei vorher \(part(day.before)), nachher \(part(day.after)).")
    }

    // MARK: Deadlines

    /// The reason a deadline is at risk, as one line.
    static func reason(_ reason: ProbeImpact.DeadlineRisk.Reason) -> String {
        switch reason {
        case .collides: String(localized: "Der Entwurf überschneidet den Termin der Frist.")
        case .blockWithoutSlot: String(localized: "Ein verdrängter Block findet keinen Platz vor der Frist.")
        case .notEnoughTime(let missing): String(localized: "Zeit reicht nicht mehr: \(CapacityText.duration(missing)) fehlen")
        }
    }

    /// "Fr., 18.12., 12:00 · markiert": when the deadline is, and the mark of an event that was marked as a deadline.
    static func deadlineDetail(_ deadline: ImportantDeadline, calendar: Calendar) -> String {
        let text = DeadlineText(calendar: calendar)
        let moment = text.moment(deadline.time ?? deadline.day.startDate(in: calendar), isAllDay: deadline.time == nil)
        guard let badge = text.badge(deadline) else { return moment }
        return moment + " · " + badge
    }

    /// "Bedarf bis zur Frist 8 h 20 · frei 7 h 35 (vorher 8 h 15)"; `nil` unless the time is what is missing.
    static func neededLine(_ risk: ProbeImpact.DeadlineRisk) -> String? {
        guard risk.reasons.contains(where: { if case .notEnoughTime = $0 { true } else { false } }) else { return nil }
        return String(localized: "Bedarf bis zur Frist \(CapacityText.duration(risk.neededMinutes)) · frei \(CapacityText.duration(risk.freeMinutesAfter)) (vorher \(CapacityText.duration(risk.freeMinutesBefore)))")
    }

    /// The help under the deadlines (TP-E4a): only the sure statement is made.
    static var deadlineHelp: String {
        String(localized: "Gerechnet wird, ob der offene Aufwand in die freie Zeit bis zur Frist passt. Reicht sie, ist das noch keine Zusage.")
    }

    /// The line about the days the probe did not check: deadlines after the last computed day (case B) or before the draft
    /// (case C). `nil` when everything was checked (case A).
    static func coverageNote(_ coverage: ProbeCoverage, calendar: Calendar) -> String? {
        if let before = coverage.deadlinesUncheckedBefore {
            return String(localized: "Fristen vor dem \(shortDay(before, calendar: calendar)) nicht geprüft. Ob die Zeit bis zu späteren Fristen reicht, ist bei einem so fernen Termin nicht geprüft.")
        }
        if let after = coverage.deadlinesUncheckedAfter {
            return String(localized: "Fristen nach dem \(shortDay(after, calendar: calendar)) nicht geprüft.")
        }
        return nil
    }

    // MARK: Displaced

    /// The line under a displaced time block: where the whole block would fit, or that there is no place before the deadline.
    static func replacement(_ slot: ProbeSlot?, calendar: Calendar) -> String {
        guard let slot else { return String(localized: "Kein Platz vor der Frist.") }
        let day = weekday(slot.day, calendar: calendar)
        let from = clock(minutes: slot.range.lowerBound, on: slot.day, calendar: calendar)
        let to = clock(minutes: slot.range.upperBound, on: slot.day, calendar: calendar)
        return String(localized: "Platz für den ganzen Block: \(day), \(from)–\(to). Die Probe verschiebt ihn nicht.")
    }

    /// "Zeitblock 14:00–16:00".
    static func blockTime(_ block: ProbeBlock, on day: PlanDay, calendar: Calendar) -> String {
        let from = clock(minutes: block.range.lowerBound, on: day, calendar: calendar)
        let to = clock(minutes: block.range.upperBound, on: day, calendar: calendar)
        return String(localized: "Zeitblock \(from)–\(to)")
    }

    /// "50 min überschneiden sich mit dem Entwurf."
    static func overlap(_ displaced: ProbeImpact.DisplacedBlock) -> String {
        String(localized: "\(CapacityText.duration(displaced.overlapMinutes)) überschneiden sich mit dem Entwurf.")
    }

    /// "ohne Uhrzeit · 45 min"
    static func untimed(_ task: ProbeUntimedTask) -> String {
        String(localized: "ohne Uhrzeit · \(CapacityText.duration(task.minutes))")
    }

    /// "Insgesamt 15 min mehr als frei, in der Reihenfolge deiner Tagesliste."
    static func untimedTotal(_ day: ProbeImpact.Day) -> String {
        String(localized: "Insgesamt \(CapacityText.duration(day.after.untimedOverflowMinutes)) mehr als frei, in der Reihenfolge deiner Tagesliste.")
    }

    // MARK: Notes (design section 10)

    /// The sentence for a note of one day. "kostet keine freie Zeit" is said only when the free time is the same before and after
    /// (a draft outside the working hours still costs the buffer that reaches into them).
    static func note(_ note: ProbeNote, on day: ProbeImpact.Day, workHours: String?, calendar: Calendar) -> String {
        let freeStaysTheSame = day.before.freeMinutes == day.after.freeMinutes
        switch note {
        case .dayOff:
            return String(localized: "Kein Arbeitstag: Der Termin kostet keine Arbeitszeit.")
        case .outsideWorkHours:
            let hours = workHours ?? ""
            return freeStaysTheSame
                ? String(localized: "Liegt außerhalb der Arbeitszeit (\(hours)) und kostet keine freie Zeit.")
                : String(localized: "Liegt außerhalb der Arbeitszeit (\(hours)). Nur Puffer und Fahrzeit, die in die Arbeitszeit ragen, kosten freie Zeit.")
        case .insideLunch:
            return freeStaysTheSame
                ? String(localized: "Liegt in der Pause und kostet keine zusätzliche Zeit.")
                : String(localized: "Liegt in der Pause. Nur Fahrzeit, die in die Arbeitszeit ragt, kostet freie Zeit.")
        case .allDay:
            return String(localized: "Ganztägige Termine belegen in Tagwerk keine Arbeitszeit.")
        case .inThePast:
            return inThePastNote
        case .becameBlock:
            return String(localized: "Wird als Zeitblock einer Aufgabe erkannt und zählt als geplante Arbeit, nicht als Termin.")
        case .isDeadline:
            return deadlineCalendarNote
        }
    }

    /// The draft lies before today: nothing is computed.
    static var inThePastNote: String { String(localized: "Liegt in der Vergangenheit. Die Folgen zählen nur für die Zeit ab jetzt.") }

    /// The target calendar is a deadline calendar: its events count as deadlines.
    static var deadlineCalendarNote: String { String(localized: "Termine in diesem Kalender führt Tagwerk als Frist.") }

    /// The hint under a day without working hours or an all-day draft: how to make the day count.
    static var changeWorkingHoursHint: String {
        String(localized: "Soll dieser Tag zählen, stelle die Arbeitszeit für ihn in der Tagesansicht ein.")
    }

    /// "9:00–18:00" for the working hours of a day.
    static func workHoursText(_ hours: WorkHours, on day: PlanDay, calendar: Calendar) -> String {
        "\(clock(minutes: hours.startMinutes, on: day, calendar: calendar))–\(clock(minutes: hours.endMinutes, on: day, calendar: calendar))"
    }

    /// The order the notes are shown in.
    static func ordered(_ notes: Set<ProbeNote>) -> [ProbeNote] {
        [ProbeNote.inThePast, .allDay, .dayOff, .outsideWorkHours, .insideLunch, .becameBlock, .isDeadline].filter(notes.contains)
    }

    // MARK: Travel (design TP-E7a)

    /// The row "Fahrzeit" of the input; `nil` when there is nothing to say (travel time off, no physical place).
    static func travel(_ note: ProbeTravelNote, start: Date, end: Date, calendar: Calendar) -> (value: String, detail: String?)? {
        switch note {
        case .known(let minutes):
            let leave = clock(start.addingTimeInterval(TimeInterval(-minutes * 60)), calendar: calendar)
            let back = clock(end.addingTimeInterval(TimeInterval(minutes * 60)), calendar: calendar)
            return (String(localized: "\(minutes) min je Weg"), String(localized: "bekannter Weg · \(leave) los, \(back) zurück"))
        case .unknown:
            return (String(localized: "unbekannt"), String(localized: "Fahrzeit unbekannt: ohne Fahrzeit gerechnet."))
        case .manual(let minutes):
            let leave = clock(start.addingTimeInterval(TimeInterval(-minutes * 60)), calendar: calendar)
            let back = clock(end.addingTimeInterval(TimeInterval(minutes * 60)), calendar: calendar)
            return (String(localized: "\(minutes) min je Weg"), String(localized: "von dir eingetragen · \(leave) los, \(back) zurück"))
        case .none:
            return (String(localized: "keine"), String(localized: "Ohne Fahrzeit gerechnet."))
        case .off:
            return nil
        }
    }

    // MARK: Confirmation (TP2b)

    /// The consequences in words, one line each, for the confirmation sheet: what the person accepts.
    static func consequenceLines(_ impact: ProbeImpact, calendar: Calendar) -> [String] {
        var lines: [String] = []
        for risk in impact.deadlineRisks {
            let when = deadlineDetail(risk.deadline, calendar: calendar)
            let reasons = risk.reasons.map(reason).joined(separator: " ")
            lines.append(String(localized: "„\(risk.deadline.title)“ (\(when)) ist gefährdet. \(reasons)"))
        }
        for day in impact.days {
            for displaced in day.displacedBlocks {
                lines.append(String(localized: "Der Zeitblock „\(displaced.block.title)“ überschneidet sich \(CapacityText.duration(displaced.overlapMinutes)). Er wird nicht verschoben."))
            }
            for event in day.overlappedEvents {
                lines.append(String(localized: "Der Termin „\(event.title)“ überschneidet sich."))
            }
        }
        let unfitting = unfittingTaskCount(impact)
        if unfitting > 0 {
            lines.append(unfitting == 1 ? String(localized: "1 Aufgabe ohne Uhrzeit passt nicht mehr in den Tag.")
                : String(localized: "\(unfitting) Aufgaben ohne Uhrzeit passen nicht mehr in den Tag."))
        }
        return lines
    }

    // MARK: Formatting

    /// "13:30" in the time zone of the calendar.
    static func clock(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = calendar.timeZone
        style.locale = calendar.locale ?? .current
        return date.formatted(style)
    }

    /// The time of day `minutes` after the start of `day`.
    static func clock(minutes: Int, on day: PlanDay, calendar: Calendar) -> String {
        clock(day.startDate(in: calendar).addingTimeInterval(TimeInterval(minutes * 60)), calendar: calendar)
    }

    /// "Do." for the day.
    static func weekday(_ day: PlanDay, calendar: Calendar) -> String {
        var style = Date.FormatStyle().weekday(.abbreviated)
        style.timeZone = calendar.timeZone
        style.locale = calendar.locale ?? .current
        return day.startDate(in: calendar).formatted(style)
    }

    /// "17. Dez." for the day.
    static func shortDay(_ day: PlanDay, calendar: Calendar) -> String {
        var style = Date.FormatStyle().day().month(.abbreviated)
        style.timeZone = calendar.timeZone
        style.locale = calendar.locale ?? .current
        return day.startDate(in: calendar).formatted(style)
    }

    /// "Do., 17. Dez." for the day.
    static func longDay(_ day: PlanDay, calendar: Calendar) -> String {
        var style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        style.timeZone = calendar.timeZone
        style.locale = calendar.locale ?? .current
        return day.startDate(in: calendar).formatted(style)
    }
}
