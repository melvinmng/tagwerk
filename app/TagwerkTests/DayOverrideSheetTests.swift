import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct DayOverrideSheetTests {
    @Test
    func savedDayOffKeepsTheCustomWeekdayHoursVisible() {
        let calendar = Calendar(identifier: .gregorian)
        let friday = PlanDay(year: 2026, month: 12, day: 11)
        let hours = WorkHours(startMinutes: 495, endMinutes: 975)
        let schedule = WeekSchedule(hoursByWeekday: [6: hours])
        let sheet = DayOverrideSheet(day: friday, calendar: calendar, schedule: schedule, dayOverride: .off) { _ in }
        #expect(sheet.regularHours == hours)
        #expect(sheet.hasOverride)

        let regular = DayOverrideSheet(day: friday, calendar: calendar, schedule: schedule, dayOverride: nil) { _ in }
        #expect(regular.regularHours == hours)
        #expect(!regular.hasOverride)
        #expect(regular.editedHours == hours)
    }

    @Test(arguments: [
        PlanDay(year: 2026, month: 3, day: 29),
        PlanDay(year: 2026, month: 10, day: 25),
        PlanDay(year: 2026, month: 11, day: 18),
    ])
    func keepsBerlinWorkHoursInPickersAndSaveValue(day: PlanDay) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let expected = WorkHours(startMinutes: 9 * 60, endMinutes: 18 * 60)

        let currentOptions: [WorkHours?] = [expected, nil]
        for current in currentOptions {
            let sheet = DayOverrideSheet(day: day, calendar: calendar, schedule: .standard,
                                         dayOverride: current.map(DayOverride.hours) ?? .off) { _ in }

            #expect(PlanDay(date: sheet.start, calendar: calendar) == day)
            #expect(PlanDay(date: sheet.end, calendar: calendar) == day)
            #expect(calendar.dateComponents([.hour, .minute], from: sheet.start) == DateComponents(hour: 9, minute: 0))
            #expect(calendar.dateComponents([.hour, .minute], from: sheet.end) == DateComponents(hour: 18, minute: 0))
            #expect(sheet.editedHours == expected)
        }
    }
}

struct BlockTimingTests {
    @Test
    func changingStartOrDurationCanCrossTheDeadline() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Kathmandu"))
        let start = DueDate(year: 2026, month: 12, day: 31, hour: 23).startDate(in: calendar)
        let due = DueDate(year: 2027, month: 1, day: 1, hour: 0)
        let defaultBlock = BlockTiming(start: start, minutes: nil)

        #expect(defaultBlock.minutes == 60)
        #expect(defaultBlock.end == due.startDate(in: calendar))
        #expect(!defaultBlock.exceeds(due, calendar: calendar))
        #expect(!BlockTiming(start: start, minutes: 59).exceeds(due, calendar: calendar))
        #expect(BlockTiming(start: start, minutes: 61).exceeds(due, calendar: calendar))
        let later = BlockTiming(start: start.addingTimeInterval(60), minutes: nil)
        #expect(later.exceeds(due, calendar: calendar))
        #expect(!later.exceeds(nil, calendar: calendar))
    }

    @Test
    func dateOnlyDeadlineIncludesTheWholeLocalDayAcrossClockChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        for due in [DueDate(year: 2026, month: 3, day: 29), DueDate(year: 2026, month: 10, day: 25)] {
            let start = PlanDay(due).date(wallMinutes: 23 * 60 + 30, calendar: calendar)
            #expect(!BlockTiming(start: start, minutes: 29).exceeds(due, calendar: calendar))
            #expect(!BlockTiming(start: start, minutes: 30).exceeds(due, calendar: calendar))
            #expect(BlockTiming(start: start, minutes: 31).exceeds(due, calendar: calendar))
        }
    }

    @Test
    func elapsedDurationCrossesTheSpringClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let start = DueDate(year: 2026, month: 3, day: 29, hour: 1, minute: 30).startDate(in: calendar)
        let due = DueDate(year: 2026, month: 3, day: 29, hour: 3, minute: 30)
        #expect(!BlockTiming(start: start, minutes: 60).exceeds(due, calendar: calendar))
        #expect(BlockTiming(start: start, minutes: 61).exceeds(due, calendar: calendar))
    }
}
