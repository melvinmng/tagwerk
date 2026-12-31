import Foundation
import Testing
@testable import TagwerkCore

struct DecisionReviewScheduleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    @Test func localNineSurvivesBothClockChangesAndTheMinimumDelayIsInclusive() {
        for day in [PlanDay(year: 2027, month: 3, day: 28), PlanDay(year: 2027, month: 10, day: 31)] {
            let nine = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 9))!
            let onTime = DecisionReviewSchedule.deliveries(for: [day, day], earliest: nine, calendar: calendar) { $0 }
            #expect(onTime == [day: nine])
            let late = DecisionReviewSchedule.deliveries(for: [day], earliest: nine.addingTimeInterval(1), calendar: calendar) { $0 }
            #expect(late.isEmpty)
        }
    }

    @Test func onlyTheFinalDeliveryTimeCountsAndOvernightHoldsExpire() {
        let day = PlanDay(year: 2027, month: 1, day: 11)
        let ten = day.date(wallMinutes: 600, calendar: calendar)
        let tomorrow = day.adding(days: 1, calendar: calendar)
        let held = DecisionReviewSchedule.deliveries(for: [day], earliest: ten, calendar: calendar) { _ in ten }
        #expect(held == [day: ten])
        let expired = DecisionReviewSchedule.deliveries(for: [day], earliest: ten, calendar: calendar) { _ in
            tomorrow.startDate(in: calendar)
        }
        #expect(expired.isEmpty)
    }
}
