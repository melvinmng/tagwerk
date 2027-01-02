import Foundation
import Testing
import TagwerkCore

struct RecallScheduleTests {
    private let start = PlanDay(year: 2028, month: 2, day: 28)

    @Test func fractionalMemoryStateRoundTripsWithoutWeakeningDayValidation() throws {
        var library = RecallLibrary()
        let deck = try library.addDeck(name: "Biology")
        let card = try library.addCard(deckID: deck, front: "A", back: "B", learning: .init())
        let schedule = try library.review(cardID: card, event: .init(day: start, rating: .good))
        let encoded = try JSONEncoder().encode(schedule)
        #expect(try RecallSchedule.decodeJSON(encoded) == schedule)
        let damaged = String(decoding: encoded, as: UTF8.self)
            .replacingOccurrences(of: "2028", with: "2028.0000000000000000000000000000000000000000001")
        #expect(throws: (any Error).self) { try RecallSchedule.decodeJSON(Data(damaged.utf8)) }
    }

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

    @Test func longSequenceUsesUncappedEaseAndIntervals() throws {
        let expected = [1, 6, 17, 48, 140, 420, 1302, 4167, 13752, 46757, 163650]
        var previous: RecallSchedule?
        for (index, days) in expected.enumerated() {
            let schedule = try RecallSchedule.review(.easy, on: previous?.dueDay ?? start, previous: previous)
            #expect(schedule.intervalDays == days)
            #expect(schedule.easeHundredths == 250 + (index + 1) * 10)
            #expect(schedule.lastReviewDay.days(to: schedule.dueDay, calendar: makeCalendar("UTC")) == days)
            let data = try JSONEncoder().encode(schedule)
            #expect(try JSONDecoder().decode(RecallSchedule.self, from: data) == schedule)
            previous = schedule
        }
        let mature = try #require(previous)
        let late = PlanDay(year: 9999, month: 12, day: 30)
        #expect(throws: RecallSchedule.ScheduleError.invalidDay) {
            try RecallSchedule.review(.easy, on: late, previous: mature)
        }
        let lapse = try RecallSchedule.review(.again, on: late, previous: mature)
        #expect(lapse.easeHundredths == 306)
        #expect(lapse.dueDay == PlanDay(year: 9999, month: 12, day: 31))
    }

    @Test func relearningAtMinimumEaseSurvivesRestore() throws {
        var schedule = try RecallSchedule.review(.again, on: start)
        for grade in [RecallRating.again, .again, .hard, .hard, .hard] {
            schedule = try RecallSchedule.review(grade, on: schedule.dueDay, previous: schedule)
        }
        #expect(schedule.easeHundredths == 130)
        #expect(schedule.intervalDays == 8)
        let data = try JSONEncoder().encode(schedule)
        #expect(try JSONDecoder().decode(RecallSchedule.self, from: data) == schedule)
    }

    @Test func decodesFixedVersionOneFixture() throws {
        let fixture = """
        {"version":1,"lastReviewDay":{"year":2028,"month":2,"day":28},
         "repetitions":3,"intervalDays":17,"easeHundredths":280}
        """
        let restored = try JSONDecoder().decode(RecallSchedule.self, from: Data(fixture.utf8))
        #expect(restored.dueDay == PlanDay(year: 2028, month: 3, day: 16))
        #expect(try RecallSchedule.review(.easy, on: restored.dueDay, previous: restored).intervalDays == 48)
    }

    @Test func impossibleStreaksAreRejected() throws {
        for (count, days, ease) in [(3, 36_500, 280), (Int.max, 8, 130), (3, 17, 130),
                                    (3, 17, Int.max - 1), (0, 1, 10_000), (4, 17, 290)] {
            let fixture = """
            {"version":1,"lastReviewDay":{"year":2028,"month":2,"day":28},
             "repetitions":\(count),"intervalDays":\(days),"easeHundredths":\(ease)}
            """
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(RecallSchedule.self, from: Data(fixture.utf8))
            }
        }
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

extension RecallScheduleTests {
    @Test func scheduleRejectsFractionalNumbersThatRoundToValidValues() throws {
        let schedule = try RecallSchedule.review(.easy, on: start)
        let data = try JSONEncoder().encode(schedule)
        let json = String(decoding: data, as: UTF8.self)
        let cases = [
            ("version", 1, "1.0000000000000001"),
            ("repetitions", 1, "0.99999999999999999"),
            ("intervalDays", 1, "1.0000000000000001"),
            ("easeHundredths", 260, "259.9999999999999999"),
            ("day", 28, "28.9999999999999999"),
            ("month", 2, "2.0000000000000001"),
            ("year", 2028, "2028.00000000000001")
        ]
        for (field, original, invalid) in cases {
            let key = "\"\(field)\":"
            let changed = json.replacingOccurrences(of: key + String(original), with: key + invalid)
            let input = Data(changed.utf8)
            #expect(throws: DecodingError.self) { try JSONDecoder().decode(RecallSchedule.self, from: input) }
            #expect(throws: RecallExchangeError.invalidJSON) { try RecallSchedule.decodeJSON(input) }
        }
        let tinyFraction = "1." + String(repeating: "0", count: 500) + "1"
        let invalid = json.replacingOccurrences(of: "\"repetitions\":1", with: "\"repetitions\":\(tinyFraction)")
        #expect(throws: RecallExchangeError.invalidJSON) { try RecallSchedule.decodeJSON(Data(invalid.utf8)) }
        #expect(try RecallSchedule.decodeJSON(data) == schedule)
        let plist = try PropertyListEncoder().encode(schedule)
        #expect(try PropertyListDecoder().decode(RecallSchedule.self, from: plist) == schedule)
    }
}
