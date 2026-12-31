import Foundation
import SwiftData
import Testing
import TagwerkCore
import TagwerkFinance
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
        #expect(tracked.remaining.cents == expected)
    }

    @Test func remainingUsesTheLinkedAccountBalance() throws {
        let account = try #require(store.addAccount(name: "Savings", kind: .savings))
        store.setBalance(accountID: account.id, day: today, cents: 72_550)
        let goal = store.addGoal(FinanceGoalDraft(title: "Goal", targetCents: 100_000,
                                                  targetDayKey: "2027-07-15", savedCents: 1_000,
                                                  accountID: account.id))
        let tracked = try #require(model.trackedGoal(goal))
        #expect(tracked.remaining.cents == 27_450)
    }

    @Test(arguments: [("de_DE", "1.200,01"), ("en_GB", "1,200.01")])
    func newGoalPreviewFollowsAmountsAndDateUntilSaved(localeID: String, amount: String) throws {
        let locale = Locale(identifier: localeID)
        var form = FinanceGoalForm(target: amount, targetDate: PlanDay(year: 2027, month: 7, day: 15).startDate(in: model.calendar))
        func preview() throws -> FinanceTrackedGoal {
            let draft = try #require(form.draft(calendar: model.calendar, accounts: [], locale: locale))
            return try #require(model.trackedGoal(draft, recordID: nil))
        }

        let initial = try preview()
        #expect(initial.remaining.cents == 120_001)
        #expect(initial.requiredMonthlyRate?.cents == 17_143)
        form.saved = "200"
        #expect(try preview().requiredMonthlyRate?.cents == 14_286)
        form.target = "900"
        #expect(try preview().requiredMonthlyRate?.cents == 10_000)
        form.targetDate = PlanDay(year: 2027, month: 3, day: 15).startDate(in: model.calendar)
        let changed = try preview()
        #expect(changed.remaining.cents == 70_000)
        #expect(changed.requiredMonthlyRate?.cents == 23_334)
        #expect(store.goals().isEmpty)

        form.title = "Trip"
        let draft = try #require(form.draft(calendar: model.calendar, accounts: [], locale: locale))
        let listed = try #require(model.trackedGoal(store.addGoal(draft)))
        #expect(listed.remaining == changed.remaining)
        #expect(listed.status == changed.status)
    }

    @Test func editedGoalPreviewSwitchesBetweenBalancesWithoutWriting() throws {
        let first = try #require(store.addAccount(name: "First", kind: .savings))
        let second = try #require(store.addAccount(name: "Second", kind: .savings))
        store.setBalance(accountID: first.id, day: today, cents: 30_000)
        store.setBalance(accountID: second.id, day: today, cents: 65_000)
        store.archive(first.id)
        let original = FinanceGoalDraft(title: "Trip", targetCents: 100_000, targetDayKey: "2027-07-15",
                                        savedCents: 2_000, accountID: first.id)
        let goal = store.addGoal(original)
        store.addRecurring(FinanceRecurringDraft(title: "Transfer", direction: .saving, amountCents: 5_000,
                                                anchorDayKey: "2026-12-15", goalID: goal.id))
        let revision = store.revision
        let accounts = store.accounts(includingArchived: true)
        var form = FinanceGoalForm(title: original.title, target: "1000", saved: "20",
                                   targetDate: PlanDay(year: 2027, month: 7, day: 15).startDate(in: model.calendar),
                                   usesAccount: true, accountID: first.id)
        let firstDraft = try #require(form.draft(calendar: model.calendar, accounts: accounts))
        #expect(model.trackedGoal(firstDraft, recordID: goal.id)?.requiredMonthlyRate?.cents == 10_000)
        form.accountID = second.id
        let changed = try #require(form.draft(calendar: model.calendar, accounts: accounts))
        let preview = try #require(model.trackedGoal(changed, recordID: goal.id))
        #expect(preview.remaining.cents == 35_000)
        #expect(preview.requiredMonthlyRate?.cents == 5_000)
        #expect(preview.status.isOnTrack)
        form.usesAccount = false
        let manual = try #require(form.draft(calendar: model.calendar, accounts: accounts))
        #expect(manual.accountID == nil)
        #expect(model.trackedGoal(manual, recordID: goal.id)?.remaining.cents == 98_000)
        #expect(goal.editDraft == original)
        #expect(store.revision == revision)

        try #require(store.update(goal: goal.id, changed))
        let listed = try #require(model.trackedGoal(goal))
        #expect(listed.remaining == preview.remaining)
        #expect(listed.status == preview.status)
    }

    @Test func invalidInputsClearThePreviewAndShortOrReachedGoalsHaveNoRate() throws {
        let calendar = model.calendar
        var form = FinanceGoalForm(target: "1000", targetDate: today.adding(days: 60, calendar: calendar).startDate(in: calendar))
        let valid = try #require(form.draft(calendar: calendar, accounts: []))
        #expect(model.trackedGoal(valid, recordID: nil)?.requiredMonthlyRate != nil)
        for invalid in ["", "0", "-1", "12 34"] {
            form.target = invalid
            #expect(form.draft(calendar: calendar, accounts: []) == nil)
        }
        form.target = "1000"
        form.saved = "12 34"
        #expect(form.draft(calendar: calendar, accounts: []) == nil)
        form.saved = "1000"
        let reached = try #require(form.draft(calendar: calendar, accounts: []))
        let complete = try #require(model.trackedGoal(reached, recordID: nil))
        #expect(complete.remaining == .zero)
        #expect(complete.requiredMonthlyRate == nil)
        form.saved = ""
        form.targetDate = today.adding(days: 1, calendar: calendar).startDate(in: calendar)
        let short = try #require(form.draft(calendar: calendar, accounts: []))
        let near = try #require(model.trackedGoal(short, recordID: nil))
        #expect(near.remaining.cents == 100_000)
        #expect(near.requiredMonthlyRate == nil)
        form.usesAccount = true
        #expect(form.draft(calendar: calendar, accounts: []) == nil)
        form.accountID = UUID()
        #expect(form.draft(calendar: calendar, accounts: []) == nil)
    }
}
