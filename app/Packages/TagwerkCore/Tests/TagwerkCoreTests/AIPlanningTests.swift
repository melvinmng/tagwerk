import Foundation
import Testing
@testable import TagwerkCore

struct AIPlanningTests {
    let calendar = makeCalendar()
    let today = PlanDay(year: 2026, month: 11, day: 18)
    let tomorrow = PlanDay(year: 2026, month: 11, day: 19)
    /// 10:00 on `today`.
    let nowMinutes = 600

    func event(_ title: String, _ startHour: Int, _ startMinute: Int = 0, to endHour: Int, _ endMinute: Int = 0,
               on day: PlanDay? = nil, busy: Bool = true, calendarID: String = "work") -> CalendarEvent {
        let day = day ?? today
        return CalendarEvent(id: title, externalID: nil, calendarID: calendarID, title: title,
                             start: instant(day.year, day.month, day.day, startHour, startMinute),
                             end: instant(day.year, day.month, day.day, endHour, endMinute),
                             isAllDay: false, url: nil, isBusy: busy, version: "1")
    }

    func planDay(_ day: PlanDay, hours: WorkHours? = WorkHours(startMinutes: 540, endMinutes: 1080),
                 lunch: Range<Int>? = 720..<780, events: [CalendarEvent] = [], blocks: [Range<Int>] = [],
                 lessAvailable: Int = 0, planned: Int = 0, counted: [String: Int] = [:]) -> PlanInputDay {
        var result = PlanInputDay(day: day, hours: hours, lunch: lunch, events: events, linkedEventIDs: [],
                                  deadlineCalendarIDs: [], blocks: blocks, untimedPlannedMinutes: planned, bufferMinutes: 10,
                                  calendar: calendar, countedTaskMinutes: counted)
        // Shortcut for tests of the load rules: takes working time away without an event or a trip.
        result.availableMinutes = max(0, result.availableMinutes - lessAvailable)
        return result
    }

    func task(_ name: String, due: DueDate? = nil, minutes: Int? = 60, plannedDay: PlanDay? = nil,
              anchor: DueDate? = nil) -> PlanInputTask {
        PlanInputTask(id: "local:\(name)", source: .local, title: name, due: due, priority: nil, minutes: minutes,
                      important: false, plannedDay: plannedDay, anchor: anchor)
    }

    func input(scope: PlanScope = .day, days: [PlanInputDay]? = nil, tasks: [PlanInputTask]) -> PlanInput {
        PlanInput(scope: scope, days: days ?? [planDay(today)], tasks: tasks, today: today, nowMinutes: nowMinutes,
                  timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30)
    }

    func block(_ name: String, _ start: String, _ minutes: Int = 60) -> PlanBlock {
        PlanBlock(taskId: "local:\(name)", start: start, minutes: minutes, reason: "r")
    }

    func dayOutput(_ blocks: [PlanBlock]) -> PlanOutput {
        .day(DayPlanOutput(blocks: blocks, unscheduled: [], risks: [], estimates: []))
    }

    func acceptedBlocks(_ output: PlanOutput) -> [String] {
        guard case .day(let plan) = output else { return [] }
        return plan.blocks.map(\.taskId)
    }

    func acceptedAssignments(_ output: PlanOutput) -> [String] {
        guard case .period(let plan) = output else { return [] }
        return plan.assignments.map(\.taskId)
    }

    // MARK: Day blocks

    @Test func validate_validBlock_accepted() {
        let result = validate(dayOutput([block("a", "14:00")]), input: input(tasks: [task("a")]))
        #expect(acceptedBlocks(result.accepted) == ["local:a"])
        #expect(result.violations.isEmpty)
    }

    @Test func validate_coveredEffortDoesNotOccupyAnOtherwiseFreeSlot() {
        var covered = task("covered")
        covered.remainingMinutes = 0
        var short = task("short")
        short.remainingMinutes = 5
        let output = dayOutput([block("covered", "14:00"), block("short", "14:00", 15), block("unknown", "15:00")])
        let result = validate(output, input: input(tasks: [covered, short, task("unknown", minutes: nil)]))
        #expect(acceptedBlocks(result.accepted) == ["local:short", "local:unknown"])
        #expect(result.violations == [PlanViolation(taskId: "local:covered", reason: .noRemainingEffort)])
    }

    @Test func validate_rechecksTheNetEffortBeforeOccupyingTheSlot() {
        var reduced = task("reduced")
        reduced.remainingMinutes = 15
        let output = dayOutput([block("reduced", "14:00"), block("other", "14:00")])
        let result = validate(output, input: input(tasks: [reduced, task("other")]), enforcingDayEffortFor: [reduced.id])
        #expect(acceptedBlocks(result.accepted) == ["local:other"])
        #expect(result.violations == [PlanViolation(taskId: reduced.id, reason: .exceedsDayEffort)])
    }

    @Test func validate_limitsAutomaticBlocksToTheDailyShareAndKeepsExplicitDurations() {
        var spread = task("spread", minutes: 360)
        spread.remainingMinutes = 240
        spread.sessionMinutes = 60
        let output = dayOutput([block("spread", "14:00", 90)])
        let automatic = validate(output, input: input(tasks: [spread]), enforcingDayEffortFor: [spread.id])
        #expect(automatic.violations.map(\.reason) == [.exceedsDayEffort])
        let manual = validate(output, input: input(tasks: [spread]))
        #expect(acceptedBlocks(manual.accepted) == [spread.id])
        spread.remainingMinutes = 0
        let covered = validate(output, input: input(tasks: [spread]))
        #expect(covered.violations.map(\.reason) == [.noRemainingEffort])
    }

    @Test func validate_preservesShortExactDurations() {
        var exact = task("study", minutes: 5)
        exact.remainingMinutes = 5
        exact.usesExactDuration = true
        let short = validate(dayOutput([block("study", "14:00", 5)]), input: input(tasks: [exact]), enforcingDayEffortFor: [exact.id])
        #expect(acceptedBlocks(short.accepted) == [exact.id])
        let rounded = validate(dayOutput([block("study", "14:00", 15)]), input: input(tasks: [exact]), enforcingDayEffortFor: [exact.id])
        #expect(rounded.violations.map(\.reason) == [.exceedsDayEffort])
    }

    @Test func validate_blockOverEvent_rejected() {
        let day = planDay(today, events: [event("Meeting", 14, to: 15)])
        let result = validate(dayOutput([block("a", "14:30", 30)]), input: input(days: [day], tasks: [task("a")]))
        #expect(acceptedBlocks(result.accepted).isEmpty)
        #expect(result.violations == [PlanViolation(taskId: "local:a", reason: PlanViolation.Reason.overlapsEvent)])
    }

