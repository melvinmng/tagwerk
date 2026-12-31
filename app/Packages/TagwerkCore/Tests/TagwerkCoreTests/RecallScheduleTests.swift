import Foundation
import Testing
import TagwerkCore

struct RecallScheduleTests {
    private let start = PlanDay(year: 2028, month: 2, day: 28)

    @Test func successesUsePreviousEaseAndRoundUp() throws {
        let first = try RecallSchedule.review(.easy, on: start)
        #expect(first.dueDay == PlanDay(year: 2028, month: 2, day: 29))
        #expect(first.easeHundredths == 260)
        let second = try RecallSchedule.review(.hard, on: first.dueDay, previous: first)
        #expect(second.intervalDays == 6)
        #expect(second.easeHundredths == 246)
        let third = try RecallSchedule.review(.easy, on: second.dueDay, previous: second)
        #expect(third.intervalDays == 15)
        #expect(third.repetitions == 3)
        #expect(third.easeHundredths == 256)
        #expect(try RecallSchedule.review(.easy, on: second.dueDay, previous: second) == third)
    }

    @Test func lateLapseRestartsFromActualReviewAndRetainsReducedEase() throws {
        let first = try RecallSchedule.review(.easy, on: start)
        let second = try RecallSchedule.review(.easy, on: first.dueDay, previous: first)
        let late = PlanDay(year: 2028, month: 12, day: 31)
        let lapse = try RecallSchedule.review(.again, on: late, previous: second)
        #expect(lapse.repetitions == 0)
        #expect(lapse.easeHundredths == 216)
        #expect(lapse.dueDay == PlanDay(year: 2029, month: 1, day: 1))
        let retry = try RecallSchedule.review(.hard, on: late, previous: lapse)
        #expect(retry.repetitions == 1)
        #expect(retry.intervalDays == 1)
        #expect(retry.easeHundredths == 202)
        #expect(try RecallSchedule.review(.easy, on: retry.dueDay, previous: retry).intervalDays == 6)
    }

    @Test func berlinDayBoundariesDuringBothClockChanges() throws {
        let calendar = makeCalendar()
        for (month, day, minutes) in [(3, 29, 1380), (10, 25, 1500)] {
            let review = PlanDay(date: instant(2026, month, day, 23, 59, in: calendar), calendar: calendar)
            #expect(review.dayLengthMinutes(in: calendar) == minutes)
            let schedule = try RecallSchedule.review(.hard, on: review)
            #expect(!schedule.isDue(on: review))
            #expect(schedule.dueDay == PlanDay(year: 2026, month: month, day: day + 1))
            #expect(schedule.isDue(on: schedule.dueDay))
            #expect(schedule.isDue(on: PlanDay(year: 2026, month: month, day: day + 2)))
        }
    }

    @Test func travelPreservesCivilDueDay() throws {
        let time = instant(2028, 2, 29, 1, in: makeCalendar("UTC"))
        let west = PlanDay(date: time, calendar: makeCalendar("America/Los_Angeles"))
        let east = PlanDay(date: time, calendar: makeCalendar("Asia/Tokyo"))
        let schedule = try RecallSchedule.review(.again, on: west)
        #expect(west == start)
        #expect(!schedule.isDue(on: west))
        #expect(schedule.isDue(on: east))
        #expect(schedule.dueDay == east)
    }

    @Test func longSequencesBoundIntervalAndEase() throws {
        var schedule = try RecallSchedule.review(.easy, on: start)
        for _ in 0..<25 {
            schedule = try RecallSchedule.review(.easy, on: schedule.dueDay, previous: schedule)
        }
        #expect(schedule.easeHundredths == 300)
        #expect(schedule.intervalDays == 36_500)
        #expect(schedule.lastReviewDay.days(to: schedule.dueDay, calendar: makeCalendar("UTC")) == 36_500)
        for _ in 0..<6 {
            schedule = try RecallSchedule.review(.again, on: schedule.dueDay, previous: schedule)
        }
        #expect(schedule.easeHundredths == 130)
        #expect(schedule.intervalDays == 1)
    }

    @Test func versionOneRoundTripPreservesNextReview() throws {
        let schedule = try RecallSchedule.review(.hard, on: start)
        let data = try JSONEncoder().encode(schedule)
        let restored = try JSONDecoder().decode(RecallSchedule.self, from: data)
        #expect(restored.version == 1)
        #expect(restored == schedule)
        let next = try RecallSchedule.review(.easy, on: restored.dueDay, previous: restored)
        #expect(try RecallSchedule.review(.easy, on: schedule.dueDay, previous: schedule) == next)
    }

    @Test func malformedAndFutureStatesAreRejected() throws {
        let valid = try RecallSchedule.review(.easy, on: start)
        let data = try JSONEncoder().encode(valid)
        let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for (key, value) in [("version", 2), ("repetitions", -1), ("intervalDays", Int.max),
                             ("intervalDays", 6), ("easeHundredths", 129), ("easeHundredths", 301)] {
            var invalid = fields
            invalid[key] = value
            let payload = try JSONSerialization.data(withJSONObject: invalid)
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(RecallSchedule.self, from: payload)
            }
        }
    }

    @Test func rejectsInvalidDatesAndUnrepresentableDueDays() {
        for day in [PlanDay(year: 2027, month: 2, day: 29), PlanDay(year: Int.max, month: 1, day: 1),
                    PlanDay(year: 9999, month: 12, day: 31)] {
            #expect(throws: RecallSchedule.ScheduleError.invalidDay) {
                try RecallSchedule.review(.easy, on: day)
            }
        }
    }
}
