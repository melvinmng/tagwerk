import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct HabitStartDateSelectionTests {
    private let calendar = testCalendar()
    private let today = PlanDay(year: 2026, month: 11, day: 18)

    @Test func existingStartOutsideWindowRemainsVisibleAndSelectable() {
        let old = today.adding(days: -120, calendar: calendar)
        let initial = HabitStartDateSelection.initial(existing: old, today: today, calendar: calendar)
        let range = HabitStartDateSelection.range(existing: old, today: today, calendar: calendar)
        #expect(PlanDay(date: initial, calendar: calendar) == old)
        #expect(range.lowerBound == initial)
        #expect(range.upperBound == today.startDate(in: calendar))
        let changed = today.adding(days: -30, calendar: calendar)
        #expect(range.contains(changed.startDate(in: calendar)))
        #expect(PlanDay(date: changed.startDate(in: calendar), calendar: calendar) == changed)
    }

    @Test func recentStartAndNewHabitKeepTheNinetyDayWindow() {
        let recent = today.adding(days: -10, calendar: calendar)
        let windowStart = HabitRules.window(today: today, calendar: calendar).lowerBound
        let expected = windowStart.startDate(in: calendar)...today.startDate(in: calendar)
        #expect(HabitStartDateSelection.initial(existing: recent, today: today, calendar: calendar) == recent.startDate(in: calendar))
        #expect(HabitStartDateSelection.range(existing: recent, today: today, calendar: calendar) == expected)
        #expect(HabitStartDateSelection.initial(existing: nil, today: today, calendar: calendar) == today.startDate(in: calendar))
        #expect(HabitStartDateSelection.range(existing: nil, today: today, calendar: calendar) == expected)
        #expect(!expected.contains(today.adding(days: -120, calendar: calendar).startDate(in: calendar)))
    }

    @Test func futureExistingStartIsNotClamped() {
        let future = today.adding(days: 3, calendar: calendar)
        let initial = HabitStartDateSelection.initial(existing: future, today: today, calendar: calendar)
        let range = HabitStartDateSelection.range(existing: future, today: today, calendar: calendar)
        #expect(range.contains(initial))
        #expect(range.upperBound == initial)
    }
}
