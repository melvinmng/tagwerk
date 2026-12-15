import Foundation
import Testing
@testable import TagwerkCore

/// Start times worth checking for a draft event (design section 8.2) and the choice of the best two (8.3, 8.4).
struct EventProbeAlternativesTests {
    let f = ProbeFixture()

    /// The days without the draft, as `probeCandidates` reads them.
    private func days(_ specs: [ProbeFixture.DaySpec], using fixture: ProbeFixture? = nil) -> [ProbeDay] {
        let fixture = fixture ?? f
        return specs.map { fixture.probeDay($0) }
    }

    private func wall(_ hour: Int, _ minute: Int = 0) -> Int { hour * 60 + minute }

    private func original(_ day: PlanDay, _ hour: Int, _ minute: Int = 0) -> ProbeCandidate {
        ProbeCandidate(day: day, startWallMinutes: wall(hour, minute), rule: .sameDayNearest)
    }

    private func candidates(_ original: ProbeCandidate, minutes: Int = 60, travel: Int = 20, days: [ProbeDay],
                            context: ProbeContext, horizon: Int = 7, limit: Int = 6, allDay: Bool = false) -> [ProbeCandidate] {
        probeCandidates(original: original, minutes: minutes, travelBefore: travel, travelAfter: travel, days: days,
                        context: context, horizonDays: horizon, limit: limit, isAllDay: allDay)
    }

    private func all(_ range: ClosedRange<Int>) -> [ProbeFixture.DaySpec] { range.map { f.spec($0) } }

    // MARK: Fixture tp1 (AK15)

    @Test func tp1_candidates() {
        let tp1 = Tp1()
        let days = days(tp1.specs)
        let context = tp1.fixture.context(firstDay: tp1.thursday, lastDay: tp1.thursday)
        // N = 20 + 60 + 20 = 100 minutes.
        let found = candidates(original(tp1.thursday, 13, 30), days: days, context: context)
        #expect(found.count <= 6)
        #expect(found.first == ProbeCandidate(day: tp1.thursday, startWallMinutes: wall(10, 30), rule: .sameDayNearest))
        let sameTime = found.filter { $0.rule == .sameTimeOtherDay }
        #expect(sameTime.contains(ProbeCandidate(day: tp1.friday, startWallMinutes: wall(13, 30), rule: .sameTimeOtherDay)))
        #expect(sameTime.contains(ProbeCandidate(day: tp1.fixture.day(9), startWallMinutes: wall(13, 30), rule: .sameTimeOtherDay)))
        // Wednesday the 16th (workshop until 16:30) and the weekend hold no stretch of 100 minutes at 13:30.
        #expect(!found.contains { $0.day == tp1.fixture.day(4) })
        #expect(!found.contains { $0.day == tp1.fixture.day(7) || $0.day == tp1.fixture.day(8) })
    }

    // MARK: Same day, nearest start

