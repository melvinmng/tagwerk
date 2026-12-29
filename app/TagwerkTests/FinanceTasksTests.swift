import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct FinanceTasksTests {
    private let container: ModelContainer
    private let settings: AppSettings
    private let authenticator = FakeDeviceOwnerAuthenticator()
    private let lock: FinanceLock
    private let store: FinanceStore
    private let provider = FakeTaskProvider(source: .local)
    private let tasks: FinanceTasks

    init() throws {
        let calendar = testCalendar()
        let date = PlanDay(year: 2026, month: 12, day: 15).startDate(in: calendar)
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        settings.financeEnabled = true
        settings.financeLockEnabled = false
        lock = FinanceLock(settings: settings, authenticator: authenticator)
        store = FinanceStore(context: container.mainContext, now: { date }, calendar: calendar)
        let taskList = TaskListModel(providers: [provider], now: { date }, calendar: calendar)
        tasks = FinanceTasks(store: store, settings: settings, lock: lock, taskList: taskList)
    }

    private func subscription(title: String = "Fitnessstudio", deadline: String? = "2027-01-31") -> FinanceRecurringRecord {
        store.addRecurring(FinanceRecurringDraft(title: title, amountCents: 2_990,
                                                 anchorDayKey: "2026-12-15", cancelByDayKey: deadline))
    }

    @Test func cancellationCreatesOneLocalTaskOnTheDeadline() async throws {
        let item = subscription()
        #expect(await tasks.createCancellationTask(for: item.id, fields: item.cancellationTaskFields))
        #expect(await tasks.createCancellationTask(for: item.id, fields: item.cancellationTaskFields))
        #expect(provider.createdDrafts.count == 1)
        let draft = try #require(provider.createdDrafts.first)
        let postName = "Fitnessstudio"
        #expect(draft.title == String(localized: "\(postName) kündigen"))
        #expect(draft.notes == String(localized: "Aus Finanzen"))
        #expect(draft.due == DueDate(year: 2027, month: 1, day: 31))
        #expect(draft.recurrence == nil)
        #expect(item.cancelTaskKey == provider.tasks.first?.id.key)
        let titleContainsNumber = draft.title.contains(where: \.isNumber)
        #expect(!titleContainsNumber)
        #expect(draft.notes?.contains(where: \.isNumber) == false)
    }

    @Test func changedTitleOrDeadlineRequiresSavingBeforeCreation() async throws {
        let item = subscription()
        let original = item.cancellationTaskFields
        let renamed = FinanceCancellationTaskFields(title: "Sportverein", cancelByDayKey: item.cancelByDayKey)
        let rescheduled = FinanceCancellationTaskFields(title: item.title, cancelByDayKey: "2027-02-28")
        for fields in [renamed, rescheduled] {
            #expect(tasks.cancellationTaskOffer(for: item, fields: fields) == .saveFirst)
            #expect(!(await tasks.createCancellationTask(for: item.id, fields: fields)))
        }
        #expect(provider.createdDrafts.isEmpty)
        #expect(item.cancelTaskKey == nil)

        var edit = item.editDraft
        edit.title = renamed.title
        edit.cancelByDayKey = rescheduled.cancelByDayKey
        #expect(store.update(recurring: item.id, edit))
        let reopened = try #require(store.recurring().first { $0.id == item.id })
        #expect(!(await tasks.createCancellationTask(for: item.id, fields: original)))
        #expect(await tasks.createCancellationTask(for: reopened.id, fields: reopened.cancellationTaskFields))
        #expect(provider.createdDrafts.count == 1)
        let task = try #require(provider.createdDrafts.first)
        #expect(task.title == String(localized: "\(renamed.title) kündigen"))
        #expect(task.due == DueDate(year: 2027, month: 2, day: 28))
    }

    @Test func removingTheDeadlineHidesCreationAndClearsTheSavedOffer() async {
        let item = subscription()
        let original = item.cancellationTaskFields
        let removed = FinanceCancellationTaskFields(title: item.title, cancelByDayKey: nil)
        #expect(tasks.cancellationTaskOffer(for: item, fields: removed) == nil)
        #expect(!(await tasks.createCancellationTask(for: item.id, fields: removed)))

        var edit = item.editDraft
        edit.cancelByDayKey = nil
        #expect(store.update(recurring: item.id, edit))
        #expect(tasks.cancellationTaskOffer(for: item, fields: item.cancellationTaskFields) == nil)
        #expect(tasks.cancellationTaskOffer(for: item, fields: original) == .saveFirst)
        #expect(!(await tasks.createCancellationTask(for: item.id, fields: original)))
        #expect(provider.createdDrafts.isEmpty)
    }

    @Test func surroundingWhitespaceDoesNotChangeTheSavedTaskTitle() async {
        let item = subscription()
        let fields = FinanceCancellationTaskFields(title: " Fitnessstudio\n", cancelByDayKey: item.cancelByDayKey)
        #expect(await tasks.createCancellationTask(for: item.id, fields: fields))
        #expect(provider.createdDrafts.first?.title == FinanceTasks.cancellationTitle(item.title))
    }

    @Test func editingTheItemLeavesItsLinkedTaskUnchanged() async throws {
        let item = subscription()
        #expect(await tasks.createCancellationTask(for: item.id, fields: item.cancellationTaskFields))
        let original = try #require(provider.tasks.first)
        var edit = item.editDraft
        edit.title = "Sportverein"
        edit.cancelByDayKey = "2027-02-28"
        let fields = FinanceCancellationTaskFields(title: edit.title, cancelByDayKey: edit.cancelByDayKey)
        #expect(tasks.cancellationTaskOffer(for: item, fields: fields) == .linked)
        #expect(store.update(recurring: item.id, edit))
        #expect(await tasks.createCancellationTask(for: item.id, fields: fields))
        edit.cancelByDayKey = nil
        #expect(store.update(recurring: item.id, edit))
        #expect(tasks.cancellationTaskOffer(for: item, fields: item.cancellationTaskFields) == nil)
        #expect(item.cancelTaskKey == original.id.key)
        #expect(provider.createdDrafts.count == 1)
        #expect(provider.appliedEdits.isEmpty)
        #expect(provider.tasks.map(\.id) == [original.id])
        #expect(provider.tasks.first?.title == original.title)
        #expect(provider.tasks.first?.due == original.due)
    }

    @Test func aPostTitleContainingAnAmountIsReplacedWithAGenericTitle() async throws {
        let item = subscription(title: "Fitnessstudio 29,90 €")
        #expect(await tasks.createCancellationTask(for: item.id, fields: item.cancellationTaskFields))
        let draft = try #require(provider.createdDrafts.first)
        #expect(draft.title == String(localized: "Vertrag kündigen"))
        #expect(draft.notes == String(localized: "Aus Finanzen"))
    }

    @Test func clearingADeletedTaskReferenceLetsTheUserCreateItAgain() async throws {
        let item = subscription()
        #expect(await tasks.createCancellationTask(for: item.id, fields: item.cancellationTaskFields))
        let id = try #require(provider.tasks.first?.id)
        try await provider.delete(id, expectedVersion: nil)
        await tasks.refreshCancellationTask(for: item.id)
        #expect(item.cancelTaskKey == nil)
        #expect(await tasks.createCancellationTask(for: item.id, fields: item.cancellationTaskFields))
        #expect(provider.createdDrafts.count == 2)
        #expect(item.cancelTaskKey != id.key)
    }

    @Test func cancellationNeedsAnEnabledOfferAndARealDeadline() async {
        let undated = subscription(deadline: nil)
        let invalid = subscription(deadline: "2027-02-31")
        #expect(tasks.cancellationTaskOffer(for: undated, fields: undated.cancellationTaskFields) == nil)
        #expect(tasks.cancellationTaskOffer(for: invalid, fields: invalid.cancellationTaskFields) == nil)
        let dated = subscription()
        let changed = FinanceCancellationTaskFields(title: "Sportverein", cancelByDayKey: dated.cancelByDayKey)
        settings.financeCancelTaskOffered = false
        #expect(tasks.cancellationTaskOffer(for: dated, fields: dated.cancellationTaskFields) == nil)
        #expect(tasks.cancellationTaskOffer(for: dated, fields: changed) == nil)
        #expect(!(await tasks.createCancellationTask(for: dated.id, fields: dated.cancellationTaskFields)))
        settings.financeCancelTaskOffered = true
        settings.financeEnabled = false
        #expect(tasks.cancellationTaskOffer(for: dated, fields: changed) == nil)
        #expect(!(await tasks.createCancellationTask(for: dated.id, fields: dated.cancellationTaskFields)))
        #expect(provider.createdDrafts.isEmpty)
    }

    @Test func monthlyTaskStartsOnTheFirstOfTheFollowingYearAndIsCreatedOnce() async throws {
        #expect(await tasks.createBalanceTask())
        #expect(await tasks.createBalanceTask())
        #expect(provider.createdDrafts.count == 1)
        let draft = try #require(provider.createdDrafts.first)
        #expect(draft.due == DueDate(year: 2027, month: 1, day: 1))
        #expect(draft.recurrence == Recurrence(rule: .monthly(interval: 1, day: 1),
                                               start: PlanDay(year: 2027, month: 1, day: 1), end: nil, count: nil))
        #expect(draft.notes == String(localized: "Aus Finanzen"))
        #expect(tasks.hasBalanceTask)
        let id = try #require(provider.tasks.first?.id)
        provider.advanceDueOnCompletion = { _ in DueDate(year: 2027, month: 2, day: 1) }
        var completion = TaskEdit()
        completion.isCompleted = .set(true)
        let next = try await provider.apply(completion, to: id, expectedVersion: nil)
        #expect(next.id == id)
        #expect(next.due == DueDate(year: 2027, month: 2, day: 1))
        #expect(!next.isCompleted)
        #expect(settings.financeBalanceTaskKey == id.key)
    }

    @Test func completingOnlyTheLinkedTaskRequestsTheBalanceSheet() async throws {
        let unrelated = makeTask("Other", source: .local)
        tasks.taskCompleted(unrelated.id)
        #expect(tasks.queuedBalanceEntry == nil)

        #expect(await tasks.createBalanceTask())
        let id = try #require(provider.tasks.first?.id)
        tasks.taskCompleted(id)
        let request = try #require(tasks.queuedBalanceEntry)
        #expect(tasks.beginBalanceEntry(request))
        #expect(tasks.queuedBalanceEntry == nil)
        await tasks.authorizeBalanceEntry(request)
        #expect(tasks.balanceEntryReady == request)
        #expect(tasks.takeBalanceEntry(request))
        #expect(!tasks.takeBalanceEntry(request))
    }

    @Test func lockedRequestIsDroppedAfterAuthenticationFails() async throws {
        settings.financeLockEnabled = true
        authenticator.result = false
        authenticator.holds = true
        #expect(await tasks.createBalanceTask())
        let id = try #require(provider.tasks.first?.id)
        tasks.taskCompleted(id)
        let request = try #require(tasks.queuedBalanceEntry)
        #expect(tasks.beginBalanceEntry(request))
        async let authorization: Void = tasks.authorizeBalanceEntry(request)

        while authenticator.waitingCount == 0 { await Task.yield() }
        #expect(tasks.balanceEntryAwaitingAuthorization == request)
        #expect(tasks.balanceEntryReady == nil)
        authenticator.release()
        await authorization
        #expect(tasks.balanceEntryReady == nil)
        #expect(tasks.balanceEntryAwaitingAuthorization == nil)
        #expect(lock.isConcealed)
        #expect(authenticator.prompts == 1)
    }

    @Test func relockingBeforePresentationDropsAnAuthorizedRequest() async throws {
        settings.financeLockEnabled = true
        #expect(await tasks.createBalanceTask())
        let id = try #require(provider.tasks.first?.id)
        tasks.taskCompleted(id)
        let request = try #require(tasks.queuedBalanceEntry)
        #expect(tasks.beginBalanceEntry(request))
        await tasks.authorizeBalanceEntry(request)
        #expect(tasks.balanceEntryReady == request)
        lock.lockNow()
        #expect(!tasks.takeBalanceEntry(request))
        #expect(tasks.balanceEntryReady == nil)
    }

    @Test func switchingOffFinanceOrTheOfferLeavesTheTaskInTheList() async throws {
        #expect(await tasks.createBalanceTask())
        let id = try #require(provider.tasks.first?.id)
        settings.financeEnabled = false
        tasks.taskCompleted(id)
        #expect(tasks.queuedBalanceEntry == nil)
        settings.financeEnabled = true
        settings.financeBalanceTaskOffered = false
        tasks.taskCompleted(id)
        #expect(tasks.queuedBalanceEntry == nil)
        #expect(provider.tasks.map(\.id) == [id])
    }
}
