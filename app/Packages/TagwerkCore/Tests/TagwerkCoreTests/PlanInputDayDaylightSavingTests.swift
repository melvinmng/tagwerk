import Foundation
import Testing
@testable import TagwerkCore

/// On the days the clocks change, wall-clock times (work hours, lunch) and elapsed minutes (events, blocks, trips) differ by
/// an hour after the change. A plan input day has to relate them correctly: the capacity and the free stretches must be the
/// same as the capacity card shows (issue BUG-12).
struct PlanInputDayDaylightSavingTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.firstWeekday = 2
        return calendar
    }()
    let springForward = PlanDay(year: 2027, month: 3, day: 28)  // 02:00 -> 03:00, the day has 23 hours
    let fallBack = PlanDay(year: 2027, month: 10, day: 31)      // 03:00 -> 02:00, the day has 25 hours
    let work = WorkHours(startMinutes: 9 * 60, endMinutes: 17 * 60)

    private func event(_ day: PlanDay, from start: (Int, Int), to end: (Int, Int)) -> CalendarEvent {
        let startDate = day.date(wallMinutes: start.0 * 60 + start.1, calendar: calendar)
        let endDate = day.date(wallMinutes: end.0 * 60 + end.1, calendar: calendar)
        return CalendarEvent(id: "e", externalID: nil, calendarID: "c", title: "Termin", start: startDate, end: endDate,
                             isAllDay: false, url: nil, isBusy: true, version: "1")
    }

    private func input(_ day: PlanDay, lunch: Range<Int>? = nil, events: [CalendarEvent] = [], blocks: [Range<Int>] = []) -> PlanInputDay {
        PlanInputDay(day: day, hours: work, lunch: lunch, events: events, linkedEventIDs: [], deadlineCalendarIDs: [],
                     blocks: blocks, untimedPlannedMinutes: 0, bufferMinutes: 0, calendar: calendar)
    }

    /// The capacity the capacity card computes: everything in elapsed minutes.
    private func cardCapacity(_ day: PlanInputDay, lunch: Range<Int>?, events: [CalendarEvent]) -> Int {
        let elapsedHours = WorkHours(startMinutes: day.day.elapsedMinutes(forWallMinutes: work.startMinutes, calendar: calendar),
                                     endMinutes: day.day.elapsedMinutes(forWallMinutes: work.endMinutes, calendar: calendar))
        let elapsedLunch = lunch.map { day.day.elapsedMinutes(forWallMinutes: $0.lowerBound, calendar: calendar)
            ..< day.day.elapsedMinutes(forWallMinutes: $0.upperBound, calendar: calendar) }
        return capacity(CapacityInput(
            hours: elapsedHours, lunchStartMinutes: elapsedLunch?.lowerBound ?? 0, lunchMinutes: elapsedLunch?.count ?? 0,
            bufferMinutes: 0, busyIntervals: busyIntervals(events: events, on: day.day, calendar: calendar, excluding: []),
            untimedPlannedMinutes: 0, estimatedCount: 0)).availableMinutes
    }

    @Test func workHoursAreConvertedToElapsedMinutes() {
        #expect(input(springForward).elapsedHours == WorkHours(startMinutes: 8 * 60, endMinutes: 16 * 60))
        #expect(input(fallBack).elapsedHours == WorkHours(startMinutes: 10 * 60, endMinutes: 18 * 60))
        #expect(input(springForward, lunch: 720..<780).elapsedLunch == 660..<720)
    }

    @Test func springForward_eventAtTheEndOfTheDay_reducesTheAvailableTimeAsOnTheCapacityCard() {
        // 16:30-17:30 wall-clock ends half an hour after work ends at 17:00.
        let events = [event(springForward, from: (16, 30), to: (17, 30))]
        let day = input(springForward, events: events)
        #expect(day.availableMinutes == 450)
        #expect(day.availableMinutes == cardCapacity(day, lunch: nil, events: events))
    }

    @Test func fallBack_eventAtTheStartOfTheDay_reducesTheAvailableTimeAsOnTheCapacityCard() {
        let events = [event(fallBack, from: (8, 30), to: (9, 30))]
        let day = input(fallBack, events: events)
        #expect(day.availableMinutes == 450)
        #expect(day.availableMinutes == cardCapacity(day, lunch: nil, events: events))
    }

    @Test func lunchAfterTheChange_isCountedOnce() {
        let events = [event(springForward, from: (12, 0), to: (13, 0))]
        let day = input(springForward, lunch: 720..<780, events: events)
        // The event lies exactly in the lunch break, which blocks the hour once.
        #expect(day.availableMinutes == 420)
        #expect(day.availableMinutes == cardCapacity(day, lunch: 720..<780, events: events))
    }

    @Test func freeGaps_followTheElapsedWorkWindow() {
        let events = [event(springForward, from: (9, 0), to: (10, 0))]
        let day = input(springForward, events: events)
        // Work runs 08:00-16:00 elapsed; the event takes the first hour of it.
        #expect(freeGaps(day, fromMinutes: nil) == [540..<960])
        #expect(freeGaps(day, fromMinutes: nil).reduce(0) { $0 + $1.count } == day.availableMinutes)
    }

    @Test func freeGaps_onFallBack_startAfterTheRepeatedHour() {
        let day = input(fallBack, blocks: [600..<660])
        #expect(freeGaps(day, fromMinutes: nil) == [660..<1080])
    }

    @Test func leftoverPlacement_startsAtTheElapsedWorkStart_andStaysInsideTheWorkWindow() {
        let today = PlanDay(year: 2027, month: 3, day: 26)
        let day = input(springForward)
        let result = LeftoverPlacement.place(tasks: [.init(taskKey: "a", minutes: 60, due: nil, priority: nil)], days: [day],
                                             nowMinutes: nil, today: today)
        #expect(result.placed.first?.range == 480..<540)  // 09:00 wall-clock
        let start = springForward.startDate(in: calendar).addingTimeInterval(TimeInterval((result.placed.first?.range.lowerBound ?? 0) * 60))
        #expect(calendar.dateComponents([.hour, .minute], from: start).hour == 9)

        // A full day of work is exactly the elapsed window: one more hour does not fit.
        let full = LeftoverPlacement.place(tasks: [.init(taskKey: "a", minutes: 480, due: nil, priority: nil),
                                                   .init(taskKey: "b", minutes: 60, due: nil, priority: nil)],
                                           days: [day], nowMinutes: nil, today: today)
        #expect(full.placed.map(\.taskKey) == ["a"])
        #expect(full.unplaced == ["b"])
    }

    private func planInput(_ day: PlanInputDay, today: PlanDay) -> PlanInput {
        PlanInput(scope: .day, days: [day], tasks: [PlanInputTask(id: "local:a", source: .local, title: "a", due: nil, priority: nil,
                                                                  minutes: 30, important: false, plannedDay: nil, anchor: nil)],
                  today: today, nowMinutes: 0, timeZoneID: "Europe/Berlin", defaultTaskMinutes: 30)
    }

    private func validated(_ start: String, on day: PlanInputDay, today: PlanDay) -> [PlanViolation.Reason] {
        let block = PlanBlock(taskId: "local:a", start: start, minutes: 30, reason: "r")
        let output = PlanOutput.day(DayPlanOutput(blocks: [block], unscheduled: [], risks: [], estimates: []))
        return validate(output, input: planInput(day, today: today)).violations.map(\.reason)
    }

    @Test func validate_readsTheModelsTimesAsWallClock_onTheDayTheClocksChange() {
        let today = PlanDay(year: 2027, month: 3, day: 26)
        // 16:30-17:30 wall-clock is a busy event; work ends at 17:00.
        let day = input(springForward, events: [event(springForward, from: (16, 30), to: (17, 30))])
        #expect(validated("16:00", on: day, today: today).isEmpty)  // ends when the event starts
        #expect(validated("16:15", on: day, today: today) == [.overlapsEvent])
        #expect(validated("09:00", on: day, today: today).isEmpty)  // the first half hour of work
    }

    @Test func validate_blockAfterTheRepeatedHour_staysInsideTheWorkWindow() {
        let today = PlanDay(year: 2027, month: 10, day: 29)
        let day = input(fallBack)
        #expect(validated("16:30", on: day, today: today).isEmpty)
        #expect(validated("16:45", on: day, today: today) == [.outsideWorkHours])
    }

    @Test func modelJSON_showsWallClockTimes_onTheDayTheClocksChange() throws {
        let today = PlanDay(year: 2027, month: 3, day: 26)
        let day = input(springForward, events: [event(springForward, from: (16, 30), to: (17, 30))])
        let json = try #require(try JSONSerialization.jsonObject(with: planInput(day, today: today).modelJSON()) as? [String: Any])
        let first = try #require((json["days"] as? [[String: Any]])?.first)
        #expect(first["workStart"] as? String == "09:00")
        let slots = try #require(first["freeSlots"] as? [[String: String]])
        #expect(slots.first?["start"] == "09:00")
        #expect(slots.last?["end"] == "16:30")  // where the event starts
        let events = try #require(first["busyEvents"] as? [[String: String]])
        #expect(events.first?["start"] == "16:30")
    }

    @Test func wallClockAndElapsedMinutesConvertBothWays() {
        let day = input(springForward)
        #expect(day.elapsedMinutes(forWall: 9 * 60) == 8 * 60)
        #expect(day.wallMinutes(forElapsed: 8 * 60) == 9 * 60)
        let fall = input(fallBack)
        #expect(fall.elapsedMinutes(forWall: 9 * 60) == 10 * 60)
        #expect(fall.wallMinutes(forElapsed: 10 * 60) == 9 * 60)
        // An ordinary day changes nothing.
        let ordinary = input(PlanDay(year: 2027, month: 3, day: 29))
        #expect(ordinary.elapsedMinutes(forWall: 9 * 60) == 9 * 60)
        #expect(ordinary.wallMinutes(forElapsed: 9 * 60) == 9 * 60)
    }
}
