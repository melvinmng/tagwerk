import Foundation
import Testing
@testable import TagwerkCore

struct PlanDayTests {
    @Test func planDay_survivesTimeZoneChange() {
        let day = PlanDay(year: 2026, month: 11, day: 20)
        let newYork = makeCalendar("America/New_York")
        #expect(PlanDay(date: day.startDate(in: newYork), calendar: newYork) == day)
        #expect(newYork.component(.day, from: day.startDate(in: newYork)) == 20)
    }

    @Test func planDay_addingAcrossDST_isCalendarDay() {
        let calendar = makeCalendar()
        let next = PlanDay(year: 2026, month: 3, day: 28).adding(days: 1, calendar: calendar)
        #expect(next == PlanDay(year: 2026, month: 3, day: 29))
        #expect(calendar.component(.hour, from: next.startDate(in: calendar)) == 0)
    }

    @Test func planDay_weekdayAndOrdering() {
        let calendar = makeCalendar()
        #expect(PlanDay(year: 2026, month: 11, day: 18).weekday(in: calendar) == 4)  // Wednesday
        #expect(PlanDay(year: 2026, month: 11, day: 30) < PlanDay(year: 2026, month: 12, day: 1))
        #expect(PlanDay(DueDate(year: 2026, month: 11, day: 20, hour: 9, minute: 0)) == PlanDay(year: 2026, month: 11, day: 20))
    }

    @Test func planDay_daysTo_countsCalendarDaysAcrossDST() {
        let berlin = makeCalendar("Europe/Berlin")
        let before = PlanDay(year: 2026, month: 3, day: 27)
        let after = PlanDay(year: 2026, month: 3, day: 30)
        #expect(before.days(to: after, calendar: berlin) == 3)
        #expect(after.days(to: before, calendar: berlin) == -3)
        #expect(before.days(to: before, calendar: berlin) == 0)
        let fallBefore = PlanDay(year: 2026, month: 10, day: 24)
        #expect(fallBefore.days(to: PlanDay(year: 2026, month: 10, day: 26), calendar: berlin) == 2)
        #expect(PlanDay(year: 2026, month: 12, day: 25).days(to: PlanDay(year: 2027, month: 1, day: 5), calendar: berlin) == 11)
    }

    @Test func planDay_dstDayLengthAndWallMinutes() {
        let berlin = makeCalendar("Europe/Berlin")
        let spring = PlanDay(year: 2026, month: 3, day: 29)
        let fall = PlanDay(year: 2026, month: 10, day: 25)
        let normal = PlanDay(year: 2026, month: 11, day: 18)
        #expect(spring.dayLengthMinutes(in: berlin) == 23 * 60)
        #expect(fall.dayLengthMinutes(in: berlin) == 25 * 60)
        #expect(normal.dayLengthMinutes(in: berlin) == 24 * 60)
        // 09:00 wall clock on spring-forward day is 8 elapsed hours after midnight, not 9.
        #expect(spring.elapsedMinutes(forWallMinutes: 9 * 60, calendar: berlin) == 8 * 60)
        #expect(berlin.component(.hour, from: spring.date(wallMinutes: 9 * 60, calendar: berlin)) == 9)
        // 09:00 wall clock on fall-back day is 10 elapsed hours after midnight.
        #expect(fall.elapsedMinutes(forWallMinutes: 9 * 60, calendar: berlin) == 10 * 60)
        #expect(berlin.component(.hour, from: fall.date(wallMinutes: 9 * 60, calendar: berlin)) == 9)
    }
}

struct WorkScheduleTests {
    let calendar = makeCalendar()

