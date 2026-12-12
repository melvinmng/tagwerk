import Foundation
import Testing
@testable import TagwerkFinance

func recurring(direction: FinanceDirection = .expense, amount: String = "100.00", every months: Int = 1, anchor: String,
               end: String? = nil, adjust: Int? = nil, paused: Bool = false, id: UUID = UUID()) -> RecurringItem {
    RecurringItem(id: id, direction: direction, amount: money(amount), intervalMonths: months, anchor: day(anchor),
                  end: end.map(day), adjustBasisPointsPerYear: adjust, isPaused: paused)
}

struct FinanceRecurrenceTests {
    @Test func monthly_dueEveryMonth() {
        let item = recurring(anchor: "2026-12-30")
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 1))?.day == day("2027-01-30"))
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 2))?.day == day("2027-02-28"))
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2028, 2))?.day == day("2028-02-29"))
    }

    @Test func anchor31_fallsBackToLastDay() {
        let item = recurring(anchor: "2027-01-31")
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 2))?.day == day("2027-02-28"))
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 3))?.day == day("2027-03-31"))
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 4))?.day == day("2027-04-30"))
    }

    @Test func quarterly_alsoBeforeTheAnchor() {
        let item = recurring(every: 3, anchor: "2027-02-15")
        let due = [month(2026, 11), month(2026, 12), month(2027, 1), month(2027, 2), month(2027, 3), month(2027, 5), month(2027, 8)]
            .map { FinanceRecurrence.occurrence(of: item, in: $0) != nil }
        #expect(due == [true, false, false, true, false, true, true])
    }

    @Test func halfYearly_andYearly() {
        let halfYearly = recurring(every: 6, anchor: "2027-03-10")
        #expect(FinanceRecurrence.occurrence(of: halfYearly, in: month(2027, 9)) != nil)
        #expect(FinanceRecurrence.occurrence(of: halfYearly, in: month(2028, 3)) != nil)
        #expect(FinanceRecurrence.occurrence(of: halfYearly, in: month(2027, 6)) == nil)
        let yearly = recurring(every: 12, anchor: "2027-03-10")
        #expect(FinanceRecurrence.occurrence(of: yearly, in: month(2028, 3)) != nil)
        #expect(FinanceRecurrence.occurrence(of: yearly, in: month(2027, 9)) == nil)
        #expect(FinanceRecurrence.occurrence(of: yearly, in: month(2026, 3)) != nil)
    }

    @Test func end_insideTheMonth() {
        let late = recurring(anchor: "2027-01-15", end: "2027-06-20")
        let early = recurring(anchor: "2027-01-15", end: "2027-06-10")
        #expect(FinanceRecurrence.occurrence(of: late, in: month(2027, 6)) != nil)
        #expect(FinanceRecurrence.occurrence(of: early, in: month(2027, 6)) == nil)
        #expect(FinanceRecurrence.occurrence(of: late, in: month(2027, 7)) == nil)
        #expect(FinanceRecurrence.occurrence(of: early, in: month(2027, 5)) != nil)
    }

    @Test func end_onTheDueDayCounts() {
        let item = recurring(anchor: "2027-01-15", end: "2027-06-15")
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 6)) != nil)
    }

    @Test func adjustment_perFullYear() {
        let item = recurring(amount: "780.00", anchor: "2026-12-01", adjust: 200)
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 11))?.amount == money("780.00"))
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 12))?.amount == money("795.60"))
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2028, 12))?.amount == money("811.51"))
    }

    @Test func adjustment_countsYearsUpToTheActualDueDay() {
        // Anchor on the 31st: the due day in February is the 28th, which is still inside the first year after 31 March.
        let item = recurring(amount: "100.00", anchor: "2026-03-31", adjust: 1_000)
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 2))?.amount == money("100.00"))
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 3))?.amount == money("110.00"))
    }

    @Test func adjustment_neverNegativeYears() {
        let item = recurring(amount: "780.00", anchor: "2026-12-01", adjust: 200)
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2026, 6))?.amount == money("780.00"))
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2024, 12))?.amount == money("780.00"))
    }

    @Test func adjustment_negativeBasisPoints() {
        let item = recurring(amount: "100.00", anchor: "2026-01-01", adjust: -500)
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 1))?.amount == money("95.00"))
    }

    @Test func paused_hasNoOccurrences() {
        let item = recurring(anchor: "2027-01-15", paused: true)
        #expect(FinanceRecurrence.occurrence(of: item, in: month(2027, 1)) == nil)
        #expect(FinanceRecurrence.occurrences(of: [item], after: day("2026-12-31"), through: day("2027-03-31")).isEmpty)
        #expect(FinanceRecurrence.next(of: item, after: day("2026-12-12")) == nil)
    }

    @Test func occurrences_afterExclusive_throughInclusive() {
        let items = [recurring(anchor: "2026-12-12"), recurring(anchor: "2026-12-15"), recurring(anchor: "2026-12-31")]
        let result = FinanceRecurrence.occurrences(of: items, after: day("2026-12-12"), through: day("2026-12-31"))
        #expect(result.map(\.day) == [day("2026-12-15"), day("2026-12-31")])
    }

    @Test func occurrences_acrossMonthsAreSorted() {
        let items = [recurring(anchor: "2026-12-20", id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!),
                     recurring(anchor: "2026-12-05", id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)]
        let result = FinanceRecurrence.occurrences(of: items, after: day("2026-12-12"), through: day("2027-01-31"))
        #expect(result.map(\.day) == [day("2026-12-20"), day("2027-01-05"), day("2027-01-20")])
    }

    @Test func next_findsTheFollowingOccurrence() {
        let item = recurring(every: 3, anchor: "2027-02-15")
        #expect(FinanceRecurrence.next(of: item, after: day("2026-12-12"))?.day == day("2027-02-15"))
        #expect(FinanceRecurrence.next(of: item, after: day("2027-02-15"))?.day == day("2027-05-15"))
    }

    @Test func next_respectsTheEnd() {
        let item = recurring(anchor: "2027-01-15", end: "2027-03-15")
        #expect(FinanceRecurrence.next(of: item, after: day("2027-03-15")) == nil)
        #expect(FinanceRecurrence.next(of: item, after: day("2027-03-14"))?.day == day("2027-03-15"))
    }

    @Test func next_worksForTwoYearIntervals() {
        let item = recurring(every: 24, anchor: "2027-02-15")
        #expect(FinanceRecurrence.next(of: item, after: day("2027-02-15"))?.day == day("2029-02-15"))
    }

    @Test func monthlyEquivalent_proRata() {
        let item = recurring(amount: "55.08", every: 3, anchor: "2027-02-15")
        #expect(FinanceRecurrence.monthlyEquivalent(of: item, on: day("2026-12-12")) == d("18.36"))
    }

    @Test func monthlyEquivalent_usesTheAdjustedAmount() {
        let item = recurring(amount: "100.00", every: 1, anchor: "2026-01-01", adjust: 1_000)
        #expect(FinanceRecurrence.monthlyEquivalent(of: item, on: day("2027-06-01")) == d("110.00"))
    }

    @Test func interval_isClamped() {
        let zero = recurring(every: 0, anchor: "2027-01-15")
        #expect(FinanceRecurrence.occurrence(of: zero, in: month(2027, 2)) != nil)
        let thirty = recurring(every: 30, anchor: "2027-01-15")
        #expect(FinanceRecurrence.occurrence(of: thirty, in: month(2027, 2)) == nil)
        #expect(FinanceRecurrence.occurrence(of: thirty, in: month(2029, 1)) != nil)
    }
}
