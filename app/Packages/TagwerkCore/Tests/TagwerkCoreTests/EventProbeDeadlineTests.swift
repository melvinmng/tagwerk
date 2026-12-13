import Foundation
import Testing
@testable import TagwerkCore

/// Which deadlines a draft event endangers (design section 6: G1 collision, G2 block without a place, G3 not enough time).
struct EventProbeDeadlineTests {
    let f = ProbeFixture()

    private func deadline(_ id: String, on offset: Int, at time: (Int, Int)? = nil, eventID: String? = nil) -> ImportantDeadline {
        let day = f.day(offset)
        return ImportantDeadline(id: id, title: id, day: day, time: time.map { f.date(day, $0.0, $0.1) },
                                 kind: eventID == nil ? .priorityOne : .markedEvent, taskID: nil, eventID: eventID)
    }

    private func limit(_ offset: Int, at time: (Int, Int)? = nil) -> DueDate {
        let day = f.day(offset)
        return DueDate(year: day.year, month: day.month, day: day.day, hour: time?.0, minute: time?.1)
    }

    private func demand(_ key: String, _ minutes: Int, until limit: DueDate, deadline: String? = nil) -> ProbeDemand {
        ProbeDemand(taskKey: key, title: key, minutes: minutes, limit: limit, deadlineID: deadline)
    }

    private func reasons(_ impact: ProbeImpact) -> [ProbeImpact.DeadlineRisk.Reason] {
        impact.deadlineRisks.flatMap(\.reasons)
    }

    // MARK: G3: not enough time

    @Test func tp1_deadlineAtRisk() throws {
        let impact = Tp1().impact()
        let risk = try #require(impact.deadlineRisks.first)
        #expect(impact.deadlineRisks.count == 1)
        #expect(risk.deadline.id == "event:abgabe")
        #expect(risk.reasons == [.notEnoughTime(missingMinutes: 45)])
        #expect(risk.neededMinutes == 500)
        #expect(risk.freeMinutesBefore == 495)
        #expect(risk.freeMinutesAfter == 455)
        #expect(impact.alreadyAtRisk.isEmpty)
    }

    @Test func draftAfterTheDeadline_endangersNothing() {
        let impact = Tp1(draftOffset: 6, draftFrom: (13, 30)).impact()
        #expect(impact.deadlineRisks.isEmpty)
        #expect(impact.alreadyAtRisk.isEmpty)
    }

    @Test func alreadyAtRisk_isNotAConsequence() {
        // 600 minutes of effort against 495 free: the deadline was in danger before the draft.
        let impact = Tp1(demandMinutes: [240, 360]).impact()
        #expect(impact.deadlineRisks.isEmpty)
        #expect(impact.alreadyAtRisk.map(\.id) == ["event:abgabe"])
    }

    @Test func g3_draftThatBecameABlockOfACountedTask_doesItsWork() {
        // 450 minutes of effort for "task:a" against 480 free. The draft becomes a 60-minute block of "task:a": with its
        // buffers it takes 80 minutes of free time (400 left) and does 60 minutes of the work (390 left), so the deadline is
        // not newly at risk.
        let specs = [f.spec(2)]
        let monday = deadline("monday", on: 2)
        var draft = f.draft(on: f.day(2), from: (10, 0), to: (11, 0))
        draft.linkedTaskKey = "task:a"
        let impact = f.impact(specs, draft: draft, deadlines: [monday],
                              demands: [demand("task:a", 450, until: limit(2), deadline: "monday")])
        #expect(impact.deadlineRisks.isEmpty)

        // The same block for another task does not do the work of "task:a".
        draft.linkedTaskKey = "task:b"
        let other = f.impact(specs, draft: draft, deadlines: [monday],
                             demands: [demand("task:a", 450, until: limit(2), deadline: "monday")])
        #expect(other.deadlineRisks.map(\.deadline.id) == ["monday"])
    }

    @Test func g3_deadlineWithoutTime_includesItsDay() throws {
        // Monday to Friday, 480 minutes free each. A draft on Monday takes 80 (hour plus buffer on both sides).
        let specs = (2...6).map { f.spec($0) }
        let friday = deadline("friday", on: 6)
        let impact = f.impact(specs, draft: f.draft(on: f.day(2), from: (10, 0), to: (11, 0)), deadlines: [friday],
                              demands: [demand("task:a", 2400, until: limit(6), deadline: "friday")])
        let risk = try #require(impact.deadlineRisks.first)
        #expect(risk.freeMinutesBefore == 2400)
        #expect(risk.freeMinutesAfter == 2320)
        #expect(risk.reasons == [.notEnoughTime(missingMinutes: 80)])
    }

