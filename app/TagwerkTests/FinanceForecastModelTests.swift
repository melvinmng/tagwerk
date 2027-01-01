import Foundation
import SwiftData
import Testing
import TagwerkCore
import TagwerkFinance
@testable import Tagwerk

@MainActor
struct FinanceForecastModelTests {
    private let container: ModelContainer
    private let model: FinanceModel
    private let store: FinanceStore
    private let today = PlanDay(year: 2026, month: 12, day: 15)

    init() throws {
        let calendar = testCalendar()
        let date = today.startDate(in: calendar)
        container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let lock = FinanceLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        store = FinanceStore(context: container.mainContext, now: { date }, calendar: calendar)
        model = FinanceModel(store: store, lock: lock, settings: settings, calendar: calendar)
    }

    @Test func forecastStartsOnTheStoreClockAndUsesLiquidBalances() throws {
        #expect(model.forecastSnapshot == nil)
        let cash = try #require(store.addAccount(name: "Cash", kind: .cash))
        let securities = try #require(store.addAccount(name: "Shares", kind: .securities))
        let debt = try #require(store.addAccount(name: "Debt", kind: .liability))
        store.setBalance(accountID: cash.id, day: today, cents: 100_000)
        store.setBalance(accountID: securities.id, day: today, cents: 5_000_000)
        store.setBalance(accountID: debt.id, day: today, cents: -800_000)
        store.addRecurring(FinanceRecurringDraft(title: "Due today", direction: .expense, amountCents: 500,
                                                anchorDayKey: "2026-12-15"))
        store.addRecurring(FinanceRecurringDraft(title: "Due tomorrow", direction: .expense, amountCents: 700,
                                                anchorDayKey: "2026-12-16"))
        let income = store.addRecurring(FinanceRecurringDraft(title: "Salary", direction: .income, amountCents: 245_000,
                                                             anchorDayKey: "2026-12-30"))
        let snapshot = try #require(model.forecastSnapshot)
        #expect(snapshot.input.today.key == "2026-12-15")
        #expect(snapshot.input.liquidStart.cents == 100_000)
        #expect(snapshot.forecast.months.count == 12)
        #expect(snapshot.freeUntilMonthEnd.due.cents == 700)
        #expect(snapshot.freeUntilMonthEnd.expectedIncome.map(\.itemID) == [income.id])
        #expect(snapshot.forecast.months.first?.expenses.cents == 700)
    }

    @Test func monthlyGroupsProrateItemsAndOmitPausedOrUnreadableRecords() throws {
        store.addRecurring(FinanceRecurringDraft(title: "Subscription", direction: .expense, amountCents: 5_508,
                                                intervalMonths: 3, anchorDayKey: "2026-12-16"))
        let paused = store.addRecurring(FinanceRecurringDraft(title: "Paused", direction: .expense, amountCents: 15_000,
                                                             anchorDayKey: "2026-12-17"))
        store.setPaused(paused.id, true)
        let unreadable = store.addRecurring(FinanceRecurringDraft(title: "Unreadable", direction: .expense, amountCents: 1))
        #expect(unreadable.forecastItem == nil)
        let expenses = try #require(model.recurringGroups.first { $0.direction == .expense })
        #expect(expenses.records.count == 3)
        #expect(expenses.monthlyTotal.cents == 1_836)
    }

    @Test func endedRecurringItemShowsItsEndDateInsteadOfAZeroMonthlyAmount() throws {
        let record = store.addRecurring(FinanceRecurringDraft(title: "Subscription", direction: .expense, amountCents: 12_000,
                                                             intervalMonths: 3, anchorDayKey: "2026-09-10", endDayKey: "2026-12-14"))
        let end = try #require(record.forecastItem?.end)
        #expect(end.key == "2026-12-14")
        let monthly = model.monthlyAmount(for: record)
        #expect(monthly.cents == 0)
        #expect(FinanceText.recurringMonthlyLine(monthly, for: record, today: model.forecastDay) == nil)
        let expected = "Beendet am \(FinanceText.fullDate(end, calendar: model.calendar))"
        #expect(FinanceText.rhythmLine(record, today: model.forecastDay, calendar: model.calendar) == expected)

        store.setPaused(record.id, true)
        #expect(FinanceText.rhythmLine(record, today: model.forecastDay, calendar: model.calendar) == expected)
    }