    @Test func workHours_standardWeek() {
        #expect(workHours(on: PlanDay(year: 2026, month: 11, day: 18), schedule: .standard, overrides: [:], calendar: calendar)
                == WorkHours(startMinutes: 540, endMinutes: 1080))
        #expect(workHours(on: PlanDay(year: 2026, month: 11, day: 21), schedule: .standard, overrides: [:], calendar: calendar) == nil)
    }

    @Test func workHours_overrideWins() {
        let saturday = PlanDay(year: 2026, month: 11, day: 21)
        let wednesday = PlanDay(year: 2026, month: 11, day: 18)
        let overrides: [PlanDay: DayOverride] = [saturday: .hours(WorkHours(startMinutes: 600, endMinutes: 1200)), wednesday: .off]
        #expect(workHours(on: saturday, schedule: .standard, overrides: overrides, calendar: calendar)
                == WorkHours(startMinutes: 600, endMinutes: 1200))
        #expect(workHours(on: wednesday, schedule: .standard, overrides: overrides, calendar: calendar) == nil)
    }

    @Test func weekSchedule_codableRoundTrip() throws {
        let data = try JSONEncoder().encode(WeekSchedule.standard)
        #expect(try JSONDecoder().decode(WeekSchedule.self, from: data) == .standard)
    }

    @Test func hoursCopy_updatesOnlyOtherActiveWeekdaysAndKeepsDateOverrides() throws {
        let source = WorkHours(startMinutes: 495, endMinutes: 1045)
        let other = WorkHours(startMinutes: 540, endMinutes: 1080)
        let original = WeekSchedule(hoursByWeekday: [2: source, 4: other, 6: other, 7: other])
        var schedule = original
        let copy = try #require(schedule.hoursCopy(from: 2))
        #expect(copy.hours == source)
        #expect(copy.destinationWeekdays == [4, 6, 7])
        #expect(schedule == original)

        let applied = schedule.applyHoursCopy(copy)
        #expect(applied)
        #expect(schedule.hoursByWeekday == [2: source, 4: source, 6: source, 7: source])

        let wednesday = PlanDay(year: 2026, month: 11, day: 18)
        let friday = PlanDay(year: 2026, month: 11, day: 20)
        let overrides: [PlanDay: DayOverride] = [wednesday: .off, friday: .hours(other)]
        #expect(workHours(on: wednesday, schedule: schedule, overrides: overrides, calendar: calendar) == nil)
        #expect(workHours(on: friday, schedule: schedule, overrides: overrides, calendar: calendar) == other)
    }

    @Test(arguments: [
        WorkHours(startMinutes: 540, endMinutes: 540),
        WorkHours(startMinutes: 1080, endMinutes: 540),
        WorkHours(startMinutes: -1, endMinutes: 540),
        WorkHours(startMinutes: 540, endMinutes: 1440)
    ])
    func hoursCopy_rejectsInvalidSourceHours(_ hours: WorkHours) {
        var schedule = WeekSchedule.standard
        schedule.hoursByWeekday[2] = hours
        #expect(schedule.hoursCopy(from: 2) == nil)
    }

    @Test func hoursCopy_requiresAnActiveSourceAndDestination() {
        let schedule = WeekSchedule(hoursByWeekday: [2: WorkHours(startMinutes: 0, endMinutes: 1439)])
        #expect(schedule.hoursCopy(from: 1) == nil)
        #expect(schedule.hoursCopy(from: 2) == nil)
        #expect(WeekSchedule.standard.hoursCopy(from: 7) == nil)
    }

    @Test func hoursCopy_rejectsChangesToConfirmedSourceOrScope() throws {
        let copy = try #require(WeekSchedule.standard.hoursCopy(from: 2))
        let changedSource = WorkHours(startMinutes: 0, endMinutes: 1439)
        var schedule = WeekSchedule.standard
        schedule.hoursByWeekday[2] = changedSource
        let withChangedSource = schedule
        let appliedAfterSourceChange = schedule.applyHoursCopy(copy)
        #expect(!appliedAfterSourceChange)
        #expect(schedule == withChangedSource)

        schedule = .standard
        schedule.hoursByWeekday[7] = changedSource
        let withChangedScope = schedule
        let appliedAfterScopeChange = schedule.applyHoursCopy(copy)
        #expect(!appliedAfterScopeChange)
        #expect(schedule == withChangedScope)
    }
}

struct CapacityTests {
    let nineToSix = WorkHours(startMinutes: 540, endMinutes: 1080)

    private func input(busy: [Range<Int>] = [], blocks: [Range<Int>] = [], untimed: Int = 0,
                       hours: WorkHours? = nil) -> CapacityInput {
        CapacityInput(hours: hours ?? nineToSix, lunchStartMinutes: 720, lunchMinutes: 60, bufferMinutes: 10,
                      busyIntervals: busy, untimedPlannedMinutes: untimed, estimatedCount: 0, blockIntervals: blocks)
    }

    @Test func capacity_noEvents() {
        #expect(capacity(input()).availableMinutes == 480)
    }

    @Test func capacity_eventWithBuffer() {
        #expect(capacity(input(busy: [600..<660])).availableMinutes == 400)
    }

