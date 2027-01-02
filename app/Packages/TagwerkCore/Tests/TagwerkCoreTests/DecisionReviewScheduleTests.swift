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

    @Test func berlinReviewFollowsNewYorkWallTimeWithoutReplanning() throws {
        let day = PlanDay(year: 2027, month: 3, day: 20)
        let yesterday = day.adding(days: -1, calendar: calendar).startDate(in: calendar)
        var newYork = calendar
        newYork.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        // The US has already switched to summer time, Germany has not.
        for minutes in [540, 635] {
            let quiet = QuietHours(startMinutes: 480, endMinutes: minutes)
            let deliveries = DecisionReviewSchedule.deliveries(for: [day], earliest: yesterday, calendar: calendar) {
                quiet.shifted($0, calendar: calendar)
            }
            let berlinFire = try #require(deliveries[day])
            let parts = DecisionReviewSchedule.localComponents(for: berlinFire, calendar: calendar)
            #expect(parts.calendar == nil)
            #expect(parts.timeZone == nil)
            #expect(calendar.date(from: parts) == berlinFire)
            let destinationFire = try #require(newYork.date(from: parts))
            #expect(destinationFire == day.date(wallMinutes: minutes, calendar: newYork))
            #expect(destinationFire.timeIntervalSince(berlinFire) == 5 * 3600)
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
