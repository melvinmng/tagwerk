import Foundation
@testable import TagwerkCore

/// Builds `ProbeDay` values whose `CapacityInput` and `PlanInputDay` agree, the way the app derives both from one day plan.
/// Times in the specs are wall-clock minutes since midnight; everything in the resulting days counts elapsed minutes.
struct ProbeFixture {
    var calendar = makeCalendar()
    var today = PlanDay(year: 2026, month: 12, day: 12)
    /// Elapsed minutes since midnight of `today`.
    var nowMinutes = 540

    struct Event {
        var id: String
        var title: String = ""
        var from: Int
        var to: Int
        var busy = true
    }

    struct Block {
        var id: String
        var taskKey: String = ""
        var title: String = ""
        var from: Int
        var to: Int
        var limit: DueDate? = nil
        var deadlineID: String? = nil
    }

    struct DaySpec {
        var day: PlanDay
        var hours: WorkHours? = WorkHours(startMinutes: 540, endMinutes: 1080)
        var lunch: Range<Int>? = 720..<780
        var buffer = 10
        var events: [Event] = []
        var blocks: [Block] = []
        /// Elapsed minutes: trips of the events that exist without the draft.
        var travel: [Range<Int>] = []
        var untimed: [ProbeUntimedTask] = []
        /// Current time on this day (elapsed minutes), set for today only.
        var now: Int? = nil
    }

    struct Draft {
        var start: Date
        var end: Date
        var travelBefore = 0
        var travelAfter = 0
        var allDay = false
        var linkedTaskKey: String? = nil
        var isDeadline = false
    }

    // MARK: Dates

    func date(_ day: PlanDay, _ hour: Int, _ minute: Int = 0) -> Date {
        day.date(wallMinutes: hour * 60 + minute, calendar: calendar)
    }

    func draft(on day: PlanDay, from start: (Int, Int), to end: (Int, Int), travel: Int = 0,
               endDay: PlanDay? = nil) -> Draft {
        Draft(start: date(day, start.0, start.1), end: date(endDay ?? day, end.0, end.1), travelBefore: travel,
              travelAfter: travel)
    }

    func day(_ offset: Int) -> PlanDay { today.adding(days: offset, calendar: calendar) }

    /// A day `offset` days after today with the default working hours; the arguments override single parts.
    func spec(_ offset: Int, hours: WorkHours?? = nil, events: [Event] = [], blocks: [Block] = [], travel: [Range<Int>] = [],
              untimed: [ProbeUntimedTask] = [], lunch: Range<Int>?? = nil, now: Int? = nil) -> DaySpec {
        var result = DaySpec(day: day(offset))
        if let hours { result.hours = hours }
        if let lunch { result.lunch = lunch }
        result.events = events
        result.blocks = blocks
        result.travel = travel
        result.untimed = untimed
        result.now = now
        return result
    }

    // MARK: Days

    private func dayLength(_ day: PlanDay) -> Int { day.dayLengthMinutes(in: calendar) }

    /// The part of `start..<end` that lies on `day`, in elapsed minutes since its start.
    private func clipped(_ day: PlanDay, start: Date, end: Date) -> Range<Int>? {
        let dayStart = day.startDate(in: calendar)
        let lower = max(0, Int(start.timeIntervalSince(dayStart) / 60))
        let upper = min(dayLength(day), Int(end.timeIntervalSince(dayStart) / 60))
        return lower < upper ? lower..<upper : nil
    }

    private func calendarEvent(id: String, title: String, start: Date, end: Date, allDay: Bool = false,
                               busy: Bool = true) -> CalendarEvent {
        CalendarEvent(id: id, externalID: nil, calendarID: "work", title: title, start: start, end: end, isAllDay: allDay,
                      url: nil, isBusy: busy, version: "1")
    }

