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
}