    @Test func capacity_adjacentEventsShareBuffer() {
        #expect(capacity(input(busy: [600..<660, 660..<720])).availableMinutes == 350)
    }

    @Test func capacity_eventOverlappingLunch() {
        #expect(capacity(input(busy: [690..<750])).availableMinutes == 440)
    }

    @Test func capacity_onlyBlocksAreLoad() {
        // 120 min of tasks without a time and a block of 3 h: 480 available, only the block is planned.
        let result = capacity(input(blocks: [840..<1020], untimed: 120))
        #expect(result.availableMinutes == 480)
        #expect(result.plannedMinutes == 180)
        #expect(result.freeMinutes == 300)
        #expect(result.untimedMinutes == 120)
        #expect(!result.isOverbooked)
    }

    @Test func capacity_untimedBeyondTheDay_isNoOverbooking() {
        let result = capacity(input(untimed: 540))
        #expect(result.freeMinutes == 480)
        #expect(!result.isOverbooked)
        #expect(result.untimedOverflowMinutes == 60)
    }

    private func now(_ minutes: Int, busy: [Range<Int>] = [], blocks: [Range<Int>] = [], untimed: Int = 0) -> DayCapacity {
        var value = input(busy: busy, blocks: blocks, untimed: untimed)
        value.nowMinutes = minutes
        return capacity(value)
    }

    @Test func capacity_withNow_countsOnlyRemainingWorkTime() {
        let result = now(14 * 60)
        #expect(result.remainingMinutes == 240)
        #expect(result.availableMinutes == 480)
    }

    @Test func capacity_withNow_partOfRunningEventAndBuffer() {
        #expect(now(14 * 60, busy: [810..<900]).remainingMinutes == 170)  // 14:00–15:10 blocked
    }

    @Test func capacity_withNow_countsBlocksAheadOnly() {
        // Block 13:00–15:00 is half over at 14:00; 30 min of tasks without a time use no free time.
        #expect(now(14 * 60, blocks: [780..<900], untimed: 30).remainingMinutes == 240 - 60)
    }

    @Test func capacity_nowAfterWork_remainingZero() {
        #expect(now(19 * 60).remainingMinutes == 0)
    }

    @Test func capacity_nowBeforeWork_remainingEqualsAvailable() {
        #expect(now(7 * 60).remainingMinutes == 480)
    }

    @Test func capacity_withoutNow_hasNoRemaining() {
        #expect(capacity(input()).remainingMinutes == nil)
    }

    @Test func capacity_dayOff() {
        let result = capacity(CapacityInput(hours: nil, lunchStartMinutes: 720, lunchMinutes: 60, bufferMinutes: 10,
                                            busyIntervals: [], untimedPlannedMinutes: 30, estimatedCount: 1))
        #expect(result.availableMinutes == 0)
        #expect(result.isDayOff)
        #expect(!result.isOverbooked)
    }

    @Test func busyIntervals_skipsAllDayFreeAndLinked() {
        let calendar = makeCalendar()
        let day = PlanDay(year: 2026, month: 11, day: 18)
        func event(_ id: String, _ start: Int, _ end: Int, allDay: Bool = false, busy: Bool = true) -> CalendarEvent {
            CalendarEvent(id: id, externalID: nil, calendarID: "c", title: id,
                          start: instant(2026, 11, 18, start / 60, start % 60), end: instant(2026, 11, 18, end / 60, end % 60),
                          isAllDay: allDay, url: nil, isBusy: busy, version: "1")
        }
        let events = [event("a", 600, 660), event("b", 0, 1439, allDay: true), event("c", 700, 760, busy: false), event("d", 800, 860)]
        #expect(busyIntervals(events: events, on: day, calendar: calendar, excluding: ["d"]) == [600..<660])
    }

    @Test func busyIntervals_clipsMultiDayEvent() {
        let calendar = makeCalendar()
        let event = CalendarEvent(id: "n", externalID: nil, calendarID: "c", title: "Nacht",
                                  start: instant(2026, 11, 17, 22, 0), end: instant(2026, 11, 18, 2, 0),
                                  isAllDay: false, url: nil, isBusy: true, version: "1")
        #expect(busyIntervals(events: [event], on: PlanDay(year: 2026, month: 11, day: 18), calendar: calendar, excluding: []) == [0..<120])
    }
}