    @Test func sameDay_nearestStartInEachGap() {
        // 9:55 to 12:00 (event until 9:45 plus buffer, lunch at 12:00) and 15:00 to 18:00 (event 13:10 to 14:50 plus buffer).
        let day = f.spec(2, events: [.init(id: "early", from: 540, to: 585), .init(id: "noon", from: 790, to: 890)])
        let found = candidates(original(f.day(2), 13, 30), days: days([day]), context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        let starts = Set(found.filter { $0.rule == .sameDayNearest }.map(\.startWallMinutes))
        #expect(starts == [wall(10, 30), wall(15, 30)])
        // The nearer stretch comes first.
        #expect(found.first?.startWallMinutes == wall(15, 30))
    }

    @Test func startsAreOnTheQuarterHour() {
        let day = f.spec(2, events: [.init(id: "early", from: 540, to: 585)])
        let found = candidates(original(f.day(2), 9, 0), minutes: 60, travel: 0, days: days([day]),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        // The gap starts at 9:55; the first start on the grid is 10:00 and the whole stretch lies in the gap.
        #expect(found.first == ProbeCandidate(day: f.day(2), startWallMinutes: wall(10), rule: .sameDayNearest))
        for candidate in found { #expect(candidate.startWallMinutes % 15 == 0) }
    }

    @Test func offGridOriginalOffersOnlyOnGridStarts() {
        let start = f.day(2)
        let found = candidates(original(start, 13, 37), minutes: 60, travel: 0,
                               days: days(all(2...3)), context: f.context(firstDay: start, lastDay: start))
        #expect(found.contains(ProbeCandidate(day: f.day(3), startWallMinutes: wall(9), rule: .nextFreeSlot)))
        #expect(found.allSatisfy { $0.startWallMinutes.isMultiple(of: 15) })
    }

    @Test func aStretchThatLeavesTheGap_isNotACandidate() {
        // The gap 9:55 to 10:55 holds 60 minutes of event but not 20 minutes of travel on each side.
        let day = f.spec(2, events: [.init(id: "early", from: 540, to: 585), .init(id: "late", from: 665, to: 720)])
        let found = candidates(original(f.day(2), 13, 30), days: days([day]), context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        #expect(found.allSatisfy { $0.day != f.day(2) || $0.rule != .sameDayNearest || $0.startWallMinutes >= wall(13) })
        #expect(!found.contains { $0.day == f.day(2) && $0.startWallMinutes < wall(12) })
    }

    @Test func aGapThatHoldsTheDraftAlready_givesNoSameDayCandidate() {
        // The draft sits in the free stretch 13:00 to 18:00; moving inside that stretch changes nothing. The morning stretch
        // 9:00 to 12:00 still gives its nearest start.
        let found = candidates(original(f.day(2), 14, 0), days: days([f.spec(2)]),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        #expect(found == [ProbeCandidate(day: f.day(2), startWallMinutes: wall(10, 30), rule: .sameDayNearest)])
    }

    @Test func nothingInThePast() {
        var fixture = ProbeFixture()
        fixture.nowMinutes = wall(14)
        let specs = [fixture.spec(0, now: wall(14)), fixture.spec(1)]
        let found = candidates(original(fixture.day(0), 10, 0), minutes: 60, travel: 0, days: days(specs, using: fixture),
                               context: fixture.context(firstDay: fixture.day(0), lastDay: fixture.day(0)))
        #expect(found.contains { $0.day == fixture.day(0) })
        #expect(!found.contains { $0.day == fixture.day(0) && $0.startWallMinutes < wall(14) })
        #expect(found.first == ProbeCandidate(day: fixture.day(0), startWallMinutes: wall(14), rule: .sameDayNearest))
    }

    @Test func aDayBeforeToday_givesNoCandidate() {
        // A draft that starts yesterday and a search that would reach back: nothing before today is offered.
        var fixture = ProbeFixture()
        fixture.today = f.day(3)
        let specs = [fixture.spec(-1), fixture.spec(0), fixture.spec(1)]
        let found = candidates(original(fixture.day(-1), 10, 0), days: days(specs, using: fixture),
                               context: fixture.context(firstDay: fixture.day(-1), lastDay: fixture.day(-1)), limit: 100)
        #expect(!found.contains { $0.day < fixture.today })
        #expect(found.contains { $0.day == fixture.today })
    }

    // MARK: Outside the working hours

    @Test func draftOutsideWorkHours_staysOutside() {
        let found = candidates(original(f.day(2), 19, 0), minutes: 60, travel: 0, days: days(all(2...6)),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        #expect(!found.isEmpty)
        for candidate in found {
            let end = candidate.startWallMinutes + 60
            let beforeWork = end <= wall(9), afterWork = candidate.startWallMinutes >= wall(18)
            #expect(beforeWork || afterWork, "inside the working hours: \(candidate)")
            #expect(candidate.startWallMinutes >= WorkdayLimits.earliest && end <= WorkdayLimits.latest)
        }
        // The same time on another day is offered.
        #expect(found.contains(ProbeCandidate(day: f.day(3), startWallMinutes: wall(19), rule: .sameTimeOtherDay)))
    }

    @Test func draftOnADayOff_searchesTheDayEdge() {
        // A day off without lunch; an event from 10:00 to 11:00; the buffer is 10 minutes.
        let off = f.spec(2, hours: .some(nil), events: [.init(id: "visit", from: 600, to: 660)], lunch: .some(nil))
        let found = candidates(original(f.day(2), 10, 30), minutes: 60, travel: 0, days: days([off]),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        // 7:00 to 9:50 and 11:10 to 21:00 are free: the nearest starts are 8:45 and 11:15.
        #expect(Set(found.map(\.startWallMinutes)) == [wall(8, 45), wall(11, 15)])
    }

    // MARK: Horizon and coverage

    @Test func horizon_sevenThenFourteenDays() {
        let specs = all(0...19)
        let context = f.context(firstDay: f.day(2), lastDay: f.day(2))
        let week = candidates(original(f.day(2), 13, 30), days: days(specs), context: context, horizon: 7, limit: 100)
        #expect(!week.isEmpty)
        #expect(week.allSatisfy { $0.day <= f.day(9) })
        #expect(week.contains { $0.day == f.day(9) })
        let fortnight = candidates(original(f.day(2), 13, 30), days: days(specs), context: context, horizon: 13, limit: 100)
        #expect(fortnight.allSatisfy { $0.day <= f.day(15) })
        #expect(fortnight.contains { $0.day == f.day(15) })
        #expect(fortnight.count > week.count)
    }

    @Test func candidatesStayInsideTheCoverage() {
        let coverage = probeCoverage(today: f.today, firstDay: f.day(18), lastDay: f.day(18), calendar: f.calendar)
        #expect(coverage.kind == .capped)
        let found = candidates(original(f.day(18), 13, 30), days: days(all(0...25)), context: f.context(coverage: coverage),
                               horizon: 13, limit: 100)
        #expect(!found.isEmpty)
        #expect(found.allSatisfy { coverage.range.contains($0.day) })
        #expect(found.contains { $0.day == f.day(20) })
    }

    @Test func onlyTheDaysHandedIn_areSearched() {
        let found = candidates(original(f.day(2), 13, 30), days: days([f.spec(2), f.spec(4)]),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        #expect(found.allSatisfy { $0.day == f.day(2) || $0.day == f.day(4) })
    }

    // MARK: Daylight saving (AK24)

    @Test func sameTime_isTheSameWallClockTime() {
        for start in [PlanDay(year: 2027, month: 3, day: 25), PlanDay(year: 2027, month: 10, day: 29)] {
            var fixture = ProbeFixture()
            fixture.today = start
            fixture.nowMinutes = 0
            let specs = (0...9).map { fixture.spec($0) }
            let days = days(specs, using: fixture)
            let found = candidates(original(start, 10, 0), minutes: 60, travel: 0, days: days,
                                   context: fixture.context(firstDay: start, lastDay: start), limit: 100)
            let sameTime = found.filter { $0.rule == .sameTimeOtherDay }
            #expect(sameTime.count == 7)
            for candidate in sameTime {
                #expect(candidate.startWallMinutes == wall(10))
                // The stretch is a free stretch of that day in elapsed minutes, and its start maps back to the wall clock.
                let day = days.first { $0.day == candidate.day }!
                let elapsed = day.planInput.elapsedMinutes(forWall: candidate.startWallMinutes)
                #expect(day.planInput.wallMinutes(forElapsed: elapsed) == candidate.startWallMinutes)
                #expect(freeGaps(day.planInput, fromMinutes: nil).contains { $0.contains(elapsed) && $0.contains(elapsed + 59) })
            }
        }
    }

    @Test func aWallClockTimeThatDoesNotExist_isNoCandidate() {
        // Night hours 1:00 to 6:00; the draft starts at 2:30. On 28 March 2027 the clock jumps from 2:00 to 3:00.
        var fixture = ProbeFixture()
        fixture.today = PlanDay(year: 2027, month: 3, day: 26)
        fixture.nowMinutes = 0
        let night = WorkHours(startMinutes: wall(1), endMinutes: wall(6))
        let specs = (0...4).map { fixture.spec($0, hours: .some(night), lunch: .some(nil)) }
        let days = days(specs, using: fixture)
        let found = candidates(original(fixture.today, 2, 30), minutes: 30, travel: 0, days: days,
                               context: fixture.context(firstDay: fixture.today, lastDay: fixture.today), limit: 100)
        let sameTime = found.filter { $0.rule == .sameTimeOtherDay }
        let springForward = PlanDay(year: 2027, month: 3, day: 28)
        #expect(!sameTime.contains { $0.day == springForward })
        #expect(sameTime.contains { $0.day == PlanDay(year: 2027, month: 3, day: 27) })
        #expect(sameTime.contains { $0.day == PlanDay(year: 2027, month: 3, day: 29) })
        // The day itself is searched: a time that exists on it is offered.
        let existing = candidates(original(fixture.today, 3, 30), minutes: 30, travel: 0, days: days,
                                  context: fixture.context(firstDay: fixture.today, lastDay: fixture.today), limit: 100)
        #expect(existing.contains { $0.day == springForward && $0.rule == .sameTimeOtherDay })
    }

    @Test func aNightFreeStartOnTheDayOfTheChange_staysConsistent() {
        // Hours 1:00 to 6:00 on the day of the change are 1:00 to 5:00 elapsed; a grid start still fits inside.
        var fixture = ProbeFixture()
        fixture.today = PlanDay(year: 2027, month: 3, day: 27)
        fixture.nowMinutes = 0
        let night = WorkHours(startMinutes: wall(1), endMinutes: wall(6))
        let specs = (0...2).map { fixture.spec($0, hours: .some(night), lunch: .some(nil)) }
        let days = days(specs, using: fixture)
        let found = candidates(original(fixture.today, 5, 0), minutes: 30, travel: 0, days: days,
                               context: fixture.context(firstDay: fixture.today, lastDay: fixture.today), limit: 100)
        for candidate in found {
            let day = days.first { $0.day == candidate.day }!
            let elapsed = day.planInput.elapsedMinutes(forWall: candidate.startWallMinutes)
            #expect(day.planInput.wallMinutes(forElapsed: elapsed) == candidate.startWallMinutes)
        }
    }

    // MARK: Special drafts, limit, rules

    @Test func allDayDraft_hasNoCandidates() {
        let found = candidates(original(f.day(2), 13, 30), days: days(all(2...9)),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)), allDay: true)
        #expect(found.isEmpty)
    }

    @Test func aDraftWithoutLength_hasNoCandidates() {
        let found = candidates(original(f.day(2), 13, 30), minutes: 0, days: days(all(2...9)),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        #expect(found.isEmpty)
    }

    @Test func limit_isRespected() {
        let specs = [f.spec(2, events: [.init(id: "noon", from: 790, to: 890)])] + all(3...10)
        let context = f.context(firstDay: f.day(2), lastDay: f.day(2))
        let everything = candidates(original(f.day(2), 13, 30), days: days(specs), context: context, limit: 100)
        #expect(everything.count >= 10)
        let limited = candidates(original(f.day(2), 13, 30), days: days(specs), context: context, limit: 6)
        #expect(limited.count == 6)
        // The order of the rules: the same day first, then the same time on the following days.
        #expect(limited == Array(everything.prefix(6)))
        #expect(limited.prefix(2).allSatisfy { $0.rule == .sameDayNearest })
        #expect(limited.dropFirst(2).allSatisfy { $0.rule == .sameTimeOtherDay })
    }

    @Test func nextFreeSlot_isTheEarliestStretchOnAFollowingDay() {
        // Every day is taken from 11:00 to 15:00: 13:30 never fits, but the morning and the afternoon do.
        let block = ProbeFixture.Event(id: "long", from: wall(11), to: wall(15))
        let specs = (2...9).map { f.spec($0, events: [block]) }
        let found = candidates(original(f.day(2), 13, 30), days: days(specs),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)), limit: 100)
        #expect(!found.contains { $0.rule == .sameTimeOtherDay })
        let slots = found.filter { $0.rule == .nextFreeSlot }
        // One candidate: the earliest stretch on the next day (9:00 plus 20 minutes of travel, on the grid at 9:30).
        #expect(slots == [ProbeCandidate(day: f.day(3), startWallMinutes: wall(9, 30), rule: .nextFreeSlot)])
        let sameDay = found.filter { $0.rule == .sameDayNearest }.map(\.startWallMinutes)
        #expect(Set(sameDay) == [wall(9, 30), wall(15, 30)])
    }

    @Test func candidatesAreUnique_andNeverTheDraftItself() {
        let specs = [f.spec(2, events: [.init(id: "noon", from: 790, to: 890)])] + all(3...9)
        let found = candidates(original(f.day(2), 13, 30), days: days(specs),
                               context: f.context(firstDay: f.day(2), lastDay: f.day(2)), limit: 100)
        #expect(Set(found.map { "\($0.day.day)-\($0.startWallMinutes)" }).count == found.count)
        #expect(!found.contains { $0.day == f.day(2) && $0.startWallMinutes == wall(13, 30) })
    }

    @Test func aDayWithoutGaps_givesNothing() {
        let taken = ProbeFixture.Event(id: "all-day-meeting", from: wall(9), to: wall(18))
        let specs = (2...9).map { f.spec($0, events: [taken]) }
        let found = candidates(original(f.day(2), 13, 30), days: days(specs), context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        #expect(found.isEmpty)
    }

    // MARK: Alternatives (8.3, 8.4)

    private typealias Checked = (candidate: ProbeCandidate, impact: ProbeImpact)

    /// An impact that carries only a score; enough for the choice, which reads the score and the displaced blocks.
    private func impact(_ score: ProbeScore, inThePast: Bool = false) -> ProbeImpact {
        var days: [ProbeImpact.Day] = []
        if inThePast {
            let empty = capacity(CapacityInput(hours: nil, lunchStartMinutes: 0, lunchMinutes: 0, bufferMinutes: 0,
                                               busyIntervals: [], untimedPlannedMinutes: 0, estimatedCount: 0))
            days = [ProbeImpact.Day(day: f.day(2), before: empty, after: empty, notes: [.inThePast])]
        }
        let consequences = score.newDeadlineRisks + score.displacedBlockMinutes + score.overlappedEvents + score.addedOverflowMinutes > 0
        return ProbeImpact(days: days, deadlineRisks: [], alreadyAtRisk: [], coverage: f.context().coverage, score: score,
                           hasConsequences: consequences)
    }

    private func checked(_ day: Int, _ hour: Int, _ minute: Int = 0, rule: ProbeCandidate.Rule = .sameTimeOtherDay,
                         _ score: ProbeScore, inThePast: Bool = false) -> Checked {
        (ProbeCandidate(day: f.day(day), startWallMinutes: wall(hour, minute), rule: rule), impact(score, inThePast: inThePast))
    }

    private let worse = ProbeScore(newDeadlineRisks: 1, displacedBlockMinutes: 60, overlappedEvents: 1, addedOverflowMinutes: 0,
                                   lostFreeMinutes: 60)
    private let clean = ProbeScore(lostFreeMinutes: 60)

    private func draftOriginal() -> Checked { (original(f.day(2), 13, 30), impact(worse)) }

    @Test func tp1_alternatives() {
        let tp1 = Tp1()
        let days = days(tp1.specs)
        let context = tp1.fixture.context(firstDay: tp1.thursday, lastDay: tp1.thursday)
        let start = original(tp1.thursday, 13, 30)
        let starts = candidates(start, days: days, context: context)
        func impact(of candidate: ProbeCandidate) -> ProbeImpact {
            let end = (candidate.startWallMinutes / 60 + 1, candidate.startWallMinutes % 60)
            let draft = tp1.fixture.draft(on: candidate.day, from: (candidate.startWallMinutes / 60, candidate.startWallMinutes % 60),
                                          to: end, travel: 20)
            return tp1.fixture.impact(tp1.specs, draft: draft, deadlines: [tp1.deadline], demands: tp1.demands)
        }
        let originalImpact = tp1.impact()
        #expect(originalImpact.hasConsequences)
        let checked = starts.map { (candidate: $0, impact: impact(of: $0)) }
        let chosen = probeAlternatives(checked, original: (start, originalImpact))
        #expect(chosen.map(\.candidate.day) == [tp1.friday, tp1.fixture.day(9)])
        #expect(chosen.map(\.candidate.startWallMinutes) == [wall(13, 30), wall(13, 30)])
        for item in chosen {
            #expect(item.impact.score < originalImpact.score)
            #expect(item.impact.score.newDeadlineRisks == 0 && item.impact.score.displacedBlockMinutes == 0)
        }
        // Thursday 10:30 is the nearest place, but the deadline would stay at risk (55 minutes are missing).
        let thursdayMorning = checked.first { $0.candidate.day == tp1.thursday }
        #expect(thursdayMorning?.candidate.startWallMinutes == wall(10, 30))
        #expect(thursdayMorning?.impact.deadlineRisks.first?.reasons.contains(.notEnoughTime(missingMinutes: 55)) == true)
        #expect(!chosen.contains { $0.candidate.day == tp1.thursday })
        let rejected = probeRejected(checked, original: (start, originalImpact))
        #expect(rejected.map(\.candidate) == [ProbeCandidate(day: tp1.thursday, startWallMinutes: wall(10, 30), rule: .sameDayNearest)])
    }

    @Test func alternative_hasNoRiskAndNoDisplacedBlock() {
        let displaced = ProbeScore(newDeadlineRisks: 0, displacedBlockMinutes: 30, overlappedEvents: 0, addedOverflowMinutes: 0,
                                   lostFreeMinutes: 0)
        let risky = ProbeScore(newDeadlineRisks: 1, displacedBlockMinutes: 0, overlappedEvents: 0, addedOverflowMinutes: 0,
                               lostFreeMinutes: 0)
        let found = probeAlternatives([checked(3, 13, 30, displaced), checked(4, 13, 30, risky)], original: draftOriginal())
        #expect(found.isEmpty)
    }

    @Test func alternative_mustBeStrictlyBetter() {
        let same = checked(3, 13, 30, worse)
        #expect(probeAlternatives([same], original: draftOriginal()).isEmpty)
        // A smaller number that comes from a cheaper last digit only is better, too: it is a strictly smaller score.
        let original = (candidate: original(f.day(2), 13, 30),
                        impact: impact(ProbeScore(newDeadlineRisks: 0, displacedBlockMinutes: 0, overlappedEvents: 1,
                                                  addedOverflowMinutes: 0, lostFreeMinutes: 60)))
        let better = checked(3, 13, 30, ProbeScore(lostFreeMinutes: 60))
        #expect(probeAlternatives([better], original: original).count == 1)
        let equal = checked(3, 13, 30, ProbeScore(newDeadlineRisks: 0, displacedBlockMinutes: 0, overlappedEvents: 1,
                                                  addedOverflowMinutes: 0, lostFreeMinutes: 60))
        #expect(probeAlternatives([equal], original: original).isEmpty)
    }

    @Test func atMostTwo_andDistinct() {
        let found = probeAlternatives([
            checked(2, 10, 0, rule: .sameDayNearest, clean), checked(2, 10, 30, rule: .sameDayNearest, clean),
            checked(3, 13, 30, clean), checked(4, 13, 30, clean)
        ], original: draftOriginal())
        #expect(found.count == 2)
        // 10:30 is nearer than 10:00; 10:00 lies only 30 minutes away from it and is passed over for the next day.
        #expect(found.map(\.candidate) == [
            ProbeCandidate(day: f.day(2), startWallMinutes: wall(10, 30), rule: .sameDayNearest),
            ProbeCandidate(day: f.day(3), startWallMinutes: wall(13, 30), rule: .sameTimeOtherDay)
        ])
        let sixty = probeAlternatives([checked(2, 10, 0, rule: .sameDayNearest, clean), checked(2, 12, 0, rule: .sameDayNearest, clean)],
                                      original: draftOriginal())
        // Two places on the same day 60 minutes or more apart are two alternatives.
        #expect(sixty.count == 2)
    }

    @Test func order_rankThenSameDayThenDistance() {
        let original = draftOriginal()
        let best = ProbeScore(lostFreeMinutes: 10)
        // A smaller score beats everything else.
        let byScore = probeAlternatives([checked(3, 13, 30, clean), checked(6, 13, 30, best)], original: original)
        #expect(byScore.first?.candidate.day == f.day(6))
        // Equal scores: the same day before another day, although it is farther away in minutes.
        let byDay = probeAlternatives([checked(3, 13, 30, clean), checked(2, 8, 0, rule: .sameDayNearest, clean)], original: original)
        #expect(byDay.first?.candidate.day == f.day(2))
        // Then the smaller distance in days.
        let byDistance = probeAlternatives([checked(5, 13, 30, clean), checked(3, 13, 30, clean)], original: original)
        #expect(byDistance.map(\.candidate.day) == [f.day(3), f.day(5)])
        // Then the smaller distance in minutes on the same day.
        let byMinutes = probeAlternatives([checked(2, 9, 0, rule: .sameDayNearest, clean), checked(2, 11, 30, rule: .sameDayNearest, clean)],
                                          original: original)
        #expect(byMinutes.map(\.candidate.startWallMinutes) == [wall(11, 30), wall(9, 0)])
        // Then the earlier before the later one.
        let early = probeAlternatives([checked(2, 14, 30, rule: .sameDayNearest, clean), checked(2, 12, 30, rule: .sameDayNearest, clean)],
                                      original: original)
        #expect(early.map(\.candidate.startWallMinutes) == [wall(12, 30), wall(14, 30)])
    }

    @Test func originalWithoutConsequences_hasNone() {
        let none = (candidate: original(f.day(2), 13, 30), impact: impact(ProbeScore(lostFreeMinutes: 30)))
        #expect(!none.impact.hasConsequences)
        #expect(probeAlternatives([checked(3, 13, 30, ProbeScore(lostFreeMinutes: 10))], original: none).isEmpty)
        #expect(probeRejected([checked(3, 13, 30, worse)], original: none).isEmpty)
    }

    @Test func oneAlternative_isReturnedAlone() {
        let found = probeAlternatives([checked(3, 13, 30, clean), checked(4, 13, 30, worse)], original: draftOriginal())
        #expect(found.count == 1)
        #expect(found.first?.candidate.day == f.day(3))
        #expect(probeAlternatives([], original: draftOriginal()).isEmpty)
    }

    @Test func anAlternativeInThePast_isNoAlternative() {
        let found = probeAlternatives([checked(3, 13, 30, clean, inThePast: true)], original: draftOriginal())
        #expect(found.isEmpty)
    }

    @Test func rejected_areTheNearestPlacesThatOnlyFailAtADeadline() {
        let risky = ProbeScore(newDeadlineRisks: 1, lostFreeMinutes: 60)
        let displaced = ProbeScore(newDeadlineRisks: 1, displacedBlockMinutes: 30, lostFreeMinutes: 60)
        let items = [checked(5, 13, 30, risky), checked(2, 10, 30, rule: .sameDayNearest, risky), checked(3, 13, 30, displaced),
                     checked(4, 13, 30, clean)]
        let rejected = probeRejected(items, original: draftOriginal())
        // The same day first, then the nearer day; a place with a displaced block is no near miss; a good one is no reject.
        #expect(rejected.map(\.candidate.day) == [f.day(2), f.day(5)])
    }
}