    @Test func g3_deadlineWithTime_stopsAtItsTime() throws {
        let specs = (2...3).map { f.spec($0) }
        let tuesday = deadline("tuesday", on: 3, at: (10, 0))
        let impact = f.impact(specs, draft: f.draft(on: f.day(2), from: (10, 0), to: (11, 0)), deadlines: [tuesday],
                              demands: [demand("task:a", 500, until: limit(3, at: (10, 0)), deadline: "tuesday")])
        // Monday 480 plus Tuesday 9:00 to 10:00 (60): 540 before, 460 after; 500 minutes of effort fit before, not after.
        let risk = try #require(impact.deadlineRisks.first)
        #expect(risk.freeMinutesBefore == 540)
        #expect(risk.freeMinutesAfter == 460)
        #expect(risk.reasons == [.notEnoughTime(missingMinutes: 40)])
    }

    /// Five days with a workshop until 16:00: 110 minutes of free time per day (16:10 to 18:00).
    private func workshopDays() -> [ProbeFixture.DaySpec] {
        (2...6).map { f.spec($0, events: [.init(id: "workshop-\($0)", title: "Workshop", from: 540, to: 960)]) }
    }

    @Test func g3_earlierLimitsCountTowardsLaterOnes() throws {
        let wednesday = deadline("wednesday", on: 4), friday = deadline("friday", on: 6)
        let demands = [demand("task:early", 120, until: limit(4), deadline: "wednesday"),
                       demand("task:late", 400, until: limit(6), deadline: "friday")]
        // The draft takes 80 of the 550 free minutes before Friday: 470 left. 400 alone would fit, 120 + 400 does not.
        let impact = f.impact(workshopDays(), draft: f.draft(on: f.day(5), from: (16, 30), to: (17, 30)),
                              deadlines: [wednesday, friday], demands: demands)
        #expect(impact.deadlineRisks.map(\.deadline.id) == ["friday"])
        let risk = try #require(impact.deadlineRisks.first)
        #expect(risk.neededMinutes == 520)
        #expect(risk.reasons == [.notEnoughTime(missingMinutes: 520 - risk.freeMinutesAfter)])
    }

    @Test func g3_demandWithoutADeadline_countsButIsNotReported() throws {
        let friday = deadline("friday", on: 6)
        let demands = [demand("task:orphan", 200, until: limit(4)),
                       demand("task:late", 350, until: limit(6), deadline: "friday")]
        let impact = f.impact(workshopDays(), draft: f.draft(on: f.day(5), from: (16, 30), to: (17, 30)),
                              deadlines: [friday], demands: demands)
        #expect(impact.deadlineRisks.count == 1)
        #expect(impact.deadlineRisks.first?.deadline.id == "friday")
        #expect(impact.deadlineRisks.first?.neededMinutes == 550)
    }

    @Test func g3_limitOfTheSameDay_withTimeCountsBeforeOneWithout() throws {
        // A task due Friday 12:00 is part of the demand of a deadline that has no time on Friday; the reverse is not true.
        let timed = deadline("timed", on: 6, at: (12, 0)), open = deadline("open", on: 6)
        let demands = [demand("task:a", 300, until: limit(6, at: (12, 0))), demand("task:b", 250, until: limit(6))]
        let impact = f.impact(workshopDays(), draft: f.draft(on: f.day(5), from: (16, 30), to: (17, 30)),
                              deadlines: [timed, open], demands: demands)
        let byID = Dictionary(uniqueKeysWithValues: impact.deadlineRisks.map { ($0.deadline.id, $0) })
        #expect(byID["timed"] == nil)
        #expect(byID["open"]?.neededMinutes == 550)
    }

    // MARK: Not checked

