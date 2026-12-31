import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

struct HabitStartDateSelectionTests {
    private let calendar = testCalendar()
    private let today = PlanDay(year: 2026, month: 11, day: 18)

    private func draft(start: PlanDay?) -> HabitSheetDraft {
        let habit = start.map { Habit(name: "Read", symbol: "book", order: 0, start: $0) }
        return HabitSheetDraft(habit: habit, today: today, calendar: calendar)
    }

    @Test func eachFieldProtectsTheDraftUntilRestored() {
        let habit = Habit(name: "Read", symbol: "book", order: 0, source: .journal,
                          daysPerWeek: 3, start: today, pausedSince: today)
        var draft = HabitSheetDraft(habit: habit, today: today, calendar: calendar)
        let original = draft.values
        #expect(!draft.hasChanges)
        let edits: [(inout HabitSheetDraft.Values) -> Void] = [
            { $0.name = "" }, { $0.symbol = "leaf" }, { $0.source = .manual },
            { $0.daysPerWeek = 7 }, { $0.start = today.adding(days: -1, calendar: calendar) },
            { $0.isPaused = false }
        ]
        for edit in edits {
            edit(&draft.values)
            #expect(draft.hasChanges)
            draft.values = original
            #expect(!draft.hasChanges)
        }
    }

    @Test func newDraftComparesDaysEvenBeforeNaming() {
        var draft = draft(start: nil)
        #expect(!draft.hasChanges)
        draft.startDate = today.adding(days: -1, calendar: calendar).startDate(in: calendar)
        #expect(draft.hasChanges)
        draft.startDate = today.date(wallMinutes: 720, calendar: calendar)
        #expect(!draft.hasChanges)
    }

    @Test func existingStartOutsideWindowRemainsVisibleAndSelectable() {
        let old = today.adding(days: -120, calendar: calendar)
        let initial = draft(start: old).startDate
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
        #expect(draft(start: recent).startDate == recent.startDate(in: calendar))
        #expect(HabitStartDateSelection.range(existing: recent, today: today, calendar: calendar) == expected)
        #expect(draft(start: nil).startDate == today.startDate(in: calendar))
        #expect(HabitStartDateSelection.range(existing: nil, today: today, calendar: calendar) == expected)
        #expect(!expected.contains(today.adding(days: -120, calendar: calendar).startDate(in: calendar)))
    }

    @Test func futureExistingStartIsNotClamped() {
        let future = today.adding(days: 3, calendar: calendar)
        let initial = draft(start: future).startDate
        let range = HabitStartDateSelection.range(existing: future, today: today, calendar: calendar)
        #expect(range.contains(initial))
        #expect(range.upperBound == initial)
    }
}
