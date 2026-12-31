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

    @Test func nameSearchFiltersRowsAndDeadlinesWhileKeepingGroupTotals() {
        let today = FinanceDay(year: 2026, month: 12, day: 15)
        let paused = recurring("Studio Nord", cancelBy: "2026-12-29")
        paused.isPaused = true
        let other = recurring("Rent", cancelBy: "2026-12-16")
        other.note = "Studio"
        let active = recurring("Fitnessstudio", cancelBy: "2026-12-21")
        let groups = [
            FinanceRecurringGroup(direction: .expense, records: [paused, other, active], monthlyTotal: Money(cents: 1_000)),
            FinanceRecurringGroup(direction: .saving, records: [], monthlyTotal: .zero),
        ]

        let results = FinanceRecurringPage.SearchResults(groups: groups, query: "  sTUDio\n", today: today)

        #expect(results.groups.map(\.id) == [.expense])
        #expect(results.groups.flatMap(\.records).map(\.id) == [paused.id, active.id])
        #expect(results.groups.first?.source.monthlyTotal.cents == 1_000)
        #expect(results.groups.first?.matchingMonthlyTotal?.cents == 500)
        #expect(results.deadlines.map(\.recordID) == [active.id, paused.id])
    }

    @Test func searchRoundsOncePerGroupAndShowsZeroForInactiveMatches() {
        let today = FinanceDay(year: 2026, month: 12, day: 15)
        let annual = recurring("Club A", cancelBy: nil)
        let second = recurring("Club B", cancelBy: nil)
        annual.intervalMonths = 12
        second.intervalMonths = 12
        second.endDayKey = today.key
        let ended = recurring("Club old", cancelBy: nil)
        ended.direction = .saving
        ended.endDayKey = "2026-12-14"
        let paused = recurring("Club paused", cancelBy: "2026-12-20")
        paused.direction = .saving
        paused.isPaused = true
        let groups = [
            FinanceRecurringGroup(direction: .expense, records: [annual, second], monthlyTotal: Money(cents: 83)),
            FinanceRecurringGroup(direction: .saving, records: [paused, ended], monthlyTotal: .zero),
        ]

        let results = FinanceRecurringPage.SearchResults(groups: groups, query: "Club", today: today)

        #expect(results.groups.map(\.id) == [.expense, .saving])
        #expect(results.groups.compactMap(\.matchingMonthlyTotal).map(\.cents) == [83, 0])
        #expect(results.deadlines.map(\.recordID) == [paused.id])
    }

    @Test func clearingUnmatchedSearchRestoresEmptyGroupsAndDeadlines() {
        let today = FinanceDay(year: 2026, month: 12, day: 15)
        let rent = recurring("Rent", cancelBy: "2026-12-20")
        let groups = [
            FinanceRecurringGroup(direction: .income, records: [], monthlyTotal: .zero),
            FinanceRecurringGroup(direction: .expense, records: [rent], monthlyTotal: Money(cents: 500)),
            FinanceRecurringGroup(direction: .saving, records: [], monthlyTotal: .zero),
        ]
        let missing = FinanceRecurringPage.SearchResults(groups: groups, query: "insurance", today: today)
        #expect(missing.groups.isEmpty)
        #expect(missing.deadlines.isEmpty)

        for query in ["", " \n "] {
            let restored = FinanceRecurringPage.SearchResults(groups: groups, query: query, today: today)
            #expect(restored.groups.allSatisfy { $0.matchingMonthlyTotal == nil })
            #expect(restored.groups.map(\.id) == [.income, .expense, .saving])
            #expect(restored.groups.flatMap(\.records).map(\.id) == [rent.id])
            #expect(restored.deadlines.map(\.recordID) == [rent.id])
        }
    }

    private func recurring(_ title: String, cancelBy: String?) -> FinanceRecurringRecord {
        let record = FinanceRecurringRecord(title: title, direction: .expense, amountCents: 500, createdAt: testNow())
        record.anchorDayKey = "2026-01-01"
        record.cancelByDayKey = cancelBy
        return record
    }
}