    /// One day. With `draft`, the draft is added the way the pipeline adds it: as a busy event, or as a time block when
    /// `linkedTaskKey` is set, together with its trips.
    func probeDay(_ spec: DaySpec, draft: Draft? = nil) -> ProbeDay {
        let day = spec.day
        let probeEvents = spec.events.map { event -> (CalendarEvent, ProbeEvent?) in
            let calendarEvent = calendarEvent(id: event.id, title: event.title, start: date(day, event.from / 60, event.from % 60),
                                              end: date(day, event.to / 60, event.to % 60), busy: event.busy)
            let range = clipped(day, start: calendarEvent.start, end: calendarEvent.end)
            return (calendarEvent, event.busy ? range.map { ProbeEvent(id: event.id, title: event.title, range: $0) } : nil)
        }
        var calendarEvents = probeEvents.map(\.0)
        var blockRanges = spec.blocks.map { clippedWall(day, $0.from, $0.to) }
        var travel = spec.travel
        var placement: ProbePlacement?
        if let draft {
            let range = draft.allDay ? nil : clipped(day, start: draft.start, end: draft.end)
            if draft.allDay {
                let sameDay = PlanDay(date: draft.start, calendar: calendar) == day
                if sameDay {
                    calendarEvents.append(calendarEvent(id: "probe", title: "draft", start: draft.start, end: draft.end,
                                                        allDay: true))
                    placement = ProbePlacement(range: nil, isAllDay: true, isDeadline: draft.isDeadline)
                }
            } else if let range {
                var draftTravel: [Range<Int>] = []
                if draft.linkedTaskKey == nil {
                    calendarEvents.append(calendarEvent(id: "probe", title: "draft", start: draft.start, end: draft.end))
                    let dayStart = day.startDate(in: calendar)
                    let startMinute = Int(draft.start.timeIntervalSince(dayStart) / 60)
                    let endMinute = Int(draft.end.timeIntervalSince(dayStart) / 60)
                    let before = max(0, startMinute - draft.travelBefore)..<max(0, startMinute)
                    let after = min(dayLength(day), endMinute)..<min(dayLength(day), endMinute + draft.travelAfter)
                    draftTravel = [before, after].filter { !$0.isEmpty }
                    travel += draftTravel
                } else {
                    blockRanges.append(range)
                }
                placement = ProbePlacement(range: range, travel: draftTravel, isAllDay: false,
                                           linkedTaskKey: draft.linkedTaskKey, isDeadline: draft.isDeadline)
            }
        }
        let untimedMinutes = spec.untimed.reduce(0) { $0 + $1.minutes }
        let planInput = PlanInputDay(day: day, hours: spec.hours, lunch: spec.lunch, events: calendarEvents,
                                     linkedEventIDs: [], deadlineCalendarIDs: [], blocks: blockRanges,
                                     untimedPlannedMinutes: untimedMinutes, bufferMinutes: spec.buffer, calendar: calendar,
                                     travel: travel)
        var capacityInput = CapacityInput(
            hours: planInput.elapsedHours, lunchStartMinutes: planInput.elapsedLunch?.lowerBound ?? 0,
            lunchMinutes: planInput.elapsedLunch?.count ?? 0, bufferMinutes: planInput.bufferMinutes,
            busyIntervals: planInput.eventBusy, untimedPlannedMinutes: untimedMinutes, estimatedCount: 0,
            travelIntervals: planInput.travel, blockIntervals: planInput.blocks, untimedCount: spec.untimed.count)
        capacityInput.nowMinutes = spec.now
        let blocks = zip(spec.blocks, blockRanges).map { block, range in
            ProbeBlock(id: block.id, taskKey: block.taskKey, title: block.title, range: range, limit: block.limit,
                       deadlineID: block.deadlineID)
        }
        return ProbeDay(day: day, capacityInput: capacityInput, planInput: planInput, blocks: blocks,
                        events: probeEvents.compactMap(\.1), untimed: spec.untimed, draft: placement)
    }

    private func clippedWall(_ day: PlanDay, _ from: Int, _ to: Int) -> Range<Int> {
        day.elapsedMinutes(forWallMinutes: from, calendar: calendar)..<day.elapsedMinutes(forWallMinutes: to, calendar: calendar)
    }

    /// The days without and with the draft.
    func pair(_ specs: [DaySpec], draft: Draft?) -> (before: [ProbeDay], after: [ProbeDay]) {
        (specs.map { probeDay($0) }, specs.map { probeDay($0, draft: draft) })
    }

    // MARK: Context and impact

    func context(coverage: ProbeCoverage? = nil, firstDay: PlanDay? = nil, lastDay: PlanDay? = nil,
                 deadlines: [ImportantDeadline] = [], demands: [ProbeDemand] = [],
                 earliestWorkDay: PlanDay? = nil) -> ProbeContext {
        let resolved = coverage ?? probeCoverage(today: today, firstDay: firstDay ?? today, lastDay: lastDay ?? firstDay ?? today,
                                                 calendar: calendar)
        return ProbeContext(today: today, nowMinutes: nowMinutes, earliestWorkDay: earliestWorkDay ?? today, deadlines: deadlines,
                            demands: demands, coverage: resolved, calendar: calendar)
    }

    func impact(_ specs: [DaySpec], draft: Draft?, deadlines: [ImportantDeadline] = [],
                demands: [ProbeDemand] = [], coverage: ProbeCoverage? = nil, earliestWorkDay: PlanDay? = nil) -> ProbeImpact {
        let days = pair(specs, draft: draft)
        let first = draft.map { PlanDay(date: $0.start, calendar: calendar) }
        let last = draft.map { PlanDay(date: $0.end.addingTimeInterval(-1), calendar: calendar) }
        return probeImpact(before: days.before, after: days.after,
                           context: context(coverage: coverage, firstDay: first, lastDay: last, deadlines: deadlines,
                                            demands: demands, earliestWorkDay: earliestWorkDay))
    }
}

// MARK: - Parity with the block validator

