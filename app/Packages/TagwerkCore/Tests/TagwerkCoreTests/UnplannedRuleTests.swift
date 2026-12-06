import Foundation
import Testing
@testable import TagwerkCore

/// What counts as an unplanned task (the drawer "Ungeplant" and the widget of the same name share this rule).
struct UnplannedRuleTests {
    private let today = PlanDay(year: 2026, month: 12, day: 7)

    @Test func taskWithoutADay_isUnplanned() {
        #expect(UnplannedRule.isUnplanned(assignedDay: nil, today: today))
    }

    @Test func taskPlannedForAPastDay_isUnplannedAgain() {
        #expect(UnplannedRule.isUnplanned(assignedDay: PlanDay(year: 2026, month: 12, day: 6), today: today))
        #expect(UnplannedRule.isUnplanned(assignedDay: PlanDay(year: 2025, month: 1, day: 1), today: today))
    }

    @Test func taskPlannedForTodayOrLater_isPlanned() {
        #expect(!UnplannedRule.isUnplanned(assignedDay: today, today: today))
        #expect(!UnplannedRule.isUnplanned(assignedDay: PlanDay(year: 2026, month: 12, day: 8), today: today))
    }
}
