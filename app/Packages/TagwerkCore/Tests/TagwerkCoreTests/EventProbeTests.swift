import Foundation
import Testing
@testable import TagwerkCore

/// What a draft event costs: capacity, overlaps, displaced blocks, tasks without a block (design sections 6 and 7).
struct EventProbeTests {
    let f = ProbeFixture()

    private func onlyDay(_ impact: ProbeImpact, _ offset: Int) -> ProbeImpact.Day? {
        impact.days.first { $0.day == f.day(offset) }
    }

    // MARK: Capacity comes from `capacity(_:)` (AK5)

    private struct Case {
        var name: String
        var specs: [ProbeFixture.DaySpec]
        var draft: ProbeFixture.Draft
    }

    private func capacityCases() -> [Case] {
        let monday = f.day(2), tuesday = f.day(3)
        let hours = WorkHours(startMinutes: 540, endMinutes: 1080)
        let block = ProbeFixture.Block(id: "block", taskKey: "task:x", title: "Schreiben", from: 840, to: 900)
        let event = ProbeFixture.Event(id: "meeting", title: "Meeting", from: 600, to: 660)
        return [
            Case(name: "day off", specs: [f.spec(2, hours: .some(nil))], draft: f.draft(on: monday, from: (10, 0), to: (11, 0))),
            Case(name: "outside the working hours", specs: [f.spec(2)], draft: f.draft(on: monday, from: (19, 0), to: (20, 0))),
            Case(name: "partly outside", specs: [f.spec(2)], draft: f.draft(on: monday, from: (17, 30), to: (18, 30))),
            Case(name: "inside the lunch break", specs: [f.spec(2)], draft: f.draft(on: monday, from: (12, 15), to: (12, 45))),
            Case(name: "on a block", specs: [f.spec(2, blocks: [block])], draft: f.draft(on: monday, from: (14, 30), to: (15, 30))),
            Case(name: "on an event", specs: [f.spec(2, events: [event])], draft: f.draft(on: monday, from: (10, 30), to: (11, 30))),
            Case(name: "over midnight", specs: [f.spec(2), f.spec(3)],
                 draft: f.draft(on: monday, from: (23, 0), to: (1, 0), endDay: tuesday)),
            Case(name: "with travel", specs: [f.spec(2)], draft: f.draft(on: monday, from: (13, 30), to: (14, 30), travel: 20)),
            Case(name: "today with the current time", specs: [f.spec(0, hours: .some(hours), now: 600)],
                 draft: f.draft(on: f.day(0), from: (13, 0), to: (14, 0))),
            Case(name: "all day", specs: [f.spec(2)], draft: { var draft = f.draft(on: monday, from: (0, 0), to: (0, 0), endDay: tuesday)
                draft.allDay = true; return draft }()),
            Case(name: "recognised as a time block", specs: [f.spec(2)], draft: { var draft = f.draft(on: monday, from: (10, 0), to: (11, 0))
                draft.linkedTaskKey = "task:y"; return draft }()),
            Case(name: "empty day", specs: [f.spec(2)], draft: f.draft(on: monday, from: (10, 0), to: (11, 0)))
        ]
    }

