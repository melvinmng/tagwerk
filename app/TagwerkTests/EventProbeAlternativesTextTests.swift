import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The texts of the alternatives of the event probe (strand S4). German source texts; days of December 2026:
/// Monday 14th, Thursday 17th, Friday 18th.
struct EventProbeAlternativesTextTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "de_DE")
        return calendar
    }()
    private var text: EventProbeAlternativesText { EventProbeAlternativesText(calendar: calendar, locale: Locale(identifier: "de_DE")) }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func capacity(freeMinutes: Int) -> DayCapacity {
        let work = WorkHours(startMinutes: 540, endMinutes: 1020)
        let busy = 540..<(1020 - freeMinutes)
        return TagwerkCore.capacity(CapacityInput(hours: work, lunchStartMinutes: 720, lunchMinutes: 0,
                                                  bufferMinutes: 0, busyIntervals: [busy], untimedPlannedMinutes: 0,
                                                  estimatedCount: 0))
    }

    private func deadline(_ title: String, day: Int, hour: Int? = nil) -> ImportantDeadline {
        ImportantDeadline(id: title, title: title, day: PlanDay(year: 2026, month: 12, day: day),
                          time: hour.map { date(day, $0) }, kind: .priorityOne, taskID: nil, eventID: nil)
    }

    private func impact(risks: [ProbeImpact.DeadlineRisk] = [], blocks: Int = 0, overflow: Int = 0, free: (Int, Int)? = nil,
                        day: Int = 17) -> ProbeImpact {
        let displaced = (0..<blocks).map { _ in
            ProbeImpact.DisplacedBlock(
                block: ProbeBlock(id: "b", taskKey: "t", title: "Bericht", range: 840..<900), overlapMinutes: 60)
        }
        let before = capacity(freeMinutes: free?.0 ?? 480)
        let after = capacity(freeMinutes: free?.1 ?? 480)
        let entry = ProbeImpact.Day(day: PlanDay(year: 2026, month: 12, day: day), before: before, after: after,
                                    displacedBlocks: displaced)
        let score = ProbeScore(newDeadlineRisks: risks.count, displacedBlockMinutes: blocks * 60, addedOverflowMinutes: overflow)
        return ProbeImpact(days: [entry], deadlineRisks: risks, alreadyAtRisk: [],
                           coverage: ProbeCoverage(kind: .near, range: PlanDay(year: 2026, month: 12, day: 17)...PlanDay(year: 2026, month: 12, day: 30)),
                           score: score, hasConsequences: !risks.isEmpty || blocks > 0 || overflow > 0)
    }

    private func risk(_ title: String, missing: Int?, day: Int = 17) -> ProbeImpact.DeadlineRisk {
        ProbeImpact.DeadlineRisk(deadline: deadline(title, day: day, hour: 12), reasons: missing.map { [.notEnoughTime(missingMinutes: $0)] } ?? [.collides],
                                 neededMinutes: 0, freeMinutesBefore: 0, freeMinutesAfter: 0)
    }

    private func alternative(_ rule: ProbeCandidate.Rule, day: Int, startHour: Int, startMinute: Int = 0, minutes: Int = 60,
                             impact: ProbeImpact? = nil) -> ProbeAlternative {
        let start = date(day, startHour, startMinute)
        return ProbeAlternative(
            candidate: ProbeCandidate(day: PlanDay(year: 2026, month: 12, day: day), startWallMinutes: startHour * 60 + startMinute, rule: rule),
            impact: impact ?? self.impact(), start: start, end: start.addingTimeInterval(Double(minutes) * 60))
    }

    // MARK: Section

    @Test func alternativeReason_texts() {
        let original = impact(risks: [risk("Abgabe", missing: 55)])
        let sameTime = alternative(.sameTimeOtherDay, day: 14, startHour: 14)
        #expect(text.reason(sameTime, original: original) == "Gleiche Uhrzeit am Montag · keine Folgen")
        let nearest = alternative(.sameDayNearest, day: 17, startHour: 10, impact: impact(blocks: 1))
        #expect(text.reason(nearest, original: original) == "Nächster freier Platz am selben Tag · weniger Folgen")
        let afterDeadline = alternative(.nextFreeSlot, day: 18, startHour: 13, startMinute: 30)
        #expect(text.reason(afterDeadline, original: original) == "Nächster freier Platz · nach „Abgabe“ · keine Folgen")
    }

    @Test func sectionAndPlace_texts() {
        #expect(text.sectionTitle(count: 2) == "Alternativen · 2")
        #expect(text.when(alternative(.sameTimeOtherDay, day: 18, startHour: 13, startMinute: 30)) == "Fr., 18. Dez. · 13:30–14:30")
    }

    @Test func onlyOne_saysWhyThereIsNoSecond() {
        let sentence = text.onlyOne(neededMinutes: 100, days: 7)
        #expect(sentence.hasPrefix("In den nächsten 7 Tagen ist sonst keine Strecke von 1 h 40 frei, "))
    }

    @Test func alternativeButton_hint() {
        #expect(text.chooseHint == "Setzt den Entwurf auf diese Zeit. Trägt nichts ein.")
    }

    // MARK: Compare sheet

    @Test func compare_headlineAgreesWithTheCount() {
        #expect(text.compareHeadline(count: 2) == "Zwei Zeitpunkte mit weniger Folgen")
        #expect(text.compareHeadline(count: 1) == "Ein Zeitpunkt mit weniger Folgen")
    }

    @Test func consequenceLines_ofTheDraft() {
        let draft = impact(risks: [risk("Abgabe", missing: 55)], blocks: 1, overflow: 15)
        #expect(text.consequenceLines(draft) == ["1 Frist gefährdet", "1 Block verdrängt", "15 min zu viel ohne Uhrzeit"])
        #expect(text.consequenceLines(impact(risks: [risk("A", missing: 5), risk("B", missing: 5)], blocks: 2))
                == ["2 Fristen gefährdet", "2 Blöcke verdrängt"])
    }

    @Test func consequenceLines_withoutConsequences() {
        #expect(text.consequenceLines(impact()) == ["✓ Keine Folgen"])
    }

    @Test func freeTimeChange_namesBeforeAndAfter() {
        let changed = impact(free: (480, 420))
        let day = PlanDay(year: 2026, month: 12, day: 17)
        #expect(text.freeTimeChange(changed, on: day) == "Frei an dem Tag 8\u{00a0}h → 7\u{00a0}h")
        let withMinutes = impact(free: (275, 45))
        #expect(text.freeTimeChange(withMinutes, on: day) == "Frei an dem Tag 4\u{00a0}h\u{00a0}35 → 45\u{00a0}min")
        #expect(text.freeTimeChange(changed, on: PlanDay(year: 2026, month: 12, day: 1)) == nil)
    }

    @Test func travelLine_namesLeavingAndReturning() {
        #expect(text.travelLine(leave: date(18, 13, 10), back: date(18, 14, 50)) == "Fahrzeit 13:10 los · 14:50 zurück")
    }

    // MARK: No alternative

    @Test func none_texts() {
        #expect(text.noneDetail(neededMinutes: 480, days: 7) == "In den nächsten 7 Tagen ist keine Strecke von 8 h frei, die keine Frist gefährdet.")
        #expect(text.extend(toDays: 14) == "Suche auf 14 Tage erweitern")
    }

    @Test func shortSearch_textsForOneOrNoAlternatives() {
        #expect(text.onlyOne(neededMinutes: 60, days: 0).hasPrefix("Am Tag des Entwurfs ist sonst keine Strecke von 1 h frei,"))
        #expect(text.noneDetail(neededMinutes: 60, days: 0).hasPrefix("Am Tag des Entwurfs ist keine Strecke von 1 h frei,"))
        #expect(text.onlyOne(neededMinutes: 60, days: 1).hasPrefix("Bis zum nächsten Tag ist sonst keine Strecke von 1 h frei,"))
        #expect(text.noneDetail(neededMinutes: 60, days: 1).hasPrefix("Bis zum nächsten Tag ist keine Strecke von 1 h frei,"))
        #expect(text.onlyOne(neededMinutes: 60, days: 9, isExtended: true).hasPrefix("Im Suchzeitraum von 9 Tagen ist sonst keine Strecke"))
        #expect(text.noneDetail(neededMinutes: 60, days: 9, isExtended: true).hasPrefix("Im Suchzeitraum von 9 Tagen ist keine Strecke"))
        #expect(text.extend(toDays: 9) == "Suche auf 9 Tage erweitern")
    }

    // MARK: Rejected

    @Test func rejected_footnote() {
        let place = alternative(.sameDayNearest, day: 17, startHour: 10, startMinute: 30,
                                impact: impact(risks: [risk("Abgabe", missing: 55)]))
        #expect(text.rejectedFootnote([place]) == "Geprüft und verworfen: Do., 17. Dez., 10:30. Die Frist „Abgabe“ bliebe gefährdet (55 min fehlen).")
    }

    @Test func rejected_footnoteForSeveralPlacesAndNone() {
        let first = alternative(.sameDayNearest, day: 17, startHour: 10, startMinute: 30, impact: impact(risks: [risk("Abgabe", missing: 55)]))
        let second = alternative(.sameTimeOtherDay, day: 14, startHour: 14, impact: impact(risks: [risk("Abgabe", missing: 10)]))
        #expect(text.rejectedFootnote([first, second])
                == "Geprüft und verworfen: Do., 17. Dez., 10:30; Mo., 14. Dez., 14:00. Eine Frist bliebe jeweils gefährdet.")
        #expect(text.rejectedFootnote([]) == nil)
    }

    @Test func rejected_collidingDeadlineHasNoMissingMinutes() {
        let place = alternative(.sameDayNearest, day: 17, startHour: 10, impact: impact(risks: [risk("Abgabe", missing: nil)]))
        #expect(text.rejectedFootnote([place]) == "Geprüft und verworfen: Do., 17. Dez., 10:00. Die Frist „Abgabe“ bliebe gefährdet.")
    }
}
