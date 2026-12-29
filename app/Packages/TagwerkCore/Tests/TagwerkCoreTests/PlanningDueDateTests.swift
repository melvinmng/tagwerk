import Foundation
import Testing
@testable import TagwerkCore

struct PlanningDueDateTests {
    @Test(arguments: [15 as Int?, nil])
    func onlyLaterCalendarDaysArePastDue(hour: Int?) {
        let due = DueDate(year: 2026, month: 3, day: 29, hour: hour)

        #expect(!PlanDay(year: 2026, month: 3, day: 28).isAfterDueDate(due))
        #expect(!PlanDay(year: 2026, month: 3, day: 29).isAfterDueDate(due))
        #expect(PlanDay(year: 2026, month: 3, day: 30).isAfterDueDate(due))
    }

    @Test func noDueDateMeansNoWarning() {
        #expect(!PlanDay(year: 2026, month: 3, day: 30).isAfterDueDate(nil))
    }

    @Test func selectionUsesThePlanningCalendarsTimeZoneAcrossDaylightSavingChange() throws {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
        var newYork = berlin
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))

        let due = DueDate(year: 2026, month: 3, day: 29, hour: 15)
        let sameDayAfterDue = DueDate(year: 2026, month: 3, day: 29, hour: 23).startDate(in: berlin)
        let midnightInBerlin = PlanDay(year: 2026, month: 3, day: 30).startDate(in: berlin)

        #expect(!PlanDay(date: sameDayAfterDue, calendar: berlin).isAfterDueDate(due))
        #expect(PlanDay(date: midnightInBerlin, calendar: berlin).isAfterDueDate(due))
        #expect(!PlanDay(date: midnightInBerlin, calendar: newYork).isAfterDueDate(due))
    }
}
