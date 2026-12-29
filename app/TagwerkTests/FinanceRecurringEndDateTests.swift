import Testing
import TagwerkCore
@testable import Tagwerk

struct FinanceRecurringEndDateTests {
    private let today = PlanDay(year: 2026, month: 12, day: 29)
    private let firstDueDay = PlanDay(year: 2027, month: 1, day: 4)
    private let laterDueDay = PlanDay(year: 2027, month: 1, day: 10)

    @Test func enablingAnUntouchedEndDateUsesTheFutureDueDay() {
        var endDate = FinanceRecurringEndDate()
        #expect(!endDate.isEnabled)

        endDate.isEnabled = true

        #expect(endDate.selection(today: today, firstDueDay: firstDueDay) == firstDueDay)
        #expect(!endDate.precedesFirstDueDay(firstDueDay))
    }

    @Test func anUntouchedEndDateFollowsTheDueDayAsItMoves() {
        var endDate = FinanceRecurringEndDate()
        endDate.isEnabled = true
        #expect(endDate.selection(today: today, firstDueDay: firstDueDay) == firstDueDay)
        #expect(endDate.selection(today: today, firstDueDay: laterDueDay) == laterDueDay)
        #expect(!endDate.precedesFirstDueDay(laterDueDay))

        let pastDueDay = PlanDay(year: 2026, month: 12, day: 24)
        #expect(endDate.selection(today: today, firstDueDay: pastDueDay) == today)
    }

    @Test func aChosenEndDateSurvivesMovingTheDueDayAndToggling() {
        var endDate = FinanceRecurringEndDate()
        endDate.isEnabled = true
        endDate.chosenDay = firstDueDay

        #expect(!endDate.precedesFirstDueDay(firstDueDay))
        #expect(endDate.selection(today: today, firstDueDay: laterDueDay) == firstDueDay)
        #expect(endDate.precedesFirstDueDay(laterDueDay))

        endDate.isEnabled = false
        #expect(!endDate.precedesFirstDueDay(laterDueDay))
        endDate.isEnabled = true
        #expect(endDate.selection(today: today, firstDueDay: laterDueDay) == firstDueDay)
        #expect(endDate.precedesFirstDueDay(laterDueDay))

        endDate.chosenDay = laterDueDay
        #expect(!endDate.precedesFirstDueDay(laterDueDay))
    }

    @Test func aSavedEndDateKeepsItsValueEvenIfItIsInThePast() {
        let savedDay = PlanDay(year: 2026, month: 12, day: 26)
        let pastDueDay = PlanDay(year: 2026, month: 12, day: 24)
        let endDate = FinanceRecurringEndDate(savedDay: savedDay)

        #expect(endDate.isEnabled)
        #expect(endDate.selection(today: today, firstDueDay: pastDueDay) == savedDay)
        #expect(!endDate.precedesFirstDueDay(pastDueDay))
        #expect(endDate.selection(today: today, firstDueDay: firstDueDay) == savedDay)
        #expect(endDate.precedesFirstDueDay(firstDueDay))
    }
}
