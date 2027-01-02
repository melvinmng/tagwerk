import Foundation
import TagwerkCore
import Testing

struct DeadlineForecastTests {
    private let today = PlanDay(year: 2026, month: 11, day: 18)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func time(_ minute: Int, on day: PlanDay? = nil) -> Date {
        (day ?? today).date(wallMinutes: minute, calendar: calendar)
    }

    private func due(_ day: PlanDay, hour: Int? = nil, minute: Int? = nil) -> DueDate {
        DueDate(year: day.year, month: day.month, day: day.day, hour: hour, minute: minute)
    }

    private func id(_ key: String) -> TaskID { TaskID(source: .local, rawValue: key) }

    private func task(_ key: String, _ minutes: Int?, due: DueDate?) -> TaskItem {
        TaskItem(id: id(key), title: key, notes: nil, due: due, priority: nil, estimateMinutes: minutes,
                 isCompleted: false, container: TaskContainer(id: "list", name: "List", colorHex: nil),
                 url: nil, version: "1", editableFields: [])
    }

    private func event(_ key: String, _ minutes: Range<Int>, on day: PlanDay? = nil,
                       busy: Bool = true, allDay: Bool = false) -> CalendarEvent {
        CalendarEvent(id: key, externalID: nil, calendarID: "calendar", title: key,
                      start: time(minutes.lowerBound, on: day), end: time(minutes.upperBound, on: day),
                      isAllDay: allDay, url: nil, isBusy: busy, version: "1")
    }

