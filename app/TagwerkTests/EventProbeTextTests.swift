import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The sentences of the event probe (strand S3): what the summary names, what VoiceOver reads for the draft block and when a note may
/// say that an event "kostet keine freie Zeit".
struct EventProbeTextTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "de_DE")
        return calendar
    }()

    private var calendar: Calendar { Self.calendar }
    private var day: PlanDay { PlanDay(date: Date(timeIntervalSince1970: 1_797_000_000), calendar: calendar) }
    private let hours = WorkHours(startMinutes: 540, endMinutes: 1080)

    @Test func eventScheduleKeepsTheLastOccupiedDayAcrossTheSpringClockChange() throws {
        let sunday = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 29)))
        let monday = try #require(calendar.date(byAdding: .day, value: 1, to: sunday))
        let tuesday = try #require(calendar.date(byAdding: .day, value: 1, to: monday))
        let single = EventScheduleText(start: sunday, end: monday, allDay: true, calendar: calendar)
        #expect(single.date.contains("29."))
        #expect(!single.date.contains("30."))
        #expect(single.time == "Ganztägig")
        let weekend = EventScheduleText(start: sunday, end: tuesday, allDay: true, calendar: calendar)
        #expect(weekend.date.contains("29.") && weekend.date.contains("30."))
        #expect(!weekend.date.contains("31."))
        let overnight = EventScheduleText(start: monday.addingTimeInterval(-3600), end: monday, allDay: false, calendar: calendar)
        #expect(overnight.date.contains("29.") && overnight.date.contains("23:00"))
        #expect(overnight.time.contains("30.") && overnight.time.contains("00:00"))
        let morning = EventScheduleText(start: monday, end: monday.addingTimeInterval(3600), allDay: false, calendar: calendar)
        #expect(morning.time == "00:00–01:00")
    }

    private func capacity(busy: [Range<Int>] = []) -> DayCapacity {
        TagwerkCore.capacity(CapacityInput(hours: hours, lunchStartMinutes: 720, lunchMinutes: 60, bufferMinutes: 10,
                                           busyIntervals: busy, untimedPlannedMinutes: 0, estimatedCount: 0))
    }

    private func impact(score: ProbeScore = ProbeScore(), consequences: Bool = false,
                        days: [ProbeImpact.Day] = [], risks: [ProbeImpact.DeadlineRisk] = []) -> ProbeImpact {
        ProbeImpact(days: days, deadlineRisks: risks, alreadyAtRisk: [],
                    coverage: ProbeCoverage(kind: .near, range: day...day), score: score, hasConsequences: consequences)
    }

    private func risk(_ title: String) -> ProbeImpact.DeadlineRisk {
        let deadline = ImportantDeadline(id: title, title: title, day: day, time: nil, kind: .priorityOne, taskID: nil, eventID: nil)
        return ProbeImpact.DeadlineRisk(deadline: deadline, reasons: [.collides], neededMinutes: 0, freeMinutesBefore: 0, freeMinutesAfter: 0)
    }

    @Test func timelineClipsOnlyOverlappingMinutes() {
        let window = 780..<960
        #expect(ProbeTimeline.visibleMinutes(570..<660, in: window) == nil)
        #expect(ProbeTimeline.visibleMinutes(1020..<1080, in: window) == nil)
        #expect(ProbeTimeline.visibleMinutes(960..<980, in: window) == nil)
        #expect(ProbeTimeline.visibleMinutes(720..<840, in: window) == (780..<840))
        #expect(ProbeTimeline.visibleMinutes(900..<990, in: window) == (900..<960))
        #expect(ProbeTimeline.visibleMinutes(0..<1440, in: window) == window)
    }

    @Test func hatchingStartsAtTheVisibleEdgeAndLeavesGapsBetweenTripsClear() {
        let frames = ProbeTimeline.overlapRects(visible: 780..<900, drafts: [880..<960, 730..<800, 800..<830, 600..<700],
                                                size: CGSize(width: 132, height: 118), hourHeight: 60)
        #expect(frames == [CGRect(x: 0, y: 0, width: 132, height: 50), CGRect(x: 0, y: 100, width: 132, height: 18)])
        let pastEdge = ProbeTimeline.overlapRects(visible: 780..<900, drafts: [899..<920],
                                                  size: CGSize(width: 132, height: 118), hourHeight: 60)
        #expect(pastEdge.isEmpty)
    }

    // MARK: Summary

    @Test func summary_withoutConsequences_saysItFits() {
        #expect(EventProbeText.summary(impact()) == "Passt ohne Folgen.")
        #expect(EventProbeText.spokenSummary(impact()) == "Passt ohne Folgen.")
    }

    @Test func summary_namesEveryConsequence() {
        let score = ProbeScore(newDeadlineRisks: 1, displacedBlockMinutes: 60, overlappedEvents: 2, addedOverflowMinutes: 0, lostFreeMinutes: 50)
        let block = ProbeBlock(id: "b", taskKey: "t", title: "Pretest", range: 840..<900)
        var dayImpact = ProbeImpact.Day(day: day, before: capacity(), after: capacity(busy: [840..<900]))
        dayImpact.displacedBlocks = [.init(block: block, overlapMinutes: 60)]
        let result = impact(score: score, consequences: true, days: [dayImpact], risks: [risk("Klausur")])
        let text = EventProbeText.summary(result)
        let parts = EventProbeText.summaryParts(result)
        #expect(parts.count == 4)
        #expect(parts.first == "1 Frist gefährdet")
        #expect(parts.joined(separator: " · ") == text)
        #expect(text.contains("1 Frist gefährdet"))
        #expect(text.contains("1 Block verdrängt"))
        #expect(text.contains("2 Termine überschnitten"))
        #expect(text.contains("weniger frei"))
    }

    @Test func summary_countsSeveralDeadlines() {
        let text = EventProbeText.summary(impact(score: ProbeScore(newDeadlineRisks: 2), consequences: true,
                                                 risks: [risk("A"), risk("B")]))
        #expect(text.contains("2 Fristen gefährdet"))
    }

    @Test func spokenMinutes_areWords() {
        #expect(EventProbeText.spoken(minutes: 1) == "1 Minute")
        #expect(EventProbeText.spoken(minutes: 50) == "50 Minuten")
        #expect(EventProbeText.spoken(minutes: 60) == "1 Stunde")
        #expect(EventProbeText.spoken(minutes: 125) == "2 Stunden 5 Minuten")
    }

    // MARK: Draft block (AK29)

    @Test func draftLabel_saysDraftAndNotInTheCalendar() {
        let start = day.startDate(in: calendar).addingTimeInterval(13.5 * 3600)
        let label = EventProbeText.draftLabel(title: "Zahnarzt", start: start, end: start.addingTimeInterval(3600), calendar: calendar,
                                              displaced: [(title: "Pretest", minutes: 60)], overlappedEvents: ["Jour fixe"])
        #expect(label.hasPrefix("Entwurf, Zahnarzt, "))
        #expect(label.contains("nicht im Kalender"))
        #expect(label.contains("überschneidet Pretest um 1 Stunde"))
        #expect(label.contains("überschneidet Jour fixe"))
        // The clock times are read in the locale of the calendar.
        #expect(label.contains("13:30") && label.contains("14:30"))
    }

    // MARK: Coverage

    @Test func coverageNote_namesTheUncheckedDeadlines() {
        let later = day.adding(days: 21, calendar: calendar)
        let capped = ProbeCoverage(kind: .capped, range: day...later, deadlinesUncheckedAfter: later)
        #expect(EventProbeText.coverageNote(capped, calendar: calendar)?.hasPrefix("Fristen nach dem ") == true)
        let far = ProbeCoverage(kind: .far, range: later...later, deadlinesUncheckedBefore: later, checksRemainingTime: false)
        #expect(EventProbeText.coverageNote(far, calendar: calendar)?.hasPrefix("Fristen vor dem ") == true)
        #expect(EventProbeText.coverageNote(ProbeCoverage(kind: .near, range: day...later), calendar: calendar) == nil)
    }

    // MARK: Notes

    @Test func note_outsideTheWorkingHours_saysNoFreeTimeOnlyWhenNoneIsLost() {
        // An event at 19:00 is far enough from the end of work (18:00): the buffer does not reach in.
        let same = ProbeImpact.Day(day: day, before: capacity(), after: capacity(busy: [1140..<1200]))
        #expect(same.before.freeMinutes == same.after.freeMinutes)
        #expect(EventProbeText.note(.outsideWorkHours, on: same, workHours: "9:00–18:00", calendar: calendar).contains("kostet keine freie Zeit"))
        // An event at 18:00 sits right after the end of work: its buffer of 10 minutes reaches into it.
        let lost = ProbeImpact.Day(day: day, before: capacity(), after: capacity(busy: [1080..<1140]))
        #expect(lost.before.freeMinutes > lost.after.freeMinutes)
        let text = EventProbeText.note(.outsideWorkHours, on: lost, workHours: "9:00–18:00", calendar: calendar)
        #expect(!text.contains("kostet keine freie Zeit"))
        #expect(text.contains("Puffer"))
    }

    @Test func note_dayOffAndAllDay_costNoWorkingTime() {
        let value = ProbeImpact.Day(day: day, before: capacity(), after: capacity())
        #expect(EventProbeText.note(.dayOff, on: value, workHours: nil, calendar: calendar).contains("keine Arbeitszeit"))
        #expect(EventProbeText.note(.allDay, on: value, workHours: nil, calendar: calendar).contains("keine Arbeitszeit"))
    }

    // MARK: Travel

    @Test func travel_knownWayNamesTheTimes() {
        let start = day.startDate(in: calendar).addingTimeInterval(13.5 * 3600)
        let row = EventProbeText.travel(.known(minutes: 20), start: start, end: start.addingTimeInterval(3600), calendar: calendar)
        #expect(row?.value == "20 min je Weg")
        #expect(row?.detail?.contains("13:10") == true)
        #expect(row?.detail?.contains("14:50") == true)
        #expect(EventProbeText.travel(.off, start: start, end: start, calendar: calendar) == nil)
    }
}
