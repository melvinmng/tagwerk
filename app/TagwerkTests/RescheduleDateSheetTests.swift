import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct RescheduleDateSheetTests {
    private let calendar = testCalendar()
    private let now = testNow()
    private let tuesday = PlanDay(year: 2026, month: 11, day: 17)
    private let friday = DueDate(year: 2026, month: 11, day: 20, hour: 15, minute: 30)

    @Test func planningPrefersTuesdayAssignmentOverFridayDueDate() {
        let date = RescheduleDateSheet.initialDate(due: friday, planning: true, plannedDay: tuesday,
                                                   calendar: calendar, now: now)
        #expect(date == tuesday.startDate(in: calendar))
    }

    @Test func planningUsesAssignmentWhenThereIsNoDueDate() {
        let date = RescheduleDateSheet.initialDate(due: nil, planning: true, plannedDay: tuesday,
                                                   calendar: calendar, now: now)
        #expect(date == tuesday.startDate(in: calendar))
    }

    @Test func planningWithoutAssignmentUsesDueDate() {
        let date = RescheduleDateSheet.initialDate(due: friday, planning: true, plannedDay: nil,
                                                   calendar: calendar, now: now)
        #expect(date == friday.startDate(in: calendar))
    }

    @Test func planningWithoutAssignmentOrDueDateUsesToday() {
        let date = RescheduleDateSheet.initialDate(due: nil, planning: true, plannedDay: nil,
                                                   calendar: calendar, now: now)
        #expect(date == now)
    }

    @Test func dueModeUsesFridayDueDateAndTimeEvenWhenTuesdayIsPlanned() {
        let date = RescheduleDateSheet.initialDate(due: friday, planning: false, plannedDay: tuesday,
                                                   calendar: calendar, now: now)
        #expect(date == friday.startDate(in: calendar))
    }

    @Test func dueModeWithoutDueDateUsesTodayEvenWhenTuesdayIsPlanned() {
        let date = RescheduleDateSheet.initialDate(due: nil, planning: false, plannedDay: tuesday,
                                                   calendar: calendar, now: now)
        #expect(date == now)
    }

    @Test(arguments: ["de_DE", "en_US"])
    func dueConfirmationUsesSelectedLocalDayAndOriginalTime(localeID: String) throws {
        var local = calendar
        local.timeZone = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        let locale = Locale(identifier: localeID)
        let selection = DueDate(year: 2027, month: 1, day: 1, hour: 0, minute: 5).startDate(in: local)
        let expected = DueDate(year: 2027, month: 1, day: 1, hour: 15, minute: 30).startDate(in: local)
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale,
                                     calendar: local, timeZone: local.timeZone)
        let label = RescheduleDateSheet.dueConfirmation(due: friday, selection: selection, calendar: local, locale: locale)
        #expect(label == expected.formatted(style))
    }

    @Test func dueConfirmationOmitsTimeForAllDayAndMissingDueDates() {
        let locale = Locale(identifier: "de_DE")
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale,
                                     calendar: calendar, timeZone: calendar.timeZone)
        for due in [nil, DueDate(year: 2026, month: 11, day: 20)] {
            let label = RescheduleDateSheet.dueConfirmation(due: due, selection: now, calendar: calendar, locale: locale)
            #expect(label == now.formatted(style))
        }
    }

    @Test func dueConfirmationKeepsExplicitMidnight() {
        let midnight = DueDate(year: 2026, month: 11, day: 20, hour: 0)
        let locale = Locale(identifier: "de_DE")
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale,
                                     calendar: calendar, timeZone: calendar.timeZone)
        let label = RescheduleDateSheet.dueConfirmation(due: midnight, selection: now, calendar: calendar, locale: locale)
        #expect(label.contains(midnight.startDate(in: calendar).formatted(style)))
    }

    @Test func dueConfirmationKeepsStoredTimeAcrossBerlinSpringGap() {
        let due = DueDate(year: 2026, month: 3, day: 28, hour: 2, minute: 30)
        let selection = DueDate(year: 2026, month: 3, day: 29).startDate(in: calendar)
        let locale = Locale(identifier: "de_DE")
        let style = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale,
                                     calendar: calendar, timeZone: calendar.timeZone)
        let label = RescheduleDateSheet.dueConfirmation(due: due, selection: selection, calendar: calendar, locale: locale)
        #expect(label.contains(due.startDate(in: calendar).formatted(style)))
    }
}
