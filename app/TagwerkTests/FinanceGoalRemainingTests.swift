import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FinanceGoalRemainingTests {
    private let container: ModelContainer
    private let store: FinanceStore
    private let model: FinanceModel
    private let today = PlanDay(year: 2026, month: 12, day: 15)

    init() throws {
        let calendar = testCalendar()
        let date = today.startDate(in: calendar)
        container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        store = FinanceStore(context: container.mainContext, now: { date }, calendar: calendar)
        model = FinanceModel(store: store, lock: FinanceLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator()),
                             settings: settings, calendar: calendar)
    }

    @Test(arguments: [(72_550, 27_450), (100_000, 0), (120_000, 0)])
    func remainingUsesSavedCentsAndStopsAtZero(saved: Int, expected: Int64) throws {
        let goal = store.addGoal(FinanceGoalDraft(title: "Goal", targetCents: 100_000,
                                                  targetDayKey: "2027-07-15", savedCents: saved))
        let tracked = try #require(model.trackedGoal(goal))
        #expect(FinanceGoalsPage.remaining(for: goal, tracked: tracked).cents == expected)
    }

    @Test func remainingUsesTheLinkedAccountBalance() throws {
        let account = try #require(store.addAccount(name: "Savings", kind: .savings))
        store.setBalance(accountID: account.id, day: today, cents: 72_550)
        let goal = store.addGoal(FinanceGoalDraft(title: "Goal", targetCents: 100_000,
                                                  targetDayKey: "2027-07-15", savedCents: 1_000,
                                                  accountID: account.id))
        let tracked = try #require(model.trackedGoal(goal))
        #expect(FinanceGoalsPage.remaining(for: goal, tracked: tracked).cents == 27_450)
    }
}