    @Test func overlappingMeetingsTravelLunchAndRecurringBlocksUseEachMinuteOnce() {
        let series = id("daily")
        let events = [
            event("meeting", 600..<660), event("copy", 600..<660), event("second", 630..<690),
            event("inside-lunch", 700..<750), event("free", 810..<900, busy: false),
            event("all-day", 0..<1440, allDay: true), event("block", 735..<780), event("part", 750..<780),
            event("block-copy", 735..<780)
        ]
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard, lunch: 690..<750,
                                     bufferMinutes: 15, events: events, travelIntervals: [570..<600],
                                     links: ["block": series, "part": series], excludedEventIDs: ["block-copy"],
                                     recurringMinutes: [series: 50])
        let day = input.netCapacity(asOf: time(555), calendar: calendar)
        // 09:15–18:00 less 09:30–12:30, then one usable half-hour of linked blocks.
        #expect(day.calendarFreeMinutes == 315)
        #expect(day.recurringMinutes == 20)
        #expect(day.freeMinutes == 295)
    }

    @Test func cancelledMeetingAndBlockNeitherOccupyTimeNorCoverEffort() throws {
        let item = task("report", 90, due: due(today))
        var meeting = event("meeting", 540..<600)
        var block = event("block", 660..<720)
        meeting.isCancelled = true
        block.isCancelled = true
        let links = [block.id: item.id]
        let direct = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard, bufferMinutes: 15,
                                      events: [meeting, block], links: links)
        let resolved = CapacityInput(hours: WorkHours(startMinutes: 540, endMinutes: 1080), lunchStartMinutes: 0,
                                     lunchMinutes: 0, bufferMinutes: 0, busyIntervals: [],
                                     untimedPlannedMinutes: 0, estimatedCount: 0, blockIntervals: [660..<720])
        let snapshot = DeadlineDayInput(day: today, capacityInput: resolved, calendar: calendar, blocks: [block], links: links)
        for input in [direct, snapshot] {
            let result = try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar, tasks: [item])
            #expect(result.days.map(\.freeMinutes) == [540])
            #expect(result.risks.map(\.known.nominalOpenMinutes) == [90])
        }
    }

    @Test func resolvedSnapshotKeepsReservationAndUsesOneObservationTime() throws {
        var resolved = CapacityInput(hours: WorkHours(startMinutes: 540, endMinutes: 720), lunchStartMinutes: 0,
                                     lunchMinutes: 0, bufferMinutes: 0, busyIntervals: [],
                                     untimedPlannedMinutes: 90, estimatedCount: 0, blockIntervals: [570..<630])
        resolved.nowMinutes = 540
        resolved.reservation = 600..<660
        let input = DeadlineDayInput(day: today, capacityInput: resolved, calendar: calendar,
                                     blocks: [event("block", 570..<630)], links: ["block": id("task")])
        let result = try DeadlineForecast(days: [input], asOf: time(600), calendar: calendar,
                                          tasks: [task("task", 90, due: due(today))])
        let risk = try #require(result.risks.first)
        #expect(risk.known.freeMinutes == 60)
        #expect(risk.known.nominalOpenMinutes == 60)
        #expect(risk.known.nominalShortfallMinutes == 0)
    }

    @Test func daylightSavingChangesWorkingTimeAndTimedCutoffsInBothDirections() throws {
        let spring = PlanDay(year: 2026, month: 3, day: 29)
        let autumn = PlanDay(year: 2026, month: 10, day: 25)
        for (day, expectedFree) in [(spring, 180), (autumn, 300)] {
            let input = DeadlineDayInput(day: day, calendar: calendar, schedule: .standard,
                                         overrides: [day: .hours(WorkHours(startMinutes: 60, endMinutes: 360))],
                                         lunch: 270..<300, events: [event("appointment", 210..<240, on: day)])
            let tasks = [task("timed", 140, due: due(day, hour: 4, minute: 30)), task("untimed", 50, due: due(day))]
            let result = try DeadlineForecast(days: [input], asOf: time(0, on: day), calendar: calendar, tasks: tasks)
            #expect(result.days.map(\.freeMinutes) == [expectedFree])
            #expect(result.risks.map(\.known.freeMinutes) == [expectedFree - 60, expectedFree])
            #expect(result.risks.map(\.known.nominalOpenMinutes) == [140, 190])
        }
    }

    @Test func overridesAndRecurringOverloadRemainLocalToTheOccurrence() throws {
        let friday = today.adding(days: 2, calendar: calendar)
        let saturday = friday.adding(days: 1, calendar: calendar)
        let overrides: [PlanDay: DayOverride] = [
            friday: .off, saturday: .hours(WorkHours(startMinutes: 600, endMinutes: 660))
        ]
        let inputs = (0...3).map { offset in
            let day = friday.adding(days: offset, calendar: calendar)
            return DeadlineDayInput(day: day, calendar: calendar, schedule: .standard, overrides: overrides,
                                    recurringMinutes: day == saturday ? [id("series"): 90] : [:])
        }
        let tasks = [task("series", 90, due: due(saturday)), task("once", 550, due: due(inputs[3].day))]
        let result = try DeadlineForecast(days: inputs.reversed(), asOf: time(0, on: friday), calendar: calendar, tasks: tasks)
        #expect(result.days.map(\.freeMinutes) == [0, 0, 0, 540])
        #expect(result.days.map(\.recurringOverflowMinutes) == [0, 30, 0, 0])
        #expect(result.risks.map(\.known.nominalShortfallMinutes) == [10])
    }

    @Test func weeklyOccurrenceUsesWednesdaysBlockOnceForThursday() throws {
        let series = id("weekly")
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let wednesday = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                         events: [event("prep", 600..<660)], links: ["prep": series])
        let thursday = DeadlineDayInput(day: tomorrow, calendar: calendar, schedule: .standard,
                                        recurringMinutes: [series: 60])
        let forecast = try DeadlineForecast(days: [thursday, wednesday], asOf: time(540), calendar: calendar,
                                            checkpoints: [due(tomorrow)],
                                            recurrenceRules: [series: .weekly(interval: 1, weekdays: [5])])
        #expect(forecast.days.map(\.freeMinutes) == [480, 540])
        #expect(forecast.days.map(\.recurringMinutes) == [0, 0])
        #expect(forecast.risks.map(\.known.freeMinutes) == [1020])
    }

    @Test func overlappingSessionsShareNoCreditAndCloseAtCompletedOccurrences() throws {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let friday = today.adding(days: 2, calendar: calendar)
        var series = task("series", 90, due: due(tomorrow))
        series.recurrence = Recurrence(rule: .weekly(interval: 1, weekdays: [5, 6]), start: today, end: nil, count: nil)
        let prep = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                    events: [event("prep", 540..<660), event("meeting", 585..<600)],
                                    links: ["prep": series.id])
        let next = DeadlineDayInput(day: friday, calendar: calendar, schedule: .standard, recurringMinutes: [series.id: 90])
        for remaining in [0, 30, 90] {
            let first = DeadlineDayInput(day: tomorrow, calendar: calendar, schedule: .standard,
                                         recurringMinutes: [series.id: remaining])
            let forecast = try DeadlineForecast(days: [prep, first, next], asOf: time(570), calendar: calendar, tasks: [series])
            // 75 usable minutes remain after 09:30. An excess or a completed session cannot benefit Friday.
            #expect(forecast.days.map(\.recurringMinutes) == [0, max(0, remaining - 75), 90])
            #expect(forecast.risks.isEmpty)
        }
    }

    @Test func sessionWindowRejectsEarlyBlocksAndCombinesEligibleDaysWithTheOccurrence() throws {
        let series = id("alternate")
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let friday = today.adding(days: 2, calendar: calendar)
        let days = [today, tomorrow, friday].map { day in
            DeadlineDayInput(day: day, calendar: calendar, schedule: .standard,
                             events: [event("work", 600..<620, on: day)], links: ["work": series],
                             recurringMinutes: day == friday ? [series: 60] : [:])
        }
        let forecast = try DeadlineForecast(days: days, asOf: time(540), calendar: calendar,
                                            recurrenceRules: [series: .daily(interval: 2)])
        #expect(forecast.days.map(\.recurringMinutes) == [0, 0, 20])
        #expect(forecast.days.map(\.freeMinutes) == [520, 520, 500])
    }

    @Test func overdueAndEarlierWorkCarryForwardWithoutHistoricalCapacity() throws {
        let yesterday = today.adding(days: -1, calendar: calendar)
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let days = [DeadlineDayInput(day: today, calendar: calendar, schedule: .standard),
                    DeadlineDayInput(day: tomorrow, calendar: calendar, schedule: .standard)]
        let tasks = [task("later", 120, due: due(tomorrow, hour: 10)), task("late", 100, due: due(yesterday)),
                     task("today", 25, due: due(today)), task("earlier", 20, due: due(today, hour: 16))]
        let result = try DeadlineForecast(days: days, asOf: time(1020), calendar: calendar, tasks: tasks)
        #expect(result.risks.map(\.isOverdue) == [true, true, false, false])
        #expect(result.risks.map(\.known.freeMinutes) == [0, 0, 60, 120])
        #expect(result.risks.map(\.known.nominalOpenMinutes) == [100, 120, 145, 265])
        #expect(result.risks.map(\.known.nominalShortfallMinutes) == [100, 120, 85, 145])
    }

    @Test func lateBlocksOnlyReduceBacklogAtSubsequentLimitsAndCannotCoverOtherTasks() throws {
        let yesterday = today.adding(days: -1, calendar: calendar)
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let late = task("late", 60, due: due(yesterday))
        let tasks = [late, task("current", 20, due: due(today, hour: 10)),
                     task("next", 40, due: due(tomorrow))]
        let first = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                     events: [event("late-work", 570..<690)], links: ["late-work": late.id])
        let second = DeadlineDayInput(day: tomorrow, calendar: calendar, schedule: .standard)
        let forecast = try DeadlineForecast(days: [first, second], asOf: time(540), calendar: calendar,
                                            tasks: tasks, expectedMinutes: [late.id.key: 90])
        // At 10:00 only 30 minutes have been covered. The rest of the block helps by tomorrow.
        #expect(forecast.risks.map(\.known.nominalOpenMinutes) == [60, 50, 60])
        #expect(forecast.risks.map(\.known.correctedOpenMinutes) == [90, 80, 60])
        #expect(forecast.risks.map(\.known.freeMinutes) == [0, 30, 960])
    }

    @Test func historicalCorrectionPrecedesCreditAndBlocksStopAtTheDeadline() throws {
        let now = time(555)
        let item = task("work", 90, due: due(today, hour: 10, minute: 15))
        let samples = (1...3).map { daysAgo in
            EffortSample(source: .local, labels: [], estimateMinutes: 60, actualMinutes: 90,
                         completedAt: time(555, on: today.adding(days: -daysAgo, calendar: calendar)))
        }
        let factor = EffortStats.factor(source: .local, labels: [], samples: samples, now: now)
        let expected = EffortStats.expectedMinutes(estimate: 90, factor: factor)
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                     events: [event("block", 540..<630), event("busy", 585..<600),
                                              event("late", 660..<720)],
                                     links: ["block": item.id, "late": item.id])
        let result = try DeadlineForecast(days: [input], asOf: now, calendar: calendar, tasks: [item],
                                          expectedMinutes: [item.id.key: expected], workedMinutes: [item.id: 10])
        let risk = try #require(result.risks.first)
        // 45 usable future minutes before 10:15, plus 10 already worked.
        #expect(risk.known.freeMinutes == 0)
        #expect(risk.known.nominalOpenMinutes == 35)
        #expect(risk.known.correctedOpenMinutes == 80)
        #expect(risk.known.correctedShortfallMinutes == 80)
    }

    @Test func missingEstimatesStayVisibleAndOnlyTheSimulationUsesDefaults() throws {
        let missing = task("missing", nil, due: due(today, hour: 17, minute: 30))
        let tasks = [missing, missing, task("zero", 0, due: due(today)), task("negative", -5, due: due(today)),
                     task("known", 40, due: due(today))]
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                     events: [event("partial", 1020..<1030)], links: ["partial": missing.id])
        func forecast(_ fallback: Int?) throws -> [DeadlineForecast.Risk] {
            try DeadlineForecast(days: [input], asOf: time(1020), calendar: calendar, tasks: tasks,
                                 expectedMinutes: [missing.id.key: 100], workedMinutes: [id("negative"): 55],
                                 defaultTaskMinutes: fallback).risks
        }
        let baseline = try forecast(nil)
        let simulated = try forecast(30)
        #expect(baseline.allSatisfy { $0.simulated == nil })
        #expect(simulated.map(\.known) == baseline.map(\.known))
        #expect(simulated.map(\.missingEstimateCount) == [1, 3])
        #expect(simulated.map(\.known.correctedOpenMinutes) == [0, 40])
        #expect(simulated.compactMap { $0.simulated?.nominalOpenMinutes } == [20, 90])
        #expect(simulated.compactMap { $0.simulated?.correctedShortfallMinutes } == [0, 40])
    }

    @Test func earliestAnchorWinsAndTiedDeadlinesHaveOneStableRow() throws {
        let limit = due(today, hour: 11)
        var child = task("child", 30, due: due(today))
        child.epic = EpicInfo(id: "parent", number: 1, title: "Parent", due: limit, isEpic: true)
        var completed = task("done", 90, due: limit)
        completed.isCompleted = true
        var recurring = task("recurring", 60, due: limit)
        recurring.recurrence = Recurrence(rule: .daily(interval: 1), start: today, end: nil, count: nil)
        let tasks = [child, completed, recurring, task("undated", nil, due: nil), task("anchor", 15, due: nil),
                     task("series", 10, due: limit), task("own", 20, due: limit)]
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard)
        let result = try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar, tasks: tasks,
                                          anchors: [child.id: due(today, hour: 12), id("anchor"): limit, id("own"): due(today)],
                                          recurringTaskIDs: [id("series")])
        #expect(result.risks.map(\.deadline) == [limit])
        let risk = try #require(result.risks.first)
        #expect(risk.taskIDs == [id("anchor"), id("child"), id("own")])
        #expect(risk.known.nominalOpenMinutes == 65)
        #expect(risk.missingEstimateCount == 0)
    }

    @Test func competingBlocksOccupyTimeOnceAndGiveNoCreditForDisputedMinutes() throws {
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                     events: [event("first", 540..<600), event("second", 570..<630)],
                                     links: ["first": id("a"), "second": id("b")])
        let result = try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar,
                                          tasks: [task("a", 60, due: due(today)), task("b", 60, due: due(today))])
        #expect(result.days.map(\.freeMinutes) == [450])
        #expect(result.risks.map(\.known.nominalOpenMinutes) == [60])
    }

    @Test func timedOccurrenceCompetesWithOneOffWorkAtTheSameDeadline() throws {
        let ten = due(today, hour: 10)
        var daily = task("daily", 60, due: ten)
        daily.priority = .p1
        daily.recurrence = Recurrence(rule: .daily(interval: 1), start: today, end: nil, count: nil)
        let once = task("once", 60, due: ten)
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                     overrides: [today: .hours(WorkHours(startMinutes: 540, endMinutes: 1020))],
                                     recurringMinutes: [daily.id: 60])
        let forecast = try DeadlineForecast(days: [input], asOf: time(510), calendar: calendar,
                                            tasks: [daily, once], checkpoints: [ten, due(today)],
                                            expectedMinutes: [once.id.key: 75], defaultTaskMinutes: 30)
        let risk = try #require(forecast.risks.first)
        #expect(risk.taskIDs == [once.id])
        #expect(risk.occurrenceIDs == [daily.id])
        #expect(risk.known.freeMinutes == 0)
        #expect(risk.known.nominalOpenMinutes == 60)
        #expect(risk.known.nominalShortfallMinutes == 60)
        #expect(risk.known.correctedShortfallMinutes == 75)
        #expect(risk.simulated == risk.known)
        #expect(forecast.days.map(\.freeMinutes) == [420])
        #expect(forecast.risks.last?.known.freeMinutes == 420)
    }

    @Test func otherSeriesConstrainProjectDeadlinesWithoutAddingPrivateRows() throws {
        let ten = due(today, hour: 10)
        let early = id("early"), late = id("late")
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                     recurringMinutes: [early: 30, late: 60, id("untimed"): 240])
        let forecast = try DeadlineForecast(days: [input], asOf: time(510), calendar: calendar,
                                            tasks: [task("project", 60, due: ten)], checkpoints: [due(today, hour: 12)],
                                            recurringDueDates: [early: ten, late: due(today, hour: 11)])
        #expect(forecast.risks.map(\.deadline) == [ten, due(today, hour: 12)])
        #expect(forecast.risks.allSatisfy { $0.occurrenceIDs.isEmpty })
        #expect(forecast.risks.map(\.known.freeMinutes) == [30, 90])
        #expect(forecast.risks.map(\.known.nominalShortfallMinutes) == [30, 0])
    }

    @Test func timedOccurrencesUseOnlyPreparationAndBlocksAvailableByEachLimit() throws {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let ten = due(tomorrow, hour: 10)
        var series = task("weekly", 240, due: ten)
        series.recurrence = Recurrence(rule: .weekly(interval: 1, weekdays: [5]), start: tomorrow, end: nil, count: nil)
        let prep = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                    events: [event("prep", 1050..<1080)], links: ["prep": series.id])
        let day = DeadlineDayInput(day: tomorrow, calendar: calendar, schedule: .standard,
                                   events: [event("work", 570..<630, on: tomorrow)], links: ["work": series.id],
                                   recurringMinutes: [series.id: 90])
        let result = try DeadlineForecast(days: [prep, day], asOf: time(1050), calendar: calendar,
                                          tasks: [series], checkpoints: [due(tomorrow, hour: 11), due(tomorrow)])
        // 30 minutes on the previous day and 30 before 10:00 leave 30 minutes to reserve by 10:00.
        #expect(result.risks.map(\.deadline) == [ten, due(tomorrow, hour: 11), due(tomorrow)])
        #expect(result.risks.map(\.known.freeMinutes) == [0, 60, 480])
        #expect(result.days.last?.recurringMinutes == 0)
    }

    @Test func projectedClockTimeUsesEachDaysActualEffortAndSkipsClosedOccurrences() throws {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        var series = task("daily", 60, due: due(today, hour: 10))
        series.recurrence = Recurrence(rule: .daily(interval: 1), start: today, end: nil, count: nil)
        let closed = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                      recurringMinutes: [series.id: 0])
        let next = DeadlineDayInput(day: tomorrow, calendar: calendar, schedule: .standard,
                                    recurringMinutes: [series.id: 90])
        let forecast = try DeadlineForecast(days: [closed, next], asOf: time(1080), calendar: calendar,
                                            tasks: [series], checkpoints: [due(tomorrow, hour: 11)])
        #expect(forecast.risks.map(\.deadline) == [due(tomorrow, hour: 10), due(tomorrow, hour: 11)])
        #expect(forecast.risks.map(\.known.nominalShortfallMinutes) == [30, 0])
        #expect(forecast.risks.map(\.known.freeMinutes) == [0, 30])
    }

    @Test func projectedOccurrenceUsesWallTimeAcrossBothClockChanges() throws {
        for (day, expected) in [(PlanDay(year: 2026, month: 3, day: 29), 60), (PlanDay(year: 2026, month: 10, day: 25), 180)] {
            let previous = day.adding(days: -1, calendar: calendar)
            var daily = task("daily", 60, due: due(previous, hour: 4))
            daily.recurrence = Recurrence(rule: .daily(interval: 1), start: previous, end: nil, count: nil)
            let input = DeadlineDayInput(day: day, calendar: calendar, schedule: .standard,
                                         overrides: [day: .hours(WorkHours(startMinutes: 60, endMinutes: 360))],
                                         recurringMinutes: [daily.id: 60])
            let forecast = try DeadlineForecast(days: [input], asOf: time(0, on: day), calendar: calendar, tasks: [daily])
            #expect(forecast.risks.map(\.deadline) == [due(day, hour: 4)])
            #expect(forecast.risks.map(\.known.freeMinutes) == [expected])
        }
    }

    @Test func timedLimitKeepsMeetingBufferAndOnlyReservesRecurringWorkThatCannotFitLater() throws {
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard, bufferMinutes: 15,
                                     events: [event("meeting", 605..<645)], recurringMinutes: [id("daily"): 400])
        let tasks = [task("a", 50, due: due(today, hour: 10)), task("b", 20, due: due(today, hour: 17))]
        let result = try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar, tasks: tasks)
        // The meeting blocks 09:50–11:00. Of the 470 free minutes, 70 remain after recurring work.
        #expect(result.risks.map(\.known.freeMinutes) == [50, 70])
        #expect(result.risks.map(\.known.nominalShortfallMinutes) == [0, 0])
    }

    @Test func additionalCalendarDeadlinesExposeBacklogEvenWithoutANewTask() throws {
        let late = task("late", 50, due: due(today.adding(days: -1, calendar: calendar)))
        let checkpoint = due(today, hour: 10)
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard)
        let result = try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar, tasks: [late],
                                          checkpoints: [checkpoint, checkpoint, due(today)])
        #expect(result.risks.map(\.taskIDs) == [[late.id], [], []])
        #expect(result.risks.map(\.known.nominalOpenMinutes) == [50, 50, 50])
        #expect(result.risks.map(\.known.freeMinutes) == [0, 60, 540])
    }

    @Test func overflowingEstimatesHistoryAndSimulationsThrowInsteadOfWrapping() throws {
        let input = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard)
        let large = task("large", Int.max, due: due(today))
        let small = task("small", 1, due: due(today))
        let unknown = task("missing", nil, due: due(today))
        let limit = try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar, tasks: [large])
        #expect(limit.risks.first?.known.nominalOpenMinutes == Int.max)
        let overflow = DeadlineForecast.CalculationError.minuteOverflow
        #expect(throws: overflow) {
            try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar, tasks: [large, small])
        }
        #expect(throws: overflow) {
            try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar,
                                 tasks: [small, task("other", 1, due: due(today))], expectedMinutes: [small.id.key: Int.max])
        }
        #expect(throws: overflow) {
            try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar,
                                 tasks: [large, unknown], defaultTaskMinutes: 1)
        }
        #expect(throws: overflow) {
            try DeadlineForecast(days: [input], asOf: time(540), calendar: calendar,
                                 tasks: [unknown, task("other", nil, due: due(today))], defaultTaskMinutes: Int.max)
        }
    }

    @Test func overflowingCreditsAndRecurringEffortThrow() {
        let item = task("task", 15, due: due(today))
        let block = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                     events: [event("one", 540..<541)], links: ["one": item.id])
        let overflow = DeadlineForecast.CalculationError.minuteOverflow
        #expect(throws: overflow) {
            try DeadlineForecast(days: [block], asOf: time(540), calendar: calendar, tasks: [item],
                                 workedMinutes: [item.id: Int.max])
        }
        let series = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard,
                                      recurringMinutes: [id("one"): Int.max, id("two"): 1])
        #expect(throws: overflow) {
            try DeadlineForecast(days: [series], asOf: time(540), calendar: calendar)
        }
    }

    @Test func missingSnapshotsAndDuplicateDaysAreNeverCountedAsCoverage() {
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let first = DeadlineDayInput(day: today, calendar: calendar, schedule: .standard)
        let third = DeadlineDayInput(day: today.adding(days: 2, calendar: calendar), calendar: calendar, schedule: .standard)
        #expect(throws: DeadlineForecast.CoverageError.missingDay(tomorrow)) {
            try DeadlineForecast(days: [first, third], asOf: time(0), calendar: calendar)
        }
        #expect(throws: DeadlineForecast.CoverageError.missingDay(tomorrow)) {
            try DeadlineForecast(days: [first], asOf: time(0), calendar: calendar,
                                 tasks: [task("later", 15, due: due(tomorrow))])
        }
        #expect(throws: DeadlineForecast.CoverageError.duplicateDay(today)) {
            try DeadlineForecast(days: [first, first], asOf: time(0), calendar: calendar)
        }
    }

    @Test func callerCanSupplyMoreThanAYearWithoutTruncationOrRoundingSmallGaps() throws {
        let hours = WorkHours(startMinutes: 540, endMinutes: 547)
        let schedule = WeekSchedule(hoursByWeekday: Dictionary(uniqueKeysWithValues: (1...7).map { ($0, hours) }))
        let days = (0...400).map { offset in
            DeadlineDayInput(day: today.adding(days: offset, calendar: calendar), calendar: calendar, schedule: schedule)
        }
        let limit = due(today.adding(days: 400, calendar: calendar))
        let result = try DeadlineForecast(days: days, asOf: time(0), calendar: calendar,
                                          tasks: [task("long", 3_000, due: limit)])
        #expect(result.days.count == 401)
        #expect(result.risks.map(\.known.freeMinutes) == [2_807])
        #expect(result.risks.map(\.known.nominalShortfallMinutes) == [193])
    }
}