    @Test func recurringItemEndingTodayKeepsItsMonthlyAmountAndCanAlsoBePaused() {
        let record = store.addRecurring(FinanceRecurringDraft(title: "Subscription", direction: .expense, amountCents: 12_000,
                                                             intervalMonths: 3, anchorDayKey: "2026-09-15", endDayKey: "2026-12-15"))
        var yesterday = model.forecastDay
        yesterday.day = 14
        let monthly = model.monthlyAmount(for: record)
        #expect(monthly.cents == 4_000)
        #expect(FinanceText.recurringMonthlyLine(monthly, for: record, today: model.forecastDay)
                == "Ø \(FinanceText.forecastAmount(monthly)) je Monat")
        let upcoming = FinanceText.rhythmLine(record, today: yesterday, calendar: model.calendar)
        #expect(upcoming.contains("fällig "))
        #expect(!upcoming.contains("Endet heute"))
        #expect(FinanceText.rhythmLine(record, today: model.forecastDay, calendar: model.calendar) == "alle 3 Monate · Endet heute")

        store.setPaused(record.id, true)
        #expect(FinanceText.recurringMonthlyLine(model.monthlyAmount(for: record), for: record, today: model.forecastDay) == nil)
        #expect(FinanceText.rhythmLine(record, today: yesterday, calendar: model.calendar) == "alle 3 Monate · pausiert")
        #expect(FinanceText.rhythmLine(record, today: model.forecastDay, calendar: model.calendar) == "alle 3 Monate · pausiert · Endet heute")
    }

    @Test func goalSourceFollowsBalanceHistoryAndAccountLifecycle() async throws {
        try #require(await model.lock.unlock())
        let account = try #require(store.addAccount(name: "Reserve", kind: .savings))
        let goal = store.addGoal(FinanceGoalDraft(title: "Travel", targetCents: 120_000, targetDayKey: "2027-07-15",
                                                  savedCents: 5_000, accountID: account.id))
        #expect(model.goalSource(goal) == .account(name: "Reserve", balanceDay: nil, archived: false))
        #expect(model.trackedGoal(goal)?.saved.cents == 0)

        store.setBalance(accountID: account.id, day: today, cents: 0)
        let yesterday = today.adding(days: -1, calendar: model.calendar)
        store.setBalance(accountID: account.id, day: yesterday, cents: 10_000)
        #expect(model.goalSource(goal) == .account(name: "Reserve", balanceDay: today, archived: false))
        #expect(model.trackedGoal(goal)?.saved.cents == 0)

        store.setBalance(accountID: account.id, day: today, cents: 30_000)
        store.archive(account.id)
        #expect(model.goalSource(goal) == .account(name: "Reserve", balanceDay: today, archived: true))
        #expect(model.trackedGoal(goal)?.saved.cents == 30_000)

        model.lock.lockNow()
        #expect(model.lock.isConcealed)
        #expect(model.goalSource(goal) == .unavailable)
        try #require(await model.lock.unlock())
        #expect(model.goalSource(goal) == .account(name: "Reserve", balanceDay: today, archived: true))

        store.deleteAccount(account.id)
        #expect(model.goalSource(goal) == .manual)
        #expect(model.trackedGoal(goal)?.saved.cents == 5_000)
    }

    @Test func missingLinkedAccountIsNotAManualGoal() {
        let goal = store.addGoal(FinanceGoalDraft(title: "Travel", targetCents: 120_000, targetDayKey: "2027-07-15",
                                                  savedCents: 5_000, accountID: UUID()))
        #expect(model.goalSource(goal) == .unavailable)
        #expect(model.trackedGoal(goal)?.saved.cents == 0)
    }

    @Test func savingsGoalTracksTheLinkedAccountAndAnAssignedMonthlyRate() throws {
        let account = try #require(store.addAccount(name: "Reserve", kind: .savings))
        store.setBalance(accountID: account.id, day: today, cents: 30_000)
        let goal = store.addGoal(FinanceGoalDraft(title: "Travel", targetCents: 120_000, targetDayKey: "2027-07-15",
                                                  accountID: account.id))
        store.addRecurring(FinanceRecurringDraft(title: "Reserve contribution", direction: .saving, amountCents: 15_000,
                                                anchorDayKey: "2026-12-15", goalID: goal.id))
        let tracked = try #require(model.trackedGoal(goal))
        #expect(tracked.saved.cents == 30_000)
        #expect(tracked.status.assignedPerMonth.cents == 15_000)
        #expect(tracked.status.requiredPerMonth.cents == 12_858)
        #expect(tracked.status.isOnTrack)
        #expect(tracked.progress == Decimal(1) / 4)
    }

    @Test func deletingAccountUsesEachManualAmountAndUndoRestoresLinks() throws {
        let id = try #require(store.addAccount(name: "Reserve", kind: .savings)).id
        let otherID = try #require(store.addAccount(name: "Cash", kind: .cash)).id
        store.setBalance(accountID: id, day: today, cents: 30_000)
        let travel = store.addGoal(FinanceGoalDraft(title: "Travel", targetCents: 120_000, targetDayKey: "2027-07-15",
                                                    savedCents: 7_500, accountID: id))
        let bike = store.addGoal(FinanceGoalDraft(title: "Bike", targetCents: 80_000, targetDayKey: "2027-08-15", accountID: id))
        let other = store.addGoal(FinanceGoalDraft(title: "Other", targetCents: 5_000, targetDayKey: "2027-09-15", accountID: otherID))
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let expectedIDs = Set([travel.id, bike.id])
        #expect(Set(store.goals(linkedTo: id).map(\.id)) == expectedIDs)
        #expect(model.trackedGoal(travel)?.saved.cents == 30_000)

        store.deleteAccount(id, undo: undo)
        #expect(store.goals(linkedTo: id).isEmpty)
        #expect(model.trackedGoal(travel)?.saved.cents == 7_500)
        #expect(model.trackedGoal(bike)?.saved.cents == 0)
        #expect(other.accountID == otherID)

        undo.perform()
        #expect(Set(store.goals(linkedTo: id).map(\.id)) == expectedIDs)
        #expect(model.trackedGoal(travel)?.saved.cents == 30_000)
        #expect(model.trackedGoal(bike)?.saved.cents == 30_000)
        #expect(other.accountID == otherID)
    }

    @Test func excludingAPlannedExpenseUpdatesTheTableAndTheFollowingMonths() throws {
        let cash = try #require(store.addAccount(name: "Cash", kind: .cash))
        store.setBalance(accountID: cash.id, day: today, cents: 500_000)
        let draft = FinancePlannedItemDraft(title: "Computer", amountCents: 140_000, dayKey: "2027-03-05")
        let item = try #require(store.addPlannedItem(draft))
        let before = try #require(model.forecastSnapshot)
        #expect(before.forecast.months[3].plannedItemIDs == [item.id])
        #expect(before.forecast.months[3].plannedNet.cents == -140_000)
        #expect(model.plannedItems(in: before.forecast).map(\.id) == [item.id])

        store.setIncluded(item.id, false)
        let after = try #require(model.forecastSnapshot)
        #expect(after.forecast.months[3].plannedItemIDs.isEmpty)
        #expect(model.plannedItems(in: after.forecast).isEmpty)
        #expect(after.forecast.months[3].middle.cents - before.forecast.months[3].middle.cents == 140_000)
        #expect(after.forecast.months[4].middle.cents - before.forecast.months[4].middle.cents == 140_000)
    }

    @Test func plannedDateExclusionsMatchTheActualForecastAcrossMonthAndYearBoundaries() throws {
        let lastDay = try #require(FinanceDay(key: "2027-11-30"))
        let cases: [(key: String, isIncluded: Bool, exclusion: FinancePlannedDateWindow.Exclusion?)] = [
            ("2026-12-14", true, .assumedBooked),
            ("2026-12-15", true, .assumedBooked),
            ("2026-12-16", true, nil),
            ("2026-12-31", true, nil),
            ("2027-01-01", true, nil),
            ("2027-11-30", true, nil),
            ("2027-12-01", true, .afterForecast(lastDay: lastDay)),
            ("2026-12-15", false, nil),
            ("2027-11-30", false, nil),
            ("2027-12-01", false, nil),
        ]
        let records = try cases.map { testCase in
            let draft = FinancePlannedItemDraft(title: testCase.key, amountCents: 500,
                                                dayKey: testCase.key, isIncluded: testCase.isIncluded)
            return try #require(store.addPlannedItem(draft))
        }
        let cash = try #require(store.addAccount(name: "Cash", kind: .cash))
        let allIDs = store.plannedItems().map(\.id)
        #expect(model.forecastSnapshot == nil)
        #expect(model.plannedItems(in: model.forecastSnapshot?.forecast).map(\.id) == allIDs)
        store.setBalance(accountID: cash.id, day: today, cents: 0)
        let snapshot = try #require(model.forecastSnapshot)
        let window = try #require(snapshot.plannedDateWindow)
        #expect(window.lastDay == lastDay)
        let countedIDs = Set(snapshot.forecast.months.flatMap(\.plannedItemIDs))
        for (testCase, record) in zip(cases, records) {
            let item = try #require(record.forecastItem)
            #expect(window.exclusion(for: item.day, isIncluded: item.isIncluded) == testCase.exclusion)
            #expect(countedIDs.contains(record.id) == (testCase.isIncluded && testCase.exclusion == nil))
        }

        #expect(model.plannedItems(in: snapshot.forecast).map(\.id) == allIDs.filter { countedIDs.contains($0) })
        #expect(model.plannedItems(in: nil).map(\.id) == allIDs)
        #expect(model.forecastSnapshot?.forecast == snapshot.forecast)

        let lastIncluded = try #require(records.first { $0.dayKey == "2027-11-30" && $0.isIncluded })
        var draft = lastIncluded.editDraft
        draft.dayKey = "2027-12-01"
        #expect(store.update(plannedItem: lastIncluded.id, draft))
        let updatedForecast = try #require(model.forecastSnapshot?.forecast)
        #expect(!model.plannedItems(in: updatedForecast).map(\.id).contains(lastIncluded.id))
    }

    @Test func tomorrowOnNewYearsDayIsIncludedAfterAnEmptyFirstMonth() throws {
        let newYearsEve = try #require(FinanceDay(key: "2026-12-31"))
        let newYearsDay = try #require(FinanceDay(key: "2027-01-01"))
        let item = PlannedItem(id: UUID(), direction: .expense, amount: Money(cents: 500), day: newYearsDay)
        let input = ForecastInput(today: newYearsEve, liquidStart: .zero, recurring: [], planned: [item],
                                  variablePerMonth: .zero, marginPercent: 15, buffer: .zero, months: 2)
        let snapshot = FinanceForecastSnapshot(input: input)
        let window = try #require(snapshot.plannedDateWindow)
        #expect(window.lastDay.key == "2027-01-31")
        #expect(window.exclusion(for: newYearsEve, isIncluded: true) == .assumedBooked)
        #expect(window.exclusion(for: newYearsDay, isIncluded: true) == nil)
        #expect(snapshot.forecast.months.map(\.plannedItemIDs) == [[], [item.id]])
    }

    @Test func undoRestoresTheItemWithItsOriginalIdentityAndAssignment() throws {
        let goal = store.addGoal(FinanceGoalDraft(title: "Travel", targetCents: 120_000, targetDayKey: "2027-07-15"))
        let draft = FinanceRecurringDraft(title: "Reserve", direction: .saving, amountCents: 15_000,
                                          anchorDayKey: "2026-12-15", goalID: goal.id)
        let entry = store.addRecurring(draft)
        let id = entry.id
        let date = entry.createdAt
        store.setPaused(id, true)
        store.setCancelTaskKey("local:cancel", for: id)
        let deleted = try #require(store.deleteRecurring(id))
        #expect(store.restoreRecurring(deleted))
        let restored = try #require(store.recurring().first)
        #expect(restored.id == id)
        #expect(restored.goalID == goal.id)
        #expect(restored.isPaused)
        #expect(restored.cancelTaskKey == "local:cancel")
        #expect(restored.createdAt == date)
        store.setPaused(id, false)
        #expect(store.restoreRecurring(deleted))
        #expect(!restored.isPaused)
        #expect(store.recurring().count == 1)
    }

    @Test func suggestedSpendingRequiresTwoCompleteBalanceDaysAndExplicitAdoption() throws {
        let cash = try #require(store.addAccount(name: "Cash", kind: .cash))
        let checking = try #require(store.addAccount(name: "Checking", kind: .checking))
        let earlier = today.adding(days: -30, calendar: testCalendar())
        store.setBalance(accountID: cash.id, day: earlier, cents: 35_000)
        store.setBalance(accountID: cash.id, day: today, cents: 20_000)
        store.setBalance(accountID: checking.id, day: today, cents: 150_000)
        #expect(model.variableSpendingSuggestion == nil)
        store.setBalance(accountID: checking.id, day: earlier, cents: 195_000)
        #expect(model.variableSpendingSuggestion?.cents == 60_000)
        #expect(model.settings.financeVariableSpendingCents == 0)
        model.adoptVariableSpendingSuggestion()
        #expect(model.settings.financeVariableSpendingCents == 60_000)
    }
}