    @Test func capacity_isTheResultOfCapacity() {
        let cases = capacityCases()
        #expect(cases.count >= 12)
        for item in cases {
            let days = f.pair(item.specs, draft: item.draft)
            let impact = probeImpact(before: days.before, after: days.after,
                                     context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
            #expect(impact.days.count == item.specs.count, "\(item.name)")
            for (index, day) in impact.days.enumerated() {
                #expect(day.before == capacity(days.before[index].capacityInput), "\(item.name): before")
                #expect(day.after == capacity(days.after[index].capacityInput), "\(item.name): after")
            }
        }
    }

    @Test func tp1_freeTimeBeforeAndAfter() throws {
        let impact = Tp1().impact()
        let thursday = try #require(onlyDay(impact, 5))
        #expect(thursday.before.freeMinutes == 275)
        #expect(thursday.before.availableMinutes == 425)
        #expect(thursday.after.freeMinutes == 225)
        #expect(thursday.after.availableMinutes == 325)
        #expect(thursday.after.breakdown.travelMinutes == 40)
        #expect(thursday.after.breakdown.eventMinutes == 115)
        #expect(thursday.after.plannedMinutes == 100)
    }

    // MARK: Overlapped events and displaced blocks

    @Test func tp1_displacedBlock() throws {
        let tp1 = Tp1()
        let thursday = try #require(onlyDay(tp1.impact(), 5))
        #expect(thursday.overlappedEvents.isEmpty)
        let displaced = try #require(thursday.displacedBlocks.first)
        #expect(thursday.displacedBlocks.count == 1)
        #expect(displaced.block.title == "Kapitel 3 überarbeiten")
        #expect(displaced.overlapMinutes == 50)
        // 9:55 to 11:55: the first stretch that holds the whole block, before the draft and the lunch break.
        #expect(displaced.replacement == ProbeSlot(day: tp1.thursday, range: 595..<715))
        #expect(!thursday.displacedBlocks.contains { $0.block.id == "block-mail" })
    }

    @Test func displaced_matchesTheValidatorRule() {
        // With 20 minutes of travel the collision area is 13:10 to 14:50.
        let withTravel: [(String, Int, Int)] = [
            ("well before", 660, 720), ("adjacent before", 780, 790), ("touches the trip", 780, 795),
            ("inside the trip", 792, 805), ("inside the draft", 820, 840), ("touches the return trip", 885, 930),
            ("adjacent after", 890, 930), ("well after", 900, 960)
        ]
        for (name, from, to) in withTravel {
            let result = f.displacedAndRejected(from: from, to: to, travel: 20)
            #expect(result.displaced == result.rejectedAsOverlap, "with travel: \(name)")
        }
        #expect(f.displacedAndRejected(from: 820, to: 840, travel: 20).displaced)
        #expect(!f.displacedAndRejected(from: 890, to: 930, travel: 20).displaced)

        // Without travel only the buffer of 10 minutes widens the draft: 13:20 to 14:40.
        let bufferOnly: [(String, Int, Int, Bool)] = [
            ("inside the buffer after", 875, 900, true), ("adjacent to the buffer after", 880, 900, false),
            ("inside the buffer before", 780, 805, true), ("adjacent to the buffer before", 780, 800, false)
        ]
        for (name, from, to, expected) in bufferOnly {
            let result = f.displacedAndRejected(from: from, to: to, travel: 0)
            #expect(result.displaced == result.rejectedAsOverlap, "buffer only: \(name)")
            #expect(result.displaced == expected, "buffer only: \(name)")
        }
    }

    @Test func replacement_onALaterDay() throws {
        // Monday has no stretch of 60 minutes left once the block gives way; Tuesday is free.
        let block = ProbeFixture.Block(id: "b", taskKey: "task:b", title: "Schreiben", from: 640, to: 700)
        let events = [ProbeFixture.Event(id: "early", from: 540, to: 615), ProbeFixture.Event(id: "late", from: 705, to: 1080)]
        let draft = f.draft(on: f.day(2), from: (10, 30), to: (11, 30))
        let impact = f.impact([f.spec(2, events: events, blocks: [block]), f.spec(3)], draft: draft)
        let displaced = try #require(onlyDay(impact, 2)?.displacedBlocks.first)
        #expect(displaced.overlapMinutes == 60)
        #expect(displaced.replacement == ProbeSlot(day: f.day(3), range: 540..<600))
    }

    @Test func replacement_missingBeforeTheLimit() throws {
        // Today at 9:00: the block has to be done by 16:00 but the only stretch of 60 minutes starts at 16:30.
        let today = f.today
        let limit = DueDate(year: 2026, month: 12, day: 12, hour: 16, minute: 0)
        let block = ProbeFixture.Block(id: "b", taskKey: "task:b", title: "Schreiben", from: 600, to: 660, limit: limit)
        let events = [ProbeFixture.Event(id: "long", from: 540, to: 980)]
        let draft = f.draft(on: today, from: (10, 30), to: (11, 30))
        let impact = f.impact([f.spec(0, events: events, blocks: [block], now: 540), f.spec(1), f.spec(2)], draft: draft)
        let displaced = try #require(onlyDay(impact, 0)?.displacedBlocks.first)
        #expect(displaced.replacement == nil)
    }

    @Test func replacement_notInThePast() throws {
        // It is 14:00. The stretch 9:00 to 11:00 lies behind us; the block goes to 15:00.
        var fixture = f
        fixture.nowMinutes = 840
        let block = ProbeFixture.Block(id: "b", taskKey: "task:b", title: "Schreiben", from: 1020, to: 1065)
        let events = [ProbeFixture.Event(id: "long", from: 670, to: 890)]
        let draft = fixture.draft(on: fixture.today, from: (17, 40), to: (18, 40))
        let impact = fixture.impact([f.spec(0, events: events, blocks: [block], now: 840)], draft: draft)
        let displaced = try #require(impact.days.first?.displacedBlocks.first)
        #expect(displaced.replacement == ProbeSlot(day: fixture.today, range: 900..<945))
    }

    @Test func replacement_doesNotUseTheSameStretchTwice() throws {
        let blocks = [
            ProbeFixture.Block(id: "b1", taskKey: "task:1", title: "Eins", from: 810, to: 840),
            ProbeFixture.Block(id: "b2", taskKey: "task:2", title: "Zwei", from: 840, to: 870)
        ]
        let draft = f.draft(on: f.day(2), from: (13, 30), to: (14, 30))
        let impact = f.impact([f.spec(2, blocks: blocks)], draft: draft)
        let displaced = try #require(onlyDay(impact, 2)?.displacedBlocks)
        #expect(displaced.count == 2)
        let slots = displaced.compactMap(\.replacement)
        #expect(slots.count == 2)
        #expect(!slots[0].range.overlaps(slots[1].range))
    }

    @Test func overlappedEvents_ignoreTheBuffer() throws {
        let draft = f.draft(on: f.day(2), from: (13, 30), to: (14, 30))
        let touching = f.impact([f.spec(2, events: [.init(id: "e", title: "Kurz", from: 780, to: 805)])], draft: draft)
        #expect(touching.days[0].overlappedEvents.isEmpty)
        let overlapping = f.impact([f.spec(2, events: [.init(id: "e", title: "Lang", from: 780, to: 815)])], draft: draft)
        #expect(overlapping.days[0].overlappedEvents.map(\.id) == ["e"])
    }

    @Test func overlappedEvents_ignoreEventsThatAreNotBusy() throws {
        let draft = f.draft(on: f.day(2), from: (13, 30), to: (14, 30))
        let impact = f.impact([f.spec(2, events: [.init(id: "e", title: "Frei", from: 800, to: 860, busy: false)])], draft: draft)
        #expect(impact.days[0].overlappedEvents.isEmpty)
    }

    // MARK: Edge cases

    @Test func allDayDraft_changesNothing() {
        var draft = f.draft(on: f.day(2), from: (0, 0), to: (0, 0), endDay: f.day(3))
        draft.allDay = true
        let block = ProbeFixture.Block(id: "b", taskKey: "task:b", title: "Schreiben", from: 600, to: 660)
        let impact = f.impact([f.spec(2, events: [.init(id: "e", from: 600, to: 660)], blocks: [block],
                                    untimed: [ProbeUntimedTask(taskKey: "task:u", title: "Aufgabe", minutes: 60)])], draft: draft)
        for day in impact.days {
            #expect(day.before == day.after)
            #expect(day.overlappedEvents.isEmpty)
            #expect(day.displacedBlocks.isEmpty)
            #expect(day.newlyUnfitting.isEmpty)
        }
        #expect(impact.days[0].notes == [.allDay])
        #expect(!impact.hasConsequences)
    }

    @Test func overMidnight_twoDays() throws {
        let draft = f.draft(on: f.day(2), from: (23, 0), to: (1, 0), endDay: f.day(3))
        let days = f.pair([f.spec(2), f.spec(3)], draft: draft)
        let minutes = days.after.compactMap { $0.draft?.range?.count }.reduce(0, +)
        #expect(minutes == 120)
        let impact = probeImpact(before: days.before, after: days.after, context: f.context(firstDay: f.day(2), lastDay: f.day(3)))
        #expect(impact.days.count == 2)
        #expect(impact.days.allSatisfy { $0.notes.contains(.outsideWorkHours) })
    }

    @Test func overMidnight_overlapsEventsOfBothDays() throws {
        let draft = f.draft(on: f.day(2), from: (23, 0), to: (1, 0), endDay: f.day(3))
        let late = ProbeFixture.Event(id: "late", from: 1380, to: 1430)
        let early = ProbeFixture.Event(id: "early", from: 0, to: 30)
        let impact = f.impact([f.spec(2, events: [late]), f.spec(3, events: [early])], draft: draft)
        #expect(impact.days[0].overlappedEvents.map(\.id) == ["late"])
        #expect(impact.days[1].overlappedEvents.map(\.id) == ["early"])
    }

    @Test func notes_dayOff_outside_insideLunch_inThePast() throws {
        // Day off: no capacity is lost, yet the overlap with an event is still shown.
        let events = [ProbeFixture.Event(id: "e", from: 630, to: 690)]
        let dayOff = f.impact([f.spec(2, hours: .some(nil), events: events)], draft: f.draft(on: f.day(2), from: (10, 0), to: (11, 0)))
        #expect(dayOff.days[0].notes.contains(.dayOff))
        #expect(dayOff.days[0].overlappedEvents.map(\.id) == ["e"])

        // Outside the working hours: nothing is lost; a draft that reaches into them is not "outside".
        let outside = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (19, 0), to: (20, 0)))
        #expect(outside.days[0].notes == [.outsideWorkHours])
        #expect(outside.days[0].before == outside.days[0].after)
        let partly = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (17, 30), to: (18, 30)))
        #expect(!partly.days[0].notes.contains(.outsideWorkHours))
        #expect(partly.days[0].after.freeMinutes < partly.days[0].before.freeMinutes)

        // Inside the lunch break: no buffer, no cost.
        let lunch = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (12, 15), to: (12, 45)))
        #expect(lunch.days[0].notes == [.insideLunch])
        #expect(lunch.days[0].before == lunch.days[0].after)

        // In the past: the draft starts before the current time of today.
        var fixture = f
        fixture.nowMinutes = 840
        let past = fixture.impact([f.spec(0, now: 840)], draft: fixture.draft(on: fixture.today, from: (10, 0), to: (11, 0)))
        #expect(past.days[0].notes.contains(.inThePast))
        let later = fixture.impact([f.spec(0, now: 840)], draft: fixture.draft(on: fixture.today, from: (15, 0), to: (16, 0)))
        #expect(!later.days[0].notes.contains(.inThePast))
    }

    @Test func notes_isDeadline() {
        var draft = f.draft(on: f.day(2), from: (10, 0), to: (11, 0))
        draft.isDeadline = true
        #expect(f.impact([f.spec(2)], draft: draft).days[0].notes == [.isDeadline])
    }

    @Test func becameBlock_countsAsLoad() throws {
        var draft = f.draft(on: f.day(2), from: (10, 0), to: (11, 0))
        draft.linkedTaskKey = "task:y"
        // A block of the day that lies under the draft is not displaced by it: the draft is a block itself.
        let block = ProbeFixture.Block(id: "b", taskKey: "task:b", title: "Schreiben", from: 630, to: 690)
        let impact = f.impact([f.spec(2, blocks: [block])], draft: draft)
        let day = impact.days[0]
        #expect(day.notes == [.becameBlock])
        #expect(day.displacedBlocks.isEmpty)
        #expect(day.after.plannedMinutes > day.before.plannedMinutes)
        #expect(day.after.availableMinutes == day.before.availableMinutes)
    }

    @Test func mismatchedDayLists_giveAnEmptyImpact() {
        let days = f.pair([f.spec(2), f.spec(3)], draft: f.draft(on: f.day(2), from: (10, 0), to: (11, 0)))
        let impact = probeImpact(before: days.before, after: [days.after[0]], context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        #expect(impact.days.isEmpty)
        #expect(impact.deadlineRisks.isEmpty)
        #expect(impact.alreadyAtRisk.isEmpty)
        #expect(!impact.hasConsequences)
        let other = probeImpact(before: days.before, after: [days.after[0], f.probeDay(f.spec(4))],
                                context: f.context(firstDay: f.day(2), lastDay: f.day(2)))
        #expect(other.days.isEmpty)
    }

    // MARK: Tasks without a block

    private func task(_ key: String, _ minutes: Int) -> ProbeUntimedTask {
        ProbeUntimedTask(taskKey: key, title: key, minutes: minutes)
    }

    @Test func tp1_unfittingTask() throws {
        let thursday = try #require(onlyDay(Tp1().impact(), 5))
        #expect(thursday.after.untimedOverflowMinutes == 15)
        #expect(thursday.before.untimedOverflowMinutes == 0)
        #expect(thursday.newlyUnfitting.map(\.title) == ["Bewerbungsfoto aussuchen"])
        #expect(thursday.newlyUnfitting.map(\.minutes) == [45])
    }

    @Test func unfitting_sumCoversTheOverflow() {
        // Ten lists of tasks that fit into an empty Monday (480 minutes free); the draft grows from 30 to 300 minutes.
        for seed in 1...10 {
            let count = 3 + seed % 5
            let tasks = (0..<count).map { task("task:\(seed)-\($0)", 15 * ((seed * 7 + $0 * 5) % 4 + 1)) }
            #expect(tasks.reduce(0) { $0 + $1.minutes } <= 480)
            for length in stride(from: 30, through: 300, by: 90) {
                var draft = f.draft(on: f.day(2), from: (9, 0), to: (9, 0))
                draft.end = draft.start.addingTimeInterval(TimeInterval(length * 60))
                let impact = f.impact([f.spec(2, untimed: tasks)], draft: draft)
                let day = impact.days[0]
                let growth = day.after.untimedOverflowMinutes - day.before.untimedOverflowMinutes
                #expect(day.newlyUnfitting.reduce(0) { $0 + $1.minutes } >= growth, "seed \(seed), \(length) min")
                if day.after.untimedOverflowMinutes == 0 { #expect(day.newlyUnfitting.isEmpty, "seed \(seed), \(length) min") }
            }
        }
    }

    @Test func unfitting_onlyTasksThatFitBefore() {
        // 600 minutes of tasks on 480 free: the last one did not fit before either.
        let before = f.impact([f.spec(2, untimed: [task("a", 200), task("b", 200), task("c", 200)])],
                              draft: f.draft(on: f.day(2), from: (15, 0), to: (15, 30)))
        #expect(before.days[0].before.untimedOverflowMinutes > 0)
        #expect(!before.days[0].newlyUnfitting.map(\.taskKey).contains("c"))

        // A draft that takes 150 minutes: now "b" does not fit any more, and only it is new.
        var draft = f.draft(on: f.day(2), from: (9, 0), to: (9, 0))
        draft.end = draft.start.addingTimeInterval(TimeInterval(120 * 60))
        let grown = f.impact([f.spec(2, untimed: [task("a", 200), task("b", 200), task("c", 200)])], draft: draft)
        #expect(grown.days[0].newlyUnfitting.map(\.taskKey) == ["b"])
    }

    @Test func unfitting_overflowGrowsWithoutNewTask_whenTheDayOverflowedBefore() {
        // 600 minutes of tasks on 480 free: "c" did not fit before. A 50-minute draft (with buffer) lets the overflow grow,
        // but "a" and "b" still fit, so no task is newly unfitting; only the total from `capacity` shows the growth (AK8).
        let tasks = [task("a", 200), task("b", 200), task("c", 200)]
        let impact = f.impact([f.spec(2, untimed: tasks)], draft: f.draft(on: f.day(2), from: (9, 0), to: (9, 30)))
        let day = impact.days[0]
        #expect(day.before.untimedOverflowMinutes > 0)
        #expect(day.after.untimedOverflowMinutes > day.before.untimedOverflowMinutes)
        #expect(day.newlyUnfitting.isEmpty)
        #expect(impact.score.addedOverflowMinutes == day.after.untimedOverflowMinutes - day.before.untimedOverflowMinutes)
        #expect(impact.hasConsequences)
    }

    @Test func unfitting_nothingWhenTheTasksStillFit() {
        let impact = f.impact([f.spec(2, untimed: [task("a", 60)])], draft: f.draft(on: f.day(2), from: (10, 0), to: (11, 0)))
        #expect(impact.days[0].newlyUnfitting.isEmpty)
    }

    @Test func unfitting_today_usesTheRemainingTime() {
        // 14:00: 240 minutes of the working day remain. The draft keeps 80 of them: two tasks of 120 do not both fit any more.
        var fixture = f
        fixture.nowMinutes = 840
        let tasks = [task("a", 120), task("b", 120)]
        let impact = fixture.impact([f.spec(0, untimed: tasks, now: 840)],
                                    draft: fixture.draft(on: fixture.today, from: (15, 0), to: (16, 0)))
        #expect(impact.days[0].before.untimedOverflowMinutes == 0)
        #expect(impact.days[0].newlyUnfitting.map(\.taskKey) == ["b"])
    }

    @Test func unfitting_dayOff_hasNone() {
        let impact = f.impact([f.spec(2, hours: .some(nil), untimed: [task("a", 600)])],
                              draft: f.draft(on: f.day(2), from: (10, 0), to: (11, 0)))
        #expect(impact.days[0].newlyUnfitting.isEmpty)
    }

    // MARK: Score

    @Test func score_isLexicographic() {
        #expect(ProbeScore(newDeadlineRisks: 0, displacedBlockMinutes: 500, overlappedEvents: 9, addedOverflowMinutes: 500,
                           lostFreeMinutes: 500) < ProbeScore(newDeadlineRisks: 1))
        #expect(ProbeScore(displacedBlockMinutes: 49, overlappedEvents: 3) < ProbeScore(displacedBlockMinutes: 50))
        #expect(ProbeScore(overlappedEvents: 1) < ProbeScore(overlappedEvents: 2))
        #expect(ProbeScore(addedOverflowMinutes: 10, lostFreeMinutes: 500) < ProbeScore(addedOverflowMinutes: 15))
        #expect(ProbeScore(lostFreeMinutes: 20) < ProbeScore(lostFreeMinutes: 30))
        #expect(!(ProbeScore(lostFreeMinutes: 30) < ProbeScore(lostFreeMinutes: 30)))
    }

    @Test func tp1_score() {
        let impact = Tp1().impact()
        #expect(impact.score == ProbeScore(newDeadlineRisks: 1, displacedBlockMinutes: 50, overlappedEvents: 0,
                                           addedOverflowMinutes: 15, lostFreeMinutes: 50))
        #expect(impact.hasConsequences)
    }

    @Test func noConsequences_whenOnlyFreeTimeIsLost() {
        var specs = [f.spec(2)]
        specs[0].buffer = 0
        let impact = f.impact(specs, draft: f.draft(on: f.day(2), from: (10, 0), to: (10, 30)))
        #expect(impact.score == ProbeScore(lostFreeMinutes: 30))
        #expect(!impact.hasConsequences)
        // With the buffer of 10 minutes on both sides the same draft costs 50 minutes of free time.
        let buffered = f.impact([f.spec(2)], draft: f.draft(on: f.day(2), from: (10, 0), to: (10, 30)))
        #expect(buffered.score == ProbeScore(lostFreeMinutes: 50))
        #expect(!buffered.hasConsequences)
    }

    @Test func hasConsequences_countsEachKindExceptLostFreeTime() {
        let overlapped = f.impact([f.spec(2, events: [.init(id: "e", from: 600, to: 660)])],
                                  draft: f.draft(on: f.day(2), from: (10, 30), to: (11, 30)))
        #expect(overlapped.score.overlappedEvents == 1)
        #expect(overlapped.hasConsequences)
    }

    // MARK: Daylight-saving changes (AK24)

    @Test func dst_springForward() throws {
        // 28 March 2027: 2:00 to 3:00 does not exist, so 10:00 is the 540th minute of the day.
        var fixture = f
        fixture.today = PlanDay(year: 2027, month: 3, day: 20)
        let offset = 8
        let day = fixture.day(offset)
        #expect(day == PlanDay(year: 2027, month: 3, day: 28))
        let block = ProbeFixture.Block(id: "b", taskKey: "task:b", title: "Schreiben", from: 600, to: 660)
        let draft = fixture.draft(on: day, from: (10, 0), to: (11, 0))
        let days = fixture.pair([fixture.spec(offset, blocks: [block])], draft: draft)
        let impact = probeImpact(before: days.before, after: days.after, context: fixture.context(firstDay: day, lastDay: day))
        let displaced = try #require(impact.days.first?.displacedBlocks.first)
        #expect(displaced.block.range == 540..<600)
        #expect(displaced.overlapMinutes == 60)
        #expect(impact.days[0].before == capacity(days.before[0].capacityInput))
        #expect(impact.days[0].after == capacity(days.after[0].capacityInput))
        let result = fixture.displacedAndRejected(from: 600, to: 660, travel: 0, onDay: offset, draftFrom: (10, 0), draftTo: (11, 0))
        #expect(result.displaced && result.rejectedAsOverlap)
        for (from, to) in [(540, 590), (665, 700), (600, 660), (630, 700)] {
            let other = fixture.displacedAndRejected(from: from, to: to, travel: 0, onDay: offset, draftFrom: (10, 0), draftTo: (11, 0))
            #expect(other.displaced == other.rejectedAsOverlap, "\(from)..<\(to)")
        }
    }

    @Test func dst_fallBack() throws {
        // 31 October 2027: the hour from 2:00 to 3:00 happens twice, so a draft from 1:30 to 3:30 lasts 180 minutes.
        var fixture = f
        fixture.today = PlanDay(year: 2027, month: 10, day: 23)
        let offset = 8
        let day = fixture.day(offset)
        #expect(day == PlanDay(year: 2027, month: 10, day: 31))
        var night = fixture.spec(offset, hours: .some(WorkHours(startMinutes: 60, endMinutes: 540)))
        night.lunch = nil
        let draft = fixture.draft(on: day, from: (1, 30), to: (3, 30))
        let days = fixture.pair([night], draft: draft)
        #expect(days.after[0].draft?.range == 90..<270)
        #expect(days.after[0].draft?.range?.count == 180)
        let impact = probeImpact(before: days.before, after: days.after, context: fixture.context(firstDay: day, lastDay: day))
        #expect(impact.days[0].before == capacity(days.before[0].capacityInput))
        #expect(impact.days[0].after == capacity(days.after[0].capacityInput))
        // The draft with 10 minutes of buffer on each side takes 200 elapsed minutes of the working time.
        #expect(impact.days[0].after.breakdown.eventMinutes == 200)
        #expect(impact.days[0].before.freeMinutes - impact.days[0].after.freeMinutes == 200)
        // Blocks after the repeated hour (wall-clock 3:15 is the 255th minute): the same rule as the validator applies.
        for (from, to, expected) in [(195, 240, true), (210, 240, true), (240, 285, false), (300, 345, false)] {
            let result = fixture.displacedAndRejected(from: from, to: to, travel: 0, onDay: offset, draftFrom: (1, 30), draftTo: (3, 30),
                                                      base: night)
            #expect(result.displaced == result.rejectedAsOverlap, "\(from)..<\(to)")
            #expect(result.displaced == expected, "\(from)..<\(to)")
        }
    }

    // MARK: Determinism

    @Test func impact_isDeterministic() {
        let tp1 = Tp1()
        let days = tp1.fixture.pair(tp1.specs, draft: tp1.draft)
        let context = tp1.fixture.context(firstDay: tp1.thursday, lastDay: tp1.thursday, deadlines: [tp1.deadline],
                                          demands: tp1.demands)
        let first = probeImpact(before: days.before, after: days.after, context: context)
        let second = probeImpact(before: days.before, after: days.after, context: context)
        let shuffled = probeImpact(before: days.before.reversed(), after: days.after.reversed(), context: context)
        #expect(first == second)
        #expect(first == shuffled)
        #expect(!first.days.isEmpty)
    }

    @Test func deadlineBeforeToday_isNotChecked() {
        let yesterday = ImportantDeadline(id: "old", title: "old", day: f.day(-1), time: nil, kind: .priorityOne, taskID: nil,
                                          eventID: nil)
        let impact = f.impact([f.spec(0, now: 540), f.spec(1)], draft: f.draft(on: f.day(1), from: (10, 0), to: (11, 0)),
                              deadlines: [yesterday],
                              demands: [ProbeDemand(taskKey: "task:a", title: "a", minutes: 600,
                                                    limit: DueDate(year: 2026, month: 12, day: 11), deadlineID: "old")])
        #expect(impact.deadlineRisks.isEmpty)
        #expect(impact.alreadyAtRisk.isEmpty)
    }
}