    @Test func validate_blockInsideEventBuffer_rejected() {
        let day = planDay(today, events: [event("Meeting", 14, to: 15)])
        let result = validate(dayOutput([block("a", "15:05", 30)]), input: input(days: [day], tasks: [task("a")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.overlapsEvent])
    }

    @Test func validate_blockInFreeEvent_accepted() {
        let day = planDay(today, events: [event("Fokuszeit", 14, to: 16, busy: false)])
        let result = validate(dayOutput([block("a", "14:00")]), input: input(days: [day], tasks: [task("a")]))
        #expect(acceptedBlocks(result.accepted) == ["local:a"])
    }

    @Test func validate_blockInLunchOfThatDay_rejected() {
        let day = planDay(today, lunch: 690..<720)
        let result = validate(dayOutput([block("a", "11:00", 60)]), input: input(days: [day], tasks: [task("a")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.overlapsLunch])
    }

    @Test func validate_blockOverExistingBlock_rejected() {
        let day = planDay(today, blocks: [840..<900])
        let result = validate(dayOutput([block("a", "14:30", 30)]), input: input(days: [day], tasks: [task("a")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.overlapsBlock])
    }

    @Test func validate_twoNewBlocksOverlapping_rejectsSecond() {
        let result = validate(dayOutput([block("a", "14:00"), block("b", "14:30")]),
                              input: input(tasks: [task("a"), task("b")]))
        #expect(acceptedBlocks(result.accepted) == ["local:a"])
        #expect(result.violations == [PlanViolation(taskId: "local:b", reason: PlanViolation.Reason.overlapsBlock)])
    }

    @Test func validate_outsideWorkHours_rejected() {
        let result = validate(dayOutput([block("a", "17:30", 60)]), input: input(tasks: [task("a")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.outsideWorkHours])
    }

    @Test func validate_blockBeforeNow_rejected() {
        let result = validate(dayOutput([block("a", "09:30", 60)]), input: input(tasks: [task("a")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.inThePast])
    }

    @Test func validate_blockOnDayOff_rejected() {
        let day = planDay(today, hours: nil)
        let result = validate(dayOutput([block("a", "14:00")]), input: input(days: [day], tasks: [task("a")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.dayOff])
    }

    @Test func validate_unknownTask_rejected() {
        let result = validate(dayOutput([block("ghost", "14:00")]), input: input(tasks: [task("a")]))
        #expect(result.violations == [PlanViolation(taskId: "local:ghost", reason: PlanViolation.Reason.unknownTask)])
    }

    @Test func validate_invalidTimeOrMinutes_rejected() {
        let result = validate(dayOutput([block("a", "25:00"), block("b", "14:00", 0)]),
                              input: input(tasks: [task("a"), task("b")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.invalidTime, PlanViolation.Reason.invalidMinutes])
    }

    @Test func validate_duplicateTask_keepsFirst() {
        let result = validate(dayOutput([block("a", "14:00"), block("a", "16:00")]), input: input(tasks: [task("a")]))
        #expect(result.accepted == dayOutput([block("a", "14:00")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.duplicate])
    }

    @Test func validate_afterDue_rejected() {
        let dueToday1500 = DueDate(year: 2026, month: 11, day: 18, hour: 15, minute: 0)
        let result = validate(dayOutput([block("a", "14:30", 60), block("b", "13:00", 60)]),
                              input: input(tasks: [task("a", due: dueToday1500), task("b", due: dueToday1500)]))
        #expect(acceptedBlocks(result.accepted) == ["local:b"])
        #expect(result.violations == [PlanViolation(taskId: "local:a", reason: PlanViolation.Reason.afterDue)])
    }

    @Test func validate_dueYesterdayWithoutTime_stillAllowedToday() {
        // Overdue tasks may be planned today; only planning later than the due day is rejected in periods.
        let yesterday = DueDate(year: 2026, month: 11, day: 17)
        let result = validate(dayOutput([block("a", "14:00")]), input: input(tasks: [task("a", due: yesterday)]))
        #expect(acceptedBlocks(result.accepted) == ["local:a"])
    }

    @Test func validate_afterDeadlineAnchor_rejected() {
        let anchor = DueDate(year: 2026, month: 11, day: 18, hour: 14, minute: 0)
        let result = validate(dayOutput([block("a", "14:00")]), input: input(tasks: [task("a", anchor: anchor)]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.afterDeadline])
    }

    @Test func validate_overCapacity_rejectsLatest() {
        // 9–18 minus lunch = 480 min; 300 min less available and 60 min planned leave 120 min.
        let day = planDay(today, lessAvailable: 300, planned: 60)
        let result = validate(dayOutput([block("b", "16:00", 60), block("a", "14:00", 60), block("c", "11:00", 30)]),
                              input: input(days: [day], tasks: [task("a"), task("b"), task("c")]))
        #expect(Set(acceptedBlocks(result.accepted)) == ["local:a", "local:c"])
        #expect(result.violations == [PlanViolation(taskId: "local:b", reason: PlanViolation.Reason.overCapacity)])
    }

    @Test func validate_blockForTaskAlreadyPlannedThatDay_replacesItsLoad() {
        // The 60 planned minutes are task a itself; giving it a block must not count it twice.
        // Available 180, planned 120 (task a 60 + other 60); without replacing a's load, b would not fit.
        let day = planDay(today, lessAvailable: 300, planned: 120, counted: ["local:a": 60])
        let result = validate(dayOutput([block("a", "14:00", 60), block("b", "16:00", 60)]),
                              input: input(days: [day], tasks: [task("a", plannedDay: today), task("b")]))
        #expect(Set(acceptedBlocks(result.accepted)) == ["local:a", "local:b"])
    }

    @Test func validate_blockForDueTodayTask_replacesItsLoad() {
        // Due today without assignment: the day counts it already (openToday), plannedDay is nil.
        let day = planDay(today, lessAvailable: 300, planned: 90, counted: ["local:a": 30])
        let result = validate(dayOutput([block("a", "14:00", 60), block("b", "16:00", 60)]),
                              input: input(days: [day], tasks: [task("a", due: DueDate(year: 2026, month: 11, day: 18)), task("b")]))
        #expect(Set(acceptedBlocks(result.accepted)) == ["local:a", "local:b"])
    }

    @Test func validate_blockForUncountedTask_addsFullLoad() {
        // planned 60 belongs to another task; a and b need 120 of 120 free → b no longer fits.
        let day = planDay(today, lessAvailable: 360, planned: 60)
        let result = validate(dayOutput([block("a", "14:00", 60), block("b", "16:00", 60)]),
                              input: input(days: [day], tasks: [task("a", plannedDay: today), task("b")]))
        #expect(acceptedBlocks(result.accepted) == ["local:a"])
    }

    @Test func validate_assignDueTodayTaskToToday_addsOnlyDifference() {
        // Today: 120 free, 90 planned of which 60 are task a (due today) → assigning a adds 0.
        let days = [planDay(today, lessAvailable: 360, planned: 90, counted: ["local:a": 60]), planDay(tomorrow)]
        let result = validate(periodOutput([assign("a", "2026-11-18")]),
                              input: periodInput([task("a", due: DueDate(year: 2026, month: 11, day: 18))], days: days))
        #expect(acceptedAssignments(result.accepted) == ["local:a"])
    }

    @Test func validate_overbookedDay_keepsP1BlockThatFitsInTime_andReportsRisk() {
        // Load 160 min on 120 available (overbooked by 40) – but 14:00 is free in time.
        let day = planDay(today, lessAvailable: 360, planned: 160)
        var p1 = task("wichtig", minutes: 15)
        p1.priority = .p1
        let result = validate(dayOutput([block("wichtig", "14:00", 15), block("nebensache", "15:00", 30)]),
                              input: input(days: [day], tasks: [p1, task("nebensache", minutes: 30)]))
        #expect(acceptedBlocks(result.accepted) == ["local:wichtig"])
        #expect(result.violations == [PlanViolation(taskId: "local:nebensache", reason: PlanViolation.Reason.overCapacity)])
        guard case .day(let plan) = result.accepted else { return }
        #expect(plan.risks.last == "Danach noch 55 min zu viel.")
    }

    /// The hard time rule follows from the real intervals: the free stretches of the day are what is left after the events
    /// with buffer, lunch and trips, so blocks beyond them are rejected (reserved recurring effort takes no time).
    @Test func validate_blocksBeyondFreeTime_rejected() {
        // From 10:00 the event 10:00–17:00 (buffer to 17:10) leaves 17:10–18:00 = 50 min.
        let day = planDay(today, events: [event("Klausur", 10, to: 17)])
        #expect(freeGaps(day, fromMinutes: nowMinutes).reduce(0) { $0 + $1.count } == 50)
        var a = task("a"); a.priority = .p1
        var b = task("b"); b.priority = .p1
        let result = validate(dayOutput([block("a", "17:10", 30), block("b", "17:40", 25)]), input: input(days: [day], tasks: [a, b]))
        #expect(acceptedBlocks(result.accepted) == ["local:a"])
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.outsideWorkHours])
    }

    @Test func dayChange_withoutEffect_isDropped() {
        let output = PlanOutput.day(DayPlanOutput(blocks: [block("a", "14:00")], unscheduled: [], risks: [], estimates: [],
                                                  dayChanges: [PlanDayChange(day: "2026-11-18", start: "09:00", end: "20:00", reason: "r")]))
        let result = validate(output, input: input(tasks: [task("a")]))
        guard case .day(let plan) = result.accepted else { return }
        #expect(plan.dayChanges.isEmpty)
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.noEffect])
    }

    /// The day has 480 min of working time and 450 min of load: it is not overbooked, so a longer day only "helps" the new block
    /// through the added capacity. Once the longer day is dropped as without effect, the block has to fit the real day.
    @Test func dayChange_droppedAsWithoutEffect_revalidatesTheBlocksAgainstTheOriginalHours() {
        let day = planDay(today, planned: 450)
        #expect(day.plannedMinutes <= day.availableMinutes)
        let output = PlanOutput.day(DayPlanOutput(blocks: [block("a", "14:00", 60)], unscheduled: [], risks: [], estimates: [],
                                                  dayChanges: [PlanDayChange(day: "2026-11-18", start: "09:00", end: "20:00", reason: "r")]))
        let result = validate(output, input: input(days: [day], tasks: [task("a")]))
        guard case .day(let plan) = result.accepted else { return }
        #expect(plan.dayChanges.isEmpty)
        #expect(plan.blocks.isEmpty)
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.noEffect, PlanViolation.Reason.overCapacity])
    }

    @Test func dayChange_droppedAsWithoutEffect_keepsAPrivilegedBlockAndReportsTheOverbooking() {
        let day = planDay(today, planned: 450)
        var p1 = task("a")
        p1.priority = .p1
        let output = PlanOutput.day(DayPlanOutput(blocks: [block("a", "14:00", 60)], unscheduled: [], risks: [], estimates: [],
                                                  dayChanges: [PlanDayChange(day: "2026-11-18", start: "09:00", end: "20:00", reason: "r")]))
        let result = validate(output, input: input(days: [day], tasks: [p1]))
        guard case .day(let plan) = result.accepted else { return }
        #expect(plan.dayChanges.isEmpty)
        #expect(plan.blocks.map(\.taskId) == ["local:a"])
        #expect(plan.risks.last == "Danach noch 30 min zu viel.")
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.noEffect])
    }

    @Test func validate_dropsUnknownEstimatesAndUnscheduled() {
        let output = PlanOutput.day(DayPlanOutput(
            blocks: [], unscheduled: [PlanUnscheduled(taskId: "local:ghost", reason: "x"), PlanUnscheduled(taskId: "local:a", reason: "voll")],
            risks: ["knapp"], estimates: [PlanEstimate(taskId: "local:a", minutes: 45), PlanEstimate(taskId: "local:ghost", minutes: 10),
                                          PlanEstimate(taskId: "local:a", minutes: 0)]))
        let result = validate(output, input: input(tasks: [task("a")]))
        #expect(result.accepted == .day(DayPlanOutput(
            blocks: [], unscheduled: [PlanUnscheduled(taskId: "local:a", reason: "voll")], risks: ["knapp"],
            estimates: [PlanEstimate(taskId: "local:a", minutes: 45)])))
    }

    // MARK: Week and month

    func periodInput(_ tasks: [PlanInputTask], days: [PlanInputDay]? = nil) -> PlanInput {
        input(scope: .week, days: days ?? [planDay(today), planDay(tomorrow), planDay(PlanDay(year: 2026, month: 11, day: 21), hours: nil)],
              tasks: tasks)
    }

    func assign(_ name: String, _ day: String) -> PlanAssignment {
        PlanAssignment(taskId: "local:\(name)", day: day, reason: "r")
    }

    func periodOutput(_ assignments: [PlanAssignment]) -> PlanOutput {
        .period(PeriodPlanOutput(assignments: assignments, unscheduled: [], risks: [], estimates: []))
    }

    @Test func validate_assignment_accepted() {
        let result = validate(periodOutput([assign("a", "2026-11-19")]), input: periodInput([task("a")]))
        #expect(acceptedAssignments(result.accepted) == ["local:a"])
    }

    @Test func validate_assignmentOnDayOff_rejected() {
        let result = validate(periodOutput([assign("a", "2026-11-21")]), input: periodInput([task("a")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.dayOff])
    }

    @Test func validate_assignmentOutsidePeriod_rejected() {
        let result = validate(periodOutput([assign("a", "2026-12-01"), assign("b", "2026-11-1x")]),
                              input: periodInput([task("a"), task("b")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.outsidePeriod, PlanViolation.Reason.invalidDay])
    }

    @Test func validate_assignmentBeforeToday_rejected() {
        let yesterday = PlanDay(year: 2026, month: 11, day: 17)
        let result = validate(periodOutput([assign("a", "2026-11-17")]),
                              input: periodInput([task("a")], days: [planDay(yesterday), planDay(today)]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.inThePast])
    }

    @Test func validate_alreadyAssigned_rejected() {
        let result = validate(periodOutput([assign("a", "2026-11-19")]), input: periodInput([task("a", plannedDay: today)]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.alreadyAssigned])
    }

    @Test func validate_assignmentAfterDue_rejected() {
        let result = validate(periodOutput([assign("a", "2026-11-19")]),
                              input: periodInput([task("a", due: DueDate(year: 2026, month: 11, day: 18))]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.afterDue])
    }

    @Test func validate_assignmentOverCapacity_rejectsLatest() {
        let days = [planDay(today), planDay(tomorrow, lessAvailable: 360)]
        let result = validate(periodOutput([assign("a", "2026-11-19"), assign("b", "2026-11-19")]),
                              input: periodInput([task("a", minutes: 90), task("b", minutes: 60)], days: days))
        #expect(acceptedAssignments(result.accepted) == ["local:a"])
        #expect(result.violations == [PlanViolation(taskId: "local:b", reason: PlanViolation.Reason.overCapacity)])
    }

    @Test func validate_assignmentUsesModelEstimate_forCapacity() {
        // 120 min free tomorrow; without effort each task would count 30 min, the model says 90.
        let days = [planDay(today), planDay(tomorrow, lessAvailable: 360)]
        let output = PlanOutput.period(PeriodPlanOutput(
            assignments: [assign("a", "2026-11-19"), assign("b", "2026-11-19")], unscheduled: [], risks: [],
            estimates: [PlanEstimate(taskId: "local:a", minutes: 90), PlanEstimate(taskId: "local:b", minutes: 90)]))
        let result = validate(output, input: periodInput([task("a", minutes: nil), task("b", minutes: nil)], days: days))
        #expect(acceptedAssignments(result.accepted) == ["local:a"])
        #expect(result.violations == [PlanViolation(taskId: "local:b", reason: PlanViolation.Reason.overCapacity)])
    }

    @Test func validate_wrongShapeForScope_rejectsAll() {
        let result = validate(periodOutput([assign("a", "2026-11-18")]), input: input(tasks: [task("a")]))
        #expect(acceptedAssignments(result.accepted).isEmpty)
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.wrongScope])
    }

    // MARK: Longer days and moves

    @Test func dayChange_extendsHours_andMakesRoomForLateBlock() {
        let day = planDay(today, lessAvailable: 360, planned: 60)  // 120 free, 60 planned → 60 left
        let output = PlanOutput.day(DayPlanOutput(
            blocks: [block("a", "18:00", 90)], unscheduled: [], risks: [], estimates: [], summary: "Voll",
            dayChanges: [PlanDayChange(day: "2026-11-18", start: "09:00", end: "20:00", reason: "Frist")]))
        let result = validate(output, input: input(days: [day], tasks: [task("a")]))
        guard case .day(let plan) = result.accepted else { Issue.record("day plan expected"); return }
        #expect(plan.dayChanges.map(\.end) == ["20:00"])
        #expect(plan.blocks.map(\.taskId) == ["local:a"])
        #expect(plan.summary == "Voll")
        #expect(result.violations.isEmpty)
    }

    @Test func dayChange_outsideLimits_rejected() {
        let output = PlanOutput.day(DayPlanOutput(blocks: [], unscheduled: [], risks: [], estimates: [], dayChanges: [
            PlanDayChange(day: "2026-11-18", start: "06:00", end: "18:00", reason: "r"),
            PlanDayChange(day: "2026-11-18", start: "08:00", end: "21:30", reason: "r"),
        ]))
        let result = validate(output, input: input(tasks: [task("a")]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.invalidDayChange, PlanViolation.Reason.invalidDayChange])
    }

    @Test func dayChange_twelveHours_allowed_shorterHours_rejected() {
        let output = PlanOutput.day(DayPlanOutput(blocks: [], unscheduled: [], risks: [], estimates: [], dayChanges: [
            PlanDayChange(day: "2026-11-18", start: "10:00", end: "17:00", reason: "r"),
            PlanDayChange(day: "2026-11-18", start: "08:00", end: "20:00", reason: "Notfall"),
        ]))
        // The day is overbooked, so a longer day has an effect.
        let result = validate(output, input: input(days: [planDay(today, lessAvailable: 360, planned: 200)], tasks: [task("a")]))
        guard case .day(let plan) = result.accepted else { return }
        #expect(plan.dayChanges.map(\.start) == ["08:00"])
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.notAnExtension])
    }

    @Test func move_toLaterDay_relievesToday() {
        // Today: 120 free, 120 planned (task a 60 + b 60) → nothing fits; moving a frees 60.
        var dayInput = input(days: [planDay(today, lessAvailable: 360, planned: 120, counted: ["local:a": 60, "local:b": 60])],
                             tasks: [task("a", plannedDay: today), task("b", plannedDay: today), task("c")])
        dayInput.laterDays = [planDay(tomorrow)]
        let output = PlanOutput.day(DayPlanOutput(blocks: [block("c", "16:00", 60)], unscheduled: [], risks: [], estimates: [],
                                                  moves: [PlanMove(taskId: "local:a", day: "2026-11-19", reason: "kann warten")]))
        let result = validate(output, input: dayInput)
        guard case .day(let plan) = result.accepted else { return }
        #expect(plan.moves.map(\.taskId) == ["local:a"])
        #expect(plan.blocks.map(\.taskId) == ["local:c"])
    }

    @Test func move_rejectedWhenNotPlannedOrTargetFull() {
        var dayInput = input(days: [planDay(today)], tasks: [task("a"), task("b", plannedDay: today)])
        dayInput.laterDays = [planDay(tomorrow, lessAvailable: 480)]
        let output = PlanOutput.day(DayPlanOutput(blocks: [], unscheduled: [], risks: [], estimates: [], moves: [
            PlanMove(taskId: "local:a", day: "2026-11-19", reason: "r"),
            PlanMove(taskId: "local:b", day: "2026-11-19", reason: "r"),
        ]))
        let result = validate(output, input: dayInput)
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.notPlannedThatDay, PlanViolation.Reason.overCapacity])
    }

    @Test func modelJSON_containsLaterDaysAndLimits() throws {
        var dayInput = input(tasks: [task("a")])
        dayInput.laterDays = [planDay(tomorrow)]
        let json = try #require(try JSONSerialization.jsonObject(with: dayInput.modelJSON()) as? [String: Any])
        #expect((json["laterDays"] as? [[String: Any]])?.first?["day"] as? String == "2026-11-19")
        #expect((json["laterDays"] as? [[String: Any]])?.first?["freeSlots"] == nil)
        let limits = try #require(json["workdayLimits"] as? [String: Any])
        #expect(limits["latestEnd"] as? String == "21:00")
        #expect(limits["emergencyMaximumHours"] as? Int == 12)
    }

    @Test func decode_oldAnswerWithoutNewFields_stillWorks() throws {
        let data = Data(#"{"blocks":[],"unscheduled":[],"risks":[],"estimates":[]}"#.utf8)
        #expect(try PlanOutput.decode(data, scope: .day) == .day(DayPlanOutput(blocks: [], unscheduled: [], risks: [], estimates: [])))
    }

    // MARK: Input

    func item(_ name: String, due: DueDate? = nil, priority: Priority? = nil, completed: Bool = false) -> TaskItem {
        var item = makeItem(name, due: due, priority: priority)
        item.isCompleted = completed
        return item
    }

    func makeInput(_ scope: PlanScope = .day, days: [PlanInputDay]? = nil, tasks: [TaskItem],
                   assignments: [TaskID: PlanDay] = [:], lookahead: Set<PlanDay> = []) -> PlanInput {
        makePlanInput(scope: scope, days: days ?? [planDay(today)], tasks: tasks, assignments: assignments, anchors: [:],
                      today: today, nowMinutes: nowMinutes, timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30,
                      lookaheadDays: lookahead, calendar: calendar)
    }

    @Test func makePlanInput_day_coreFirst_overdueThenP1_thenWindow() {
        let tasks = [
            item("später", due: DueDate(year: 2026, month: 11, day: 20)),
            item("p1 ohne Datum", priority: .p1),
            item("uralt", due: DueDate(year: 2026, month: 8, day: 1)),
            item("heute", due: DueDate(year: 2026, month: 11, day: 18), priority: .p3),
        ]
        let result = makeInput(tasks: tasks)
        #expect(result.tasks.map(\.title) == ["uralt", "heute", "p1 ohne Datum", "später"])
        #expect(result.tasks.first { $0.title == "p1 ohne Datum" }?.important == true)
    }

    /// A task with its own key and title, so that two tasks can share a title.
    func keyedItem(_ rawValue: String, title: String) -> TaskItem {
        TaskItem(id: TaskID(source: .local, rawValue: rawValue), title: title, notes: nil, due: nil, priority: nil,
                 estimateMinutes: nil, isCompleted: false, container: TaskContainer(id: "local", name: "Lokal", colorHex: nil),
                 url: nil, version: "1", editableFields: [.title, .notes, .due, .priority, .estimate])
    }

    @Test func makePlanInput_sameTitle_endsInTheKeyOrder_whateverTheInputOrder() {
        let first = keyedItem("a", title: "Gleicher Titel")
        let second = keyedItem("b", title: "Gleicher Titel")
        let third = keyedItem("10", title: "Gleicher Titel")
        let assignments = Dictionary(uniqueKeysWithValues: [first, second, third].map { ($0.id, today) })
        let expected = ["local:10", "local:a", "local:b"]
        for order in [[first, second, third], [third, second, first], [second, third, first], [second, first, third]] {
            #expect(makeInput(tasks: order, assignments: assignments).tasks.map(\.id) == expected)
        }
    }

    @Test func makePlanInput_largeEffort_entersBeforeItsDueWindow_withDailyShare() {
        // 20 h due on the 28th at P5: 4 h a day → work must start on the 24th; with 2 h already blocked
        // (18 h left) still on the 24th. A day plan on the 21st (window up to 24th) includes it.
        var big = item("Große Aufgabe", due: DueDate(year: 2026, month: 11, day: 28), priority: .p5)
        big.estimateMinutes = 20 * 60
        let result = makePlanInput(scope: .day, days: [planDay(today)], tasks: [big], assignments: [:], anchors: [:],
                                   today: PlanDay(year: 2026, month: 11, day: 21), nowMinutes: nowMinutes,
                                   timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30,
                                   blockedMinutes: [big.id: 120], calendar: calendar)
        let task = try? #require(result.tasks.first)
        #expect(task?.latestStart == PlanDay(year: 2026, month: 11, day: 24))
        #expect(task?.remainingMinutes == 18 * 60)
        // 1080 min over 7 days → 155 → rounded up to 165 min today.
        #expect(task?.sessionMinutes == 165)
    }

    @Test func makePlanInput_largeEffort_farAway_staysOut() {
        var big = item("Große Aufgabe", due: DueDate(year: 2026, month: 12, day: 20), priority: .p5)
        big.estimateMinutes = 20 * 60
        let result = makeInput(tasks: [big])
        #expect(result.tasks.isEmpty)
    }

    @Test func makePlanInput_day_fillsOnlyUntilBudget() {
        // Free from 10:00: 10–12 and 13–18 = 420 min → budget 840 min; minimum 8 tasks.
        var tasks = (0..<4).map { item("kern\($0)", due: DueDate(year: 2026, month: 11, day: 19)) }
        tasks += (0..<30).map { i in
            var task = item("vorarbeit\(i)", due: DueDate(year: 2026, month: 11, day: 23))
            task.estimateMinutes = 120
            return task
        }
        let result = makeInput(tasks: tasks)
        // 4 core × 30 = 120, then 120-minute tasks until 840 is reached: 6 of them (120 + 720 = 840).
        #expect(result.tasks.filter { $0.title.hasPrefix("kern") }.count == 4)
        #expect(result.tasks.filter { $0.title.hasPrefix("vorarbeit") }.count == 6)
    }

    @Test func makePlanInput_day_workAheadFromNextDays() {
        let next = item("morgen geplant")
        let result = makeInput(tasks: [next], assignments: [next.id: tomorrow], lookahead: [tomorrow])
        #expect(result.tasks.map(\.title) == ["morgen geplant"])
        #expect(result.tasks.first?.plannedDay == tomorrow)
    }

    @Test func makePlanInput_maximum_cutsCoreAndCountsOmitted() {
        let tasks = (0..<30).map { item("überfällig\($0)", due: DueDate(year: 2026, month: 11, day: 1 + $0 % 17)) }
        let result = makeInput(tasks: tasks)
        #expect(result.tasks.count == 25)
        #expect(result.omittedCount == 5)
    }

    @Test func makePlanInput_week_movableFromOverbookedDay() {
        let full = item("voll")
        let calm = item("ruhig")
        let days = [planDay(today, lessAvailable: 470, planned: 60), planDay(tomorrow)]
        let result = makeInput(.week, days: days, tasks: [full, calm],
                               assignments: [full.id: today, calm.id: tomorrow])
        #expect(result.tasks.map(\.title) == ["voll"])
        #expect(result.tasks.first?.plannedDay == today)
    }

    @Test func makePlanInput_week_excludesAssigned_andCompleted() {
        let a = item("a"), b = item("b"), done = item("done", completed: true)
        let result = makePlanInput(scope: .week, days: [planDay(today)], tasks: [a, b, done],
                                   assignments: [a.id: tomorrow], anchors: [:], today: today, nowMinutes: nowMinutes,
                                   timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30)
        #expect(result.tasks.map(\.title) == ["b"])
    }

    @Test func makePlanInput_day_selectsAssignedDueAndImportant() {
        let assigned = item("assigned")
        let dueToday = item("dueToday", due: DueDate(year: 2026, month: 11, day: 18))
        let overdue = item("overdue", due: DueDate(year: 2026, month: 11, day: 10))
        let important = item("important", due: DueDate(year: 2026, month: 11, day: 25), priority: .p1)
        let later = item("later", due: DueDate(year: 2026, month: 11, day: 25))
        let otherDay = item("otherDay")
        let result = makePlanInput(scope: .day, days: [planDay(today)],
                                   tasks: [assigned, dueToday, overdue, important, later, otherDay],
                                   assignments: [assigned.id: today, otherDay.id: tomorrow], anchors: [:],
                                   today: today, nowMinutes: nowMinutes, timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30)
        #expect(Set(result.tasks.map(\.title)) == ["assigned", "dueToday", "overdue", "important"])
        #expect(result.tasks.first { $0.title == "important" }?.important == true)
        #expect(result.tasks.first { $0.title == "assigned" }?.plannedDay == today)
        #expect(result.tasks.first { $0.title == "assigned" }?.id == "local:assigned")
    }

    @Test func makePlanInput_excludesRecurringReminders() {
        let recurring = item("recurring", due: DueDate(year: 2026, month: 11, day: 18))
        let normal = item("normal", due: DueDate(year: 2026, month: 11, day: 18))
        let result = makePlanInput(scope: .day, days: [planDay(today)], tasks: [recurring, normal], assignments: [:],
                                   anchors: [:], today: today, nowMinutes: nowMinutes, timeZoneID: "Europe/Berlin",
                                   defaultTaskMinutes: 30, excluding: [recurring.id])
        #expect(result.tasks.map(\.title) == ["normal"])
    }

    @Test func makePlanInput_focusTask_onlyThatTask() {
        let a = item("a"), b = item("b")
        let result = makePlanInput(scope: .week, days: [planDay(today)], tasks: [a, b], assignments: [:], anchors: [:],
                                   today: today, nowMinutes: nowMinutes, timeZoneID: "Europe/Berlin",
                                   defaultTaskMinutes: 30, only: [b.id])
        #expect(result.tasks.map(\.title) == ["b"])
    }

    @Test func makePlanInput_epicDueBecomesAnchor() {
        var sub = makeItem("sub", source: .github)
        sub.epic = EpicInfo(id: "E", number: 2, title: "Epic", due: DueDate(year: 2026, month: 11, day: 20), isEpic: true)
        let result = makePlanInput(scope: .week, days: [planDay(today)], tasks: [sub], assignments: [:], anchors: [:],
                                   today: today, nowMinutes: nowMinutes, timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30)
        #expect(result.tasks.first?.anchor == DueDate(year: 2026, month: 11, day: 20))
        #expect(result.tasks.first?.important == true)
    }

    @Test func markedEventIsFlaggedAsDeadline() {
        let day = PlanInputDay(day: today, hours: WorkHours(startMinutes: 540, endMinutes: 1080), lunch: nil,
                               events: [event("Klausur", 10, to: 12), event("Vorlesung", 14, to: 15)],
                               linkedEventIDs: [], deadlineCalendarIDs: [], blocks: [], untimedPlannedMinutes: 0,
                               bufferMinutes: 0, calendar: calendar, deadlineEventIDs: ["Klausur"])
        #expect(day.events.map(\.deadline) == [true, false])
        #expect(day.events[0].busy)
    }

    @Test func planInputDay_linkedEventCountsNotAsBusy() {
        let day = PlanInputDay(day: today, hours: WorkHours(startMinutes: 540, endMinutes: 1080), lunch: nil,
                               events: [event("Linked", 14, to: 15), event("Other", 16, to: 17)],
                               linkedEventIDs: ["Linked"], deadlineCalendarIDs: [], blocks: [], untimedPlannedMinutes: 0,
                               bufferMinutes: 0, calendar: calendar)
        #expect(day.busy == [960..<1020])
        #expect(day.availableMinutes == 480)
    }

    @Test func modelJSON_dayPlan_hasFreeSlotsFromNow_andBusyEventsOnly() throws {
        var day = planDay(today, events: [event("Meeting", 14, to: 15), event("Fokus", 16, to: 17, busy: false)])
        day.events[0].deadline = true
        let json = try #require(try JSONSerialization.jsonObject(
            with: input(days: [day], tasks: [task("a", due: DueDate(year: 2026, month: 11, day: 20))]).modelJSON()
        ) as? [String: Any])
        #expect(json["now"] as? String == "2026-11-18T10:00")
        let firstDay = try #require((json["days"] as? [[String: Any]])?.first)
        #expect(firstDay["workStart"] as? String == "09:00")
        // From 10:00, lunch 12–13, meeting 14–15 with 10 min buffer.
        let slots = try #require(firstDay["freeSlots"] as? [[String: String]])
        #expect(slots.map { $0["start"] ?? "" } == ["10:00", "13:00", "15:10"])
        #expect((firstDay["busyEvents"] as? [[String: Any]])?.map { $0["title"] as? String } == ["Meeting"])
        #expect(firstDay["deadlines"] as? [String] == ["Meeting"])
        #expect(firstDay["bufferMinutes"] == nil)
        let firstTask = try #require((json["tasks"] as? [[String: Any]])?.first)
        #expect(firstTask["due"] as? String == "2026-11-20")
        #expect(firstTask["id"] as? String == "local:a")
    }

    @Test func modelJSON_includesExpectedMinutesOnlyWhenDifferent() throws {
        var different = task("a", minutes: 30)
        different.expectedMinutes = 45
        var same = task("b", minutes: 30)
        same.expectedMinutes = 30
        let plain = task("c", minutes: 30)
        let json = try #require(try JSONSerialization.jsonObject(
            with: input(tasks: [different, same, plain]).modelJSON()) as? [String: Any])
        let tasks = try #require(json["tasks"] as? [[String: Any]])
        #expect(tasks[0]["expectedMinutes"] as? Int == 45)
        #expect(tasks[1]["expectedMinutes"] == nil)
        #expect(tasks[2]["expectedMinutes"] == nil)
    }

    @Test func modelJSON_withoutLoadRetainsThePreviousPayload() throws {
        let plan = PlanInput(scope: .day, days: [], tasks: [task("a")], today: today, nowMinutes: nowMinutes,
                             timeZoneID: "UTC", defaultTaskMinutes: 30)
        let json = String(decoding: try plan.modelJSON(), as: UTF8.self)
        let previous = #"{"days":[],"defaultTaskMinutes":30,"laterDays":[],"now":"2026-11-18T10:00","omittedCount":0,"scope":"day","# +
            #""tasks":[{"id":"local:a","important":false,"minutes":60,"source":"local","title":"a"}],"timeZone":"UTC","# +
            #""workdayLimits":{"earliestStart":"07:00","emergencyMaximumHours":12,"latestEnd":"21:00","normalMaximumHours":10}}"#
        #expect(json == previous)
    }

    @Test func modelJSON_includesKnownLoadOnlyForTheDayPlan() throws {
        var known = task("known")
        known.ratedLoad = RatedLoad(level: .high, source: .manual)
        let tasks = [known, task("unrated")]
        let day = String(decoding: try input(tasks: tasks).modelJSON(), as: UTF8.self)
        let week = String(decoding: try input(scope: .week, tasks: tasks).modelJSON(), as: UTF8.self)
        #expect(day.contains(#""id":"local:known","important":false,"load":"high""#))
        #expect(day.contains(#""id":"local:unrated","important":false,"minutes":60"#))
        #expect(!day.contains(#""loadSource":"#))
        #expect(!week.contains(#""load":"#))
    }

    @Test func historicalTotalsAreAppliedBeforeSubtractingBlocksAndDividingSessions() throws {
        var task = item("Synthetic", due: DueDate(year: 2026, month: 11, day: 20))
        task.estimateMinutes = 300
        func input(expected: Int, blocked: Int, manual: Int? = nil, scope: PlanScope = .day) -> PlanInput {
            makePlanInput(scope: scope, days: [planDay(today)], tasks: [task], assignments: [:], anchors: [:],
                          today: today, nowMinutes: nowMinutes, timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30,
                          only: [task.id], blockedMinutes: [task.id: blocked], expectedMinutes: [task.id.key: expected],
                          applyHistoryToDay: true, manualRemainingMinutes: manual.map { [task.id: $0] } ?? [:], calendar: calendar)
        }
        let increased = input(expected: 600, blocked: 90)
        let candidate = try #require(increased.tasks.first)
        #expect(candidate.minutes == 300)
        #expect(candidate.remainingMinutes == 510)
        #expect(candidate.sessionMinutes == 240)
        #expect(candidate.latestStart == today)
        #expect(TagwerkCore.planDay(DayPlanRequest(input: increased)).placements.first?.minutes == 240)

        let reduced = input(expected: 150, blocked: 90)
        #expect(reduced.tasks.first?.sessionMinutes == nil)
        #expect(TagwerkCore.planDay(DayPlanRequest(input: reduced)).placements.first?.minutes == 60)
        let covered = input(expected: 150, blocked: 160)
        #expect(covered.tasks.first?.remainingMinutes == 0)
        #expect(TagwerkCore.planDay(DayPlanRequest(input: covered)).placements.isEmpty)
        let manual = input(expected: 600, blocked: 90, manual: 35)
        #expect(manual.tasks.first?.expectedMinutes == nil)
        #expect(TagwerkCore.planDay(DayPlanRequest(input: manual)).placements.first?.minutes == 35)
        #expect(input(expected: 600, blocked: 90, manual: 0).tasks.first?.remainingMinutes == 0)
        #expect(input(expected: 600, blocked: 90, scope: .week).tasks.first?.remainingMinutes == 210)
    }

    @Test func historyNeedsAValidDifferentEstimateAndNeverSubtractsFromAManualRemainder() {
        #expect(PlanningEffort(estimateMinutes: nil, expectedMinutes: 45, blockedMinutes: 5).remainingMinutes == nil)
        #expect(PlanningEffort(estimateMinutes: 30, expectedMinutes: 30, blockedMinutes: 5).adjustedTotalMinutes == nil)
        #expect(PlanningEffort(estimateMinutes: 30, expectedMinutes: 0, blockedMinutes: 5).remainingMinutes == 25)
        #expect(PlanningEffort(estimateMinutes: 30, expectedMinutes: 60, blockedMinutes: 40).remainingMinutes == 20)
        var direct = task("Manual", minutes: 60)
        direct.expectedMinutes = 90
        var input = self.input(tasks: [direct])
        #expect(TagwerkCore.planDay(DayPlanRequest(input: input)).placements.first?.minutes == 90)
        input.tasks[0].remainingMinutes = 20
        #expect(TagwerkCore.planDay(DayPlanRequest(input: input)).placements.first?.minutes == 20)
        input.tasks[0].remainingMinutes = 5
        #expect(TagwerkCore.planDay(DayPlanRequest(input: input)).placements.first?.minutes == 15)
    }

    @Test func input_withoutHistory_isUnchanged() throws {
        let tasks = [item("a", due: DueDate(year: 2026, month: 11, day: 18))]
        let without = makeInput(tasks: tasks)
        #expect(without.tasks.allSatisfy { $0.expectedMinutes == nil })
        let withHistory = makePlanInput(scope: .day, days: [planDay(today)], tasks: tasks, assignments: [:], anchors: [:], today: today,
                                        nowMinutes: nowMinutes, timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30,
                                        expectedMinutes: ["local:a": 45], calendar: calendar)
        #expect(withHistory.tasks.first?.expectedMinutes == 45)
        // The JSON of an input without history has no such field at all.
        let json = String(decoding: try without.modelJSON(), as: UTF8.self)
        #expect(!json.contains("expectedMinutes"))
    }

    // MARK: Schemas and decoding

    @Test func schemas_areStrictAndParse() throws {
        for schema in [AIPlanSchemas.dayPlanSchema, AIPlanSchemas.periodPlanSchema] {
            let json = try #require(try JSONSerialization.jsonObject(with: schema) as? [String: Any])
            try assertStrict(json)
        }
    }

    private func assertStrict(_ node: [String: Any]) throws {
        if node["type"] as? String == "object" {
            let properties = try #require(node["properties"] as? [String: Any])
            #expect(node["additionalProperties"] as? Bool == false)
            #expect(Set(node["required"] as? [String] ?? []) == Set(properties.keys))
            for case let child as [String: Any] in properties.values { try assertStrict(child) }
        }
        if let items = node["items"] as? [String: Any] { try assertStrict(items) }
    }

    @Test func decode_dayOutput() throws {
        let data = Data(#"{"blocks":[{"taskId":"local:a","start":"14:00","minutes":60,"reason":"r"}],"unscheduled":[],"risks":["knapp"],"estimates":[{"taskId":"local:a","minutes":60}]}"#.utf8)
        #expect(try PlanOutput.decode(data, scope: .day) == .day(DayPlanOutput(
            blocks: [block("a", "14:00")], unscheduled: [], risks: ["knapp"], estimates: [PlanEstimate(taskId: "local:a", minutes: 60)])))
    }

    @Test func decode_periodOutput() throws {
        let data = Data(#"{"assignments":[{"taskId":"local:a","day":"2026-11-19","reason":"r"}],"unscheduled":[],"risks":[],"estimates":[]}"#.utf8)
        #expect(try PlanOutput.decode(data, scope: .month) == periodOutput([assign("a", "2026-11-19")]))
    }

    // MARK: Planning a future day (plan 2026-11-18 plan-tomorrow, step 1)

    /// A day plan for `tomorrow` with no free time, so only core tasks are selected beyond eight fillers.
    func tomorrowInput(_ tasks: [TaskItem], assignments: [TaskID: PlanDay] = [:], earliestWorkDay: PlanDay? = nil,
                       blocked: [TaskID: Int] = [:]) -> PlanInput {
        makePlanInput(scope: .day, days: [planDay(tomorrow, lessAvailable: 480)], tasks: tasks, assignments: assignments,
                      anchors: [:], today: today, nowMinutes: nowMinutes, timeZoneID: "Europe/Berlin",
                      defaultTaskMinutes: 30, blockedMinutes: blocked, earliestWorkDay: earliestWorkDay, calendar: calendar)
    }

    /// Eight overdue tasks: they fill the minimum count, so the fill-up adds nothing more.
    var overdueFillers: [TaskItem] {
        (0..<8).map { item("alt\($0)", due: DueDate(year: 2026, month: 11, day: 10)) }
    }

    @Test func dayPlanForTomorrow_usesWindowFromPlannedDay() {
        // Window of three days from the 19th reaches the 22nd; counted from today it would end on the 21st.
        let dueSunday = item("Sonntag", due: DueDate(year: 2026, month: 11, day: 22))
        let result = tomorrowInput(overdueFillers + [dueSunday])
        #expect(result.tasks.map(\.title).contains("Sonntag"))
    }

    @Test func dayPlanForTomorrow_sessionShareCountsDaysFromPlannedDay() {
        // 10 h due on the 23rd: four days from the 19th give 150 min a day (five days from today would give 120).
        var big = item("Groß", due: DueDate(year: 2026, month: 11, day: 23))
        big.estimateMinutes = 600
        let result = tomorrowInput([big])
        #expect(result.tasks.first?.sessionMinutes == 150)
    }

    @Test func dayPlanForTomorrow_ordersTasksDueThatDayBeforeP1() {
        let p1 = item("Wichtig", priority: .p1)
        let dueTomorrow = item("Morgen fällig", due: DueDate(year: 2026, month: 11, day: 19))
        let result = tomorrowInput([p1, dueTomorrow])
        #expect(result.tasks.map(\.title) == ["Morgen fällig", "Wichtig"])
    }

    @Test func dayPlanForTomorrow_skipsTasksAssignedToToday_whileTodayHasWorkTime() {
        let plannedToday = item("Heute geplant")
        let result = tomorrowInput([plannedToday], assignments: [plannedToday.id: today])
        #expect(result.tasks.isEmpty)
        #expect(result.earliestWorkDay == today)
    }

    @Test func dayPlanForTomorrow_skipsTasksDueToday_whileTodayHasWorkTime() {
        // Due today and still doable today: a block tomorrow would lie after the due date.
        let dueToday = item("Heute fällig", due: DueDate(year: 2026, month: 11, day: 18))
        #expect(tomorrowInput([dueToday]).tasks.isEmpty)
    }

    @Test func dayPlanForTomorrow_includesTodaysLeftovers_whenTodayIsOver() {
        let plannedToday = item("Heute geplant")
        let dueToday = item("Heute fällig", due: DueDate(year: 2026, month: 11, day: 18))
        let result = tomorrowInput(overdueFillers + [plannedToday, dueToday], assignments: [plannedToday.id: today],
                                   earliestWorkDay: tomorrow)
        #expect(result.earliestWorkDay == tomorrow)
        #expect(Set(result.tasks.map(\.title)).isSuperset(of: ["Heute geplant", "Heute fällig"]))
        #expect(result.tasks.first { $0.title == "Heute geplant" }?.plannedDay == today)
    }

    @Test func dayPlanForToday_unchangedByEarliestWorkDayDefault() {
        let dueToday = item("Heute fällig", due: DueDate(year: 2026, month: 11, day: 18))
        let result = makeInput(tasks: [dueToday])
        #expect(result.tasks.map(\.title) == ["Heute fällig"])
        #expect(result.earliestWorkDay == today)
    }

    @Test func validate_blockTomorrowForTaskDueToday_rejectedWhileTodayHasWorkTime() {
        let dueToday = DueDate(year: 2026, month: 11, day: 18)
        let result = validate(dayOutput([block("a", "09:00")]),
                              input: input(days: [planDay(tomorrow)], tasks: [task("a", due: dueToday)]))
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.afterDue])
    }

    @Test func validate_blockTomorrowForTaskDueToday_acceptedWhenTodayIsOver() {
        let dueToday = DueDate(year: 2026, month: 11, day: 18, hour: 17, minute: 0)
        var planInput = input(days: [planDay(tomorrow)], tasks: [task("a", due: dueToday, anchor: dueToday)])
        planInput.earliestWorkDay = tomorrow
        let result = validate(dayOutput([block("a", "09:00")]), input: planInput)
        #expect(acceptedBlocks(result.accepted) == ["local:a"])
        #expect(result.violations.isEmpty)
    }

    @Test func validate_blockTomorrowForTaskDueTomorrow_stillRejectedAfterItsTime_whenTodayIsOver() {
        let dueTomorrow = DueDate(year: 2026, month: 11, day: 19, hour: 10, minute: 0)
        var planInput = input(days: [planDay(tomorrow)], tasks: [task("a", due: dueTomorrow)])
        planInput.earliestWorkDay = tomorrow
        let result = validate(dayOutput([block("a", "14:00")]), input: planInput)
        #expect(result.violations.map(\.reason) == [PlanViolation.Reason.afterDue])
    }

    @Test func validate_blockTomorrowBeforeCurrentClockTime_accepted() {
        // Now is 10:00 today; 09:00 tomorrow is not in the past.
        let result = validate(dayOutput([block("a", "09:00")]), input: input(days: [planDay(tomorrow)], tasks: [task("a")]))
        #expect(acceptedBlocks(result.accepted) == ["local:a"])
    }

    // MARK: Late rule with plain values

    private let monday = PlanDay(year: 2026, month: 12, day: 14)
    private let friday = PlanDay(year: 2026, month: 12, day: 18)
    private let saturday = PlanDay(year: 2026, month: 12, day: 19)

    @Test func isLate_dayAfterTheLimit() {
        let limit = DueDate(year: 2026, month: 12, day: 18)
        #expect(isLate(day: saturday, endMinutes: nil, limit: limit, today: monday, earliestWorkDay: monday, nowMinutes: 540))
    }

    @Test func isLate_sameDay_endAfterTheTime() {
        let limit = DueDate(year: 2026, month: 12, day: 18, hour: 12, minute: 0)
        #expect(isLate(day: friday, endMinutes: 735, limit: limit, today: monday, earliestWorkDay: monday, nowMinutes: 540))
        #expect(!isLate(day: friday, endMinutes: 720, limit: limit, today: monday, earliestWorkDay: monday, nowMinutes: 540))
    }

    @Test func isLate_limitWithoutTime_includesItsDay() {
        let limit = DueDate(year: 2026, month: 12, day: 18)
        #expect(!isLate(day: friday, endMinutes: 1020, limit: limit, today: monday, earliestWorkDay: monday, nowMinutes: 540))
    }

    @Test func isLate_limitAlreadyPassed_isNotEnforced() {
        let yesterday = DueDate(year: 2026, month: 12, day: 13)
        #expect(!isLate(day: monday, endMinutes: 600, limit: yesterday, today: monday, earliestWorkDay: monday, nowMinutes: 540))
        let todayNine = DueDate(year: 2026, month: 12, day: 14, hour: 9, minute: 0)
        #expect(!isLate(day: monday, endMinutes: 700, limit: todayNine, today: monday, earliestWorkDay: monday, nowMinutes: 600))
    }

    @Test func isLate_limitBeforeTheEarliestWorkDay() {
        // Today is Friday, the work day is over, so planning starts on Monday; a limit on Saturday cannot be met any more.
        let limit = DueDate(year: 2026, month: 12, day: 19)
        let nextMonday = PlanDay(year: 2026, month: 12, day: 21)
        #expect(!isLate(day: nextMonday, endMinutes: 600, limit: limit, today: friday, earliestWorkDay: nextMonday, nowMinutes: 1100))
    }

    @Test func isLate_noLimit() {
        #expect(!isLate(day: saturday, endMinutes: 600, limit: nil, today: monday, earliestWorkDay: monday, nowMinutes: 540))
    }
}
