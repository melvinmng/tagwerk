import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FinanceForecastOverviewTests {
    private let container: ModelContainer
    private let store: FinanceStore
    private let model: FinanceModel

    init() throws {
        let calendar = testCalendar()
        let today = PlanDay(year: 2026, month: 12, day: 15).startDate(in: calendar)
        container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        store = FinanceStore(context: container.mainContext, now: { today }, calendar: calendar)
        model = FinanceModel(store: store, lock: FinanceLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator()),
                             settings: settings, calendar: calendar)
    }

    private func overview() -> FinanceGoalOverview? {
        FinanceGoalOverview.select(from: store.goals(), model: model)
    }

    @Test func noGoalsHasNoDetail() {
        #expect(overview()?.title == nil)
    }

    @Test func firstUnfinishedGoalShowsItsMonthlyAmount() throws {
        store.addGoal(FinanceGoalDraft(title: "Reached", targetCents: 100_000, targetDayKey: "2027-01-15", savedCents: 100_000))
        store.addGoal(FinanceGoalDraft(title: "Travel", targetCents: 120_000, targetDayKey: "2027-07-15", savedCents: 30_000))
        store.addGoal(FinanceGoalDraft(title: "Later", targetCents: 100_000, targetDayKey: "2027-08-15"))
        let result = try #require(overview())
        #expect(result.title == "Travel")
        #expect(result.detail == .monthly(12_858))
    }

    @Test func allReachedFallsBackToFirstGoal() throws {
        store.addGoal(FinanceGoalDraft(title: "First", targetCents: 100_000, targetDayKey: "2027-01-15", savedCents: 100_000))
        store.addGoal(FinanceGoalDraft(title: "Second", targetCents: 100_000, targetDayKey: "2027-02-15", savedCents: 100_000))
        let result = try #require(overview())
        #expect(result.title == "First")
        #expect(result.detail == .reached)
    }

    @Test func dueGoalShowsDueInsteadOfMonthlyAmount() throws {
        store.addGoal(FinanceGoalDraft(title: "Due", targetCents: 100_000, targetDayKey: "2026-12-15"))
        let result = try #require(overview())
        #expect(result.title == "Due")
        #expect(result.detail == .due)
    }
}