extension ProbeFixture {
    /// Whether the probe calls the block `from..<to` (wall-clock minutes) on the day `offset` days after today displaced by the
    /// draft, and whether `validate` rejects a block at the same times with `.overlapsEvent`. The validator sees the day without
    /// the block itself: it would otherwise collide with its own copy.
    func displacedAndRejected(from: Int, to: Int, travel: Int, onDay offset: Int = 2,
                              draftFrom: (Int, Int) = (13, 30), draftTo: (Int, Int) = (14, 30),
                              base: DaySpec? = nil) -> (displaced: Bool, rejectedAsOverlap: Bool) {
        let day = self.day(offset)
        let draft = self.draft(on: day, from: draftFrom, to: draftTo, travel: travel)
        let block = Block(id: "b", taskKey: "local:b", title: "Block", from: from, to: to)
        let daySpec = base ?? spec(offset)
        var withBlock = daySpec
        withBlock.blocks = [block]
        let impact = self.impact([withBlock], draft: draft)
        let displaced = impact.days.first?.displacedBlocks.contains { $0.block.id == "b" } ?? false

        let planInput = probeDay(daySpec, draft: draft).planInput
        let task = PlanInputTask(id: "local:b", source: .local, title: "Block", due: nil, priority: nil, minutes: to - from,
                                 important: false, plannedDay: nil, anchor: nil)
        let input = PlanInput(scope: .day, days: [planInput], tasks: [task], today: today, nowMinutes: nowMinutes,
                              timeZoneID: calendar.timeZone.identifier, defaultTaskMinutes: 30)
        func text(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        let output = PlanOutput.day(DayPlanOutput(
            blocks: [PlanBlock(taskId: "local:b", start: text(from), minutes: to - from, reason: "r")],
            unscheduled: [], risks: [], estimates: []))
        let reasons = validate(output, input: input).violations.map(\.reason)
        return (displaced, reasons.contains(PlanViolation.Reason.overlapsEvent))
    }
}

// MARK: - Fixture tp1

/// The example of mockup TP1: today is Saturday 12 December 2026, 9:00; the draft "Zahnarzt" takes Thursday 13:30–14:30
/// with 20 minutes of travel each way.
struct Tp1 {
    let fixture = ProbeFixture()
    let specs: [ProbeFixture.DaySpec]
    let draft: ProbeFixture.Draft
    let deadline: ImportantDeadline
    let demands: [ProbeDemand]

    var thursday: PlanDay { fixture.day(5) }
    var friday: PlanDay { fixture.day(6) }
    static let deadlineLimit = DueDate(year: 2026, month: 12, day: 18, hour: 12, minute: 0)

    init(demandMinutes: [Int] = [240, 210], draftOffset: Int = 5, draftFrom: (Int, Int) = (13, 30)) {
        let fixture = self.fixture
        let calendar = fixture.calendar
        var specs: [ProbeFixture.DaySpec] = []
        for offset in 0...18 {
            let day = fixture.day(offset)
            var spec = ProbeFixture.DaySpec(day: day)
            let weekday = day.weekday(in: calendar)
            if weekday == 1 || weekday == 7 { spec.hours = nil }
            switch offset {
            case 0: spec.now = fixture.nowMinutes
            case 2, 3: spec.events = [.init(id: "all-day-meeting-\(offset)", title: "Konferenz", from: 540, to: 1080)]
            case 4: spec.events = [.init(id: "workshop", title: "Workshop", from: 540, to: 990)]
            case 5:
                spec.events = [.init(id: "jour-fixe", title: "Jour fixe", from: 540, to: 585)]
                spec.blocks = [
                    .init(id: "block-kapitel", taskKey: "task:kapitel", title: "Kapitel 3 überarbeiten", from: 840, to: 960,
                          limit: Tp1.deadlineLimit, deadlineID: "event:abgabe"),
                    .init(id: "block-mail", taskKey: "task:mail", title: "Mail an Prüfungsamt", from: 990, to: 1020)
                ]
                spec.untimed = [
                    ProbeUntimedTask(taskKey: "task:a", title: "Quellen sichten", minutes: 75),
                    ProbeUntimedTask(taskKey: "task:b", title: "Rechnung prüfen", minutes: 60),
                    ProbeUntimedTask(taskKey: "task:c", title: "Termine abstimmen", minutes: 60),
                    ProbeUntimedTask(taskKey: "task:foto", title: "Bewerbungsfoto aussuchen", minutes: 45)
                ]
            default: break
            }
            specs.append(spec)
        }
        self.specs = specs
        let day = fixture.day(draftOffset)
        self.draft = fixture.draft(on: day, from: draftFrom, to: (draftFrom.0 + 1, draftFrom.1), travel: 20)
        let friday = fixture.day(6)
        self.deadline = ImportantDeadline(id: "event:abgabe", title: "Abgabe Seminararbeit", day: friday,
                                          time: fixture.date(friday, 12), kind: .markedEvent, taskID: nil, eventID: "abgabe")
        self.demands = demandMinutes.enumerated().map { index, minutes in
            ProbeDemand(taskKey: index == 0 ? "task:kapitel" : "task:extra\(index)", title: "Seminararbeit \(index)",
                        minutes: minutes, limit: Tp1.deadlineLimit, deadlineID: "event:abgabe")
        }
    }

    func impact() -> ProbeImpact {
        fixture.impact(specs, draft: draft, deadlines: [deadline], demands: demands)
    }
}
