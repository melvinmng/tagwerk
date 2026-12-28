import Foundation
import TagwerkFinance
import Testing
@testable import Tagwerk

@MainActor
struct FinanceCancellationDeadlineTests {
    @Test func includesBothBoundsAcrossNewYearAndPreservesOrderForTies() {
        let today = FinanceDay(year: 2026, month: 12, day: 15)
        let last = recurring("Last day", cancelBy: "2027-01-14")
        let firstTie = recurring("Shared title", cancelBy: "2027-01-01")
        let secondTie = recurring("Shared title", cancelBy: "2027-01-01")
        secondTie.isPaused = true
        let first = recurring("Today", cancelBy: "2026-12-15")
        let records = [
            last, firstTie, recurring("Yesterday", cancelBy: "2026-12-14"), secondTie,
            recurring("Day 31", cancelBy: "2027-01-15"), first,
        ]

        let deadlines = FinanceRecurringPage.CancellationDeadline.upcoming(for: records, today: today)

        #expect(deadlines.map(\.recordID) == [first.id, firstTie.id, secondTie.id, last.id])
        #expect(deadlines.map(\.day.key) == ["2026-12-15", "2027-01-01", "2027-01-01", "2027-01-14"])

        let reversedTies = FinanceRecurringPage.CancellationDeadline.upcoming(for: [secondTie, firstTie], today: today)
        #expect(reversedTies.map(\.recordID) == [secondTie.id, firstTie.id])
    }

    @Test func includesLeapDayAndDiscardsInvalidOrMissingKeys() {
        let today = FinanceDay(year: 2028, month: 2, day: 15)
        let leapDay = recurring("Leap day", cancelBy: "2028-02-29")
        let march = recurring("March deadline", cancelBy: "2028-03-16")
        let invalid = [
            recurring("Impossible date", cancelBy: "2028-02-30"),
            recurring("Malformed key", cancelBy: "2028-3-01"),
            recurring("No deadline", cancelBy: nil),
        ]

        let deadlines = FinanceRecurringPage.CancellationDeadline.upcoming(for: invalid + [march, leapDay], today: today)

        #expect(deadlines.map(\.recordID) == [leapDay.id, march.id])
        #expect(FinanceRecurringPage.CancellationDeadline.upcoming(for: invalid, today: today).isEmpty)
    }

    private func recurring(_ title: String, cancelBy: String?) -> FinanceRecurringRecord {
        let record = FinanceRecurringRecord(title: title, direction: .expense, amountCents: 500, createdAt: testNow())
        record.cancelByDayKey = cancelBy
        return record
    }
}
