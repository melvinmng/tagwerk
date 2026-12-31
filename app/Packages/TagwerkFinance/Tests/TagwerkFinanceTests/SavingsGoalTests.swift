import Foundation
import Testing
@testable import TagwerkFinance

struct SavingsGoalTests {
    @Test func goal_requiredPerMonth_roundsUp() {
        let status = SavingsGoal.status(target: money("15000.00"), saved: money("3000.00"), today: day("2026-12-12"),
                                        targetDay: day("2029-12-12"), assignedPerMonth: d("0"))
        #expect(status.remainingMonths == 36)
        #expect(status.requiredPerMonth == money("333.34"))
    }

    @Test func goal_mockup() {
        let status = SavingsGoal.status(target: money("1200.00"), saved: money("0.00"), today: day("2026-12-12"),
                                        targetDay: day("2027-07-31"), assignedPerMonth: d("0"))
        #expect(status.remainingMonths == 7)
        #expect(status.requiredPerMonth == money("171.43"))
        #expect(!status.isOnTrack && !status.isDue && !status.isReached)
    }

    @Test func goal_onTrack_andGap() {
        let onTrack = SavingsGoal.status(target: money("1200.00"), saved: money("0.00"), today: day("2026-12-12"),
                                         targetDay: day("2027-07-31"), assignedPerMonth: d("171.43"))
        #expect(onTrack.isOnTrack)
        #expect(onTrack.gapPerMonth == money("0.00"))
        #expect(onTrack.assignedPerMonth == money("171.43"))
        let behind = SavingsGoal.status(target: money("1200.00"), saved: money("0.00"), today: day("2026-12-12"),
                                        targetDay: day("2027-07-31"), assignedPerMonth: d("150.00"))
        #expect(!behind.isOnTrack)
        #expect(behind.gapPerMonth == money("21.43"))
    }

    @Test func goal_moreAssignedThanNeededIsOnTrackWithoutGap() {
        let status = SavingsGoal.status(target: money("1200.00"), saved: money("0.00"), today: day("2026-12-12"),
                                        targetDay: day("2027-07-31"), assignedPerMonth: d("500.00"))
        #expect(status.isOnTrack)
        #expect(status.gapPerMonth == money("0.00"))
    }

    @Test(arguments: [
        ("2026-12-31", "2027-01-01", 1),
        ("2028-02-27", "2028-03-01", 3),
        ("2027-01-31", "2027-02-27", 27)
    ])
    func goal_shortTermCountsDaysUntilDue(today: String, targetDay: String, days: Int) {
        let status = SavingsGoal.status(target: money("1200.00"), saved: money("200.00"), today: day(today),
                                        targetDay: day(targetDay), assignedPerMonth: d("100.00"))
        #expect(!status.isDue)
        #expect(status.remainingMonths == 0)
        #expect(status.countdownDays == days)
        #expect(status.requiredPerMonth == money("1000.00"))
    }

    @Test func goal_monthEndStillCompletesAFullMonth() {
        let status = SavingsGoal.status(target: money("1200.00"), saved: money("200.00"), today: day("2027-01-31"),
                                        targetDay: day("2027-02-28"), assignedPerMonth: d("100.00"))
        #expect(!status.isDue)
        #expect(status.remainingMonths == 1)
        #expect(status.countdownDays == nil)
        #expect(status.gapPerMonth == money("900.00"))
    }

    @Test func goal_reachedBeforeTargetHasNoCountdown() {
        let status = SavingsGoal.status(target: money("1200.00"), saved: money("1200.00"), today: day("2026-12-12"),
                                        targetDay: day("2026-12-13"), assignedPerMonth: d("0"))
        #expect(status.isReached)
        #expect(!status.isDue)
        #expect(status.countdownDays == nil)
    }

    @Test func goal_due_andReached() {
        let due = SavingsGoal.status(target: money("1200.00"), saved: money("200.00"), today: day("2026-12-12"),
                                     targetDay: day("2026-12-12"), assignedPerMonth: d("100.00"))
        #expect(due.isDue)
        #expect(due.countdownDays == nil)
        #expect(!due.isReached)
        #expect(!due.isOnTrack)
        #expect(due.remainingMonths == 0)
        #expect(due.requiredPerMonth == money("1000.00"))
        let reached = SavingsGoal.status(target: money("1200.00"), saved: money("1200.00"), today: day("2026-12-12"),
                                         targetDay: day("2026-12-12"), assignedPerMonth: d("0"))
        #expect(reached.isDue)
        #expect(reached.isReached)
        #expect(reached.isOnTrack)
        #expect(reached.requiredPerMonth == money("0.00"))
        #expect(reached.gapPerMonth == money("0.00"))
    }

    @Test func goal_targetDayInThePastIsDue() {
        let status = SavingsGoal.status(target: money("1200.00"), saved: money("0.00"), today: day("2026-12-12"),
                                        targetDay: day("2026-06-01"), assignedPerMonth: d("0"))
        #expect(status.isDue)
        #expect(status.countdownDays == nil)
        #expect(status.remainingMonths == 0)
    }
}