    @Test func capped_deadlineBeyondTheRange_isNotReported() {
        let specs = (0...20).map { f.spec($0) }
        let coverage = probeCoverage(today: f.today, firstDay: f.day(10), lastDay: f.day(10), calendar: f.calendar)
        #expect(coverage.kind == .capped)
        let beyond = deadline("beyond", on: 25)
        let impact = f.impact(specs, draft: f.draft(on: f.day(10), from: (10, 0), to: (11, 0)), deadlines: [beyond],
                              demands: [demand("task:a", 90000, until: limit(25), deadline: "beyond")], coverage: coverage)
        #expect(impact.deadlineRisks.isEmpty)
        #expect(impact.alreadyAtRisk.isEmpty)
    }

    @Test func capped_deadlineOnTheLastDay_isChecked() throws {
        let specs = (0...20).map { f.spec($0, now: $0 == 0 ? 540 : nil) }
        let coverage = probeCoverage(today: f.today, firstDay: f.day(10), lastDay: f.day(10), calendar: f.calendar)
        let last = deadline("last", on: 20)
        // 21 days of 480 minutes; the draft takes 80.
        let impact = f.impact(specs, draft: f.draft(on: f.day(10), from: (10, 0), to: (11, 0)), deadlines: [last],
                              demands: [demand("task:a", 10050, until: limit(20), deadline: "last")], coverage: coverage)
        let risk = try #require(impact.deadlineRisks.first)
        #expect(risk.freeMinutesBefore == 10080)
        #expect(risk.reasons == [.notEnoughTime(missingMinutes: 50)])
    }

    @Test func deadlinePassedToday_isNotChecked() {
        // 9:00 today; the deadline was at 8:00. Nothing can be done for it any more, so it is neither new nor old.
        let passed = deadline("passed", on: 0, at: (8, 0))
        let impact = f.impact([f.spec(0, now: 540), f.spec(1)], draft: f.draft(on: f.day(1), from: (10, 0), to: (11, 0)),
                              deadlines: [passed], demands: [demand("task:a", 600, until: limit(0, at: (8, 0)), deadline: "passed")])
        #expect(impact.deadlineRisks.isEmpty)
        #expect(impact.alreadyAtRisk.isEmpty)
    }

    @Test func deadlineBeforeTheEarliestWorkDay_isNotChecked() {
        // Today's work is over: the next work day is tomorrow, so a deadline this evening cannot be met any more.
        let evening = deadline("evening", on: 0, at: (19, 0))
        let impact = f.impact([f.spec(0, now: 1100), f.spec(1)], draft: f.draft(on: f.day(1), from: (10, 0), to: (11, 0)),
                              deadlines: [evening], demands: [demand("task:a", 600, until: limit(0, at: (19, 0)), deadline: "evening")],
                              earliestWorkDay: f.day(1))
        #expect(impact.deadlineRisks.isEmpty)
        #expect(impact.alreadyAtRisk.isEmpty)
    }

    // MARK: G1: collision

