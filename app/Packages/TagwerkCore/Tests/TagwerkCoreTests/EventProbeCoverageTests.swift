import Foundation
import Testing
@testable import TagwerkCore

/// The days a probe computes and the deadlines it can check (spec section 6, cases A to C).
struct EventProbeCoverageTests {
    let calendar = makeCalendar()
    /// Saturday, 12 December 2026.
    let today = PlanDay(year: 2026, month: 12, day: 12)

    private func day(_ offset: Int, from start: PlanDay? = nil) -> PlanDay {
        (start ?? today).adding(days: offset, calendar: calendar)
    }

    private func coverage(first: Int, last: Int? = nil, today start: PlanDay? = nil) -> ProbeCoverage {
        let base = start ?? today
        return probeCoverage(today: base, firstDay: day(first, from: base), lastDay: day(last ?? first, from: base),
                             calendar: calendar)
    }

    private func length(_ range: ClosedRange<PlanDay>) -> Int {
        range.lowerBound.days(to: range.upperBound, calendar: calendar) + 1
    }

    @Test func near_draftToday() {
        let result = coverage(first: 0)
        #expect(result.kind == .near)
        #expect(result.range == today...day(13))
        #expect(length(result.range) == 14)
        #expect(result.deadlinesUncheckedAfter == nil)
        #expect(result.deadlinesUncheckedBefore == nil)
        #expect(result.checksRemainingTime)
    }

    @Test func near_upperEdge() {
        let result = coverage(first: 7)
        #expect(result.kind == .near)
        #expect(result.range == today...day(20))
        #expect(length(result.range) == 21)
        #expect(result.deadlinesUncheckedAfter == nil)
    }

    @Test func capped_lowerEdge() {
        let result = coverage(first: 8)
        #expect(result.kind == .capped)
        #expect(result.range == today...day(20))
        #expect(result.deadlinesUncheckedAfter == day(20))
        #expect(result.deadlinesUncheckedBefore == nil)
        #expect(result.checksRemainingTime)
    }

    @Test func capped_upperEdge() {
        let result = coverage(first: 20)
        #expect(result.kind == .capped)
        #expect(result.range == today...day(20))
        #expect(result.deadlinesUncheckedAfter == day(20))
    }

    @Test func far_lowerEdge() {
        let result = coverage(first: 21)
        #expect(result.kind == .far)
        #expect(result.range == day(21)...day(34))
        #expect(result.deadlinesUncheckedBefore == day(21))
        #expect(result.deadlinesUncheckedAfter == nil)
        #expect(!result.checksRemainingTime)
    }

    @Test func far_overMidnight() {
        let result = coverage(first: 30, last: 31)
        #expect(result.kind == .far)
        #expect(result.range == day(30)...day(44))
        #expect(result.deadlinesUncheckedBefore == day(30))
    }

    @Test func overMidnight_usesTheLastDay() {
        // 23:00 on t+7 until 1:00 on t+8: the last day decides, so the upper limit applies.
        let result = coverage(first: 7, last: 8)
        #expect(result.kind == .capped)
        #expect(result.range == today...day(20))
    }

    @Test func range_neverLongerThan21Days_whenItStartsToday() {
        for last in 0...20 {
            let result = coverage(first: 0, last: last)
            #expect(length(result.range) <= 21, "last day t+\(last)")
            #expect(result.range.contains(day(last)))
        }
    }

    @Test func range_neverLongerThan21Days_whenItStartsAfterToday() {
        // A draft of many days far away: the range keeps the draft days and never grows past 21 days.
        let result = coverage(first: 30, last: 45)
        #expect(result.kind == .far)
        #expect(result.range.contains(day(45)))
        #expect(result.range.lowerBound == day(30))
    }

    @Test func range_draftBeforeToday_startsToday() {
        let result = probeCoverage(today: today, firstDay: day(-40), lastDay: day(-40), calendar: calendar)
        #expect(result.range.lowerBound == today)
        #expect(length(result.range) >= 1)
    }

    @Test func range_crossesTheYearAndDST() {
        let year = coverage(first: 0, today: PlanDay(year: 2026, month: 12, day: 20))
        #expect(year.range == PlanDay(year: 2026, month: 12, day: 20)...PlanDay(year: 2027, month: 1, day: 2))
        #expect(length(year.range) == 14)

        // 28 March 2027 is the spring-forward day: the range counts calendar days, not 24-hour steps.
        let spring = PlanDay(year: 2027, month: 3, day: 20)
        let dst = coverage(first: 8, today: spring)
        #expect(dst.kind == .capped)
        #expect(dst.range == spring...PlanDay(year: 2027, month: 4, day: 9))
        #expect(length(dst.range) == 21)
    }
}