    @Test func g1_draftCoversTheDeadlineTime() throws {
        let impact = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (13, 30), to: (14, 30)),
                              deadlines: [deadline("d", on: 2, at: (14, 0))])
        #expect(reasons(impact) == [.collides])
    }

    @Test func g1_bufferOrTravelCoversTheDeadline() {
        // Buffer: the draft and 10 minutes around it, 13:20 to 14:40.
        let inBuffer = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (13, 30), to: (14, 30)),
                                deadlines: [deadline("d", on: 2, at: (14, 35))])
        #expect(reasons(inBuffer) == [.collides])
        let behindBuffer = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (13, 30), to: (14, 30)),
                                    deadlines: [deadline("d", on: 2, at: (14, 45))])
        #expect(reasons(behindBuffer).isEmpty)
        // Return trip: 14:30 to 14:50.
        let inTrip = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (13, 30), to: (14, 30), travel: 20),
                              deadlines: [deadline("d", on: 2, at: (14, 45))])
        #expect(reasons(inTrip) == [.collides])
    }

    @Test func g1_deadlineWithoutTime_neverCollides() {
        let impact = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (13, 30), to: (14, 30)),
                              deadlines: [deadline("d", on: 2)])
        #expect(impact.deadlineRisks.isEmpty)
    }

    @Test func g1_deadlineEventOverlapped() throws {
        // "Klausur" 10:00 to 12:00 is the deadline; the draft cuts into it although it does not touch 10:00.
        let exam = ProbeFixture.Event(id: "exam", title: "Klausur", from: 600, to: 720)
        let impact = f.impact([f.spec(2, events: [exam])], draft: f.draft(on: f.day(2), from: (11, 0), to: (12, 30)),
                              deadlines: [deadline("event:exam", on: 2, at: (10, 0), eventID: "exam")])
        #expect(reasons(impact) == [.collides])
        let clear = f.impact([f.spec(2, events: [exam])], draft: f.draft(on: f.day(2), from: (14, 0), to: (15, 0)),
                             deadlines: [deadline("event:exam", on: 2, at: (10, 0), eventID: "exam")])
        #expect(clear.deadlineRisks.isEmpty)
    }

    // MARK: G2: block without a place

    @Test func g2_blockWithoutSlot() throws {
        // The block of the deadline task has to give way and nothing else is free before the deadline.
        let events = [ProbeFixture.Event(id: "e1", from: 540, to: 605), ProbeFixture.Event(id: "e2", from: 705, to: 1080)]
        let block = ProbeFixture.Block(id: "b", taskKey: "task:a", title: "Schreiben", from: 640, to: 700,
                                       limit: limit(2, at: (12, 0)), deadlineID: "d")
        let impact = f.impact([f.spec(2, events: events, blocks: [block]), f.spec(3)],
                              draft: f.draft(on: f.day(2), from: (10, 30), to: (11, 30)),
                              deadlines: [deadline("d", on: 2, at: (12, 0))])
        #expect(impact.days[0].displacedBlocks.first?.replacement == nil)
        #expect(reasons(impact) == [.blockWithoutSlot(taskKey: "task:a")])
    }

    @Test func g2_blockWithAPlace_endangersNothing() {
        let block = ProbeFixture.Block(id: "b", taskKey: "task:a", title: "Schreiben", from: 640, to: 700,
                                       limit: limit(2, at: (17, 0)), deadlineID: "d")
        let impact = f.impact([f.spec(2, blocks: [block])], draft: f.draft(on: f.day(2), from: (10, 30), to: (11, 30)),
                              deadlines: [deadline("d", on: 2, at: (17, 0))])
        #expect(impact.days[0].displacedBlocks.first?.replacement != nil)
        #expect(impact.deadlineRisks.isEmpty)
    }

    // MARK: Cases B and C

    /// Days `first...last` after today, all with the default working hours.
    private func days(_ first: Int, _ last: Int) -> [ProbeFixture.DaySpec] { (first...last).map { f.spec($0) } }

    @Test func far_noRemainingTimeReason() throws {
        let coverage = probeCoverage(today: f.today, firstDay: f.day(30), lastDay: f.day(30), calendar: f.calendar)
        #expect(!coverage.checksRemainingTime)
        let colliding = deadline("colliding", on: 30, at: (14, 0))
        // A deadline whose effort cannot be met after the draft: the probe has no basis for it and says nothing.
        let tight = deadline("tight", on: 32)
        let impact = f.impact(days(30, 44), draft: f.draft(on: f.day(30), from: (13, 30), to: (14, 30)),
                              deadlines: [colliding, tight],
                              demands: [demand("task:a", 90000, until: limit(32), deadline: "tight")], coverage: coverage)
        #expect(impact.deadlineRisks.map(\.deadline.id) == ["colliding"])
        #expect(reasons(impact) == [.collides])
        #expect(impact.alreadyAtRisk.isEmpty)
    }

    @Test func far_deadlineBeforeTheDraft_isNotReported() {
        let coverage = probeCoverage(today: f.today, firstDay: f.day(30), lastDay: f.day(30), calendar: f.calendar)
        // The block belongs to a deadline the day before the draft; the probe starts at the draft and never reports it.
        let before = deadline("before", on: 29, at: (12, 0))
        let block = ProbeFixture.Block(id: "b", taskKey: "task:a", title: "Schreiben", from: 840, to: 900,
                                       limit: limit(29, at: (12, 0)), deadlineID: "before")
        let impact = f.impact([f.spec(30, blocks: [block])] + days(31, 44),
                              draft: f.draft(on: f.day(30), from: (14, 0), to: (15, 0)), deadlines: [before], coverage: coverage)
        #expect(impact.days[0].displacedBlocks.first?.replacement == nil)
        #expect(impact.deadlineRisks.isEmpty)
        #expect(impact.alreadyAtRisk.isEmpty)
    }
}
