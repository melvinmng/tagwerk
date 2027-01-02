import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The finance records, the schema and the settings of the finance area. All names and amounts are invented.
@MainActor
struct FinanceStoreTests {
    final class Clock { var now = testNow() }
    let container: ModelContainer
    let clock = Clock()
    let store: FinanceStore
    let calendar = testCalendar()
    /// Wednesday, 18 November 2026.
    let today = PlanDay(year: 2026, month: 11, day: 18)

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let clock = self.clock
        store = FinanceStore(context: container.mainContext, now: { clock.now }, calendar: testCalendar())
    }

    private func ago(_ days: Int) -> PlanDay { today.adding(days: -days, calendar: calendar) }

    @discardableResult
    private func addAccount(_ name: String = "Girokonto", kind: FinanceAccountKind = .checking) throws -> FinanceAccountRecord {
        try #require(store.addAccount(name: name, kind: kind))
    }

    // MARK: Schema

    @Test func schema_containsTheSixFinanceModels() {
        let names = Set(ModelContainerFactory.schema.entities.map(\.name))
        let expected: Set<String> = ["FinanceAccountRecord", "FinanceBalanceRecord", "FinanceRecurringRecord",
                                     "FinancePlannedItemRecord", "FinanceGoalRecord", "FinanceCalculationRecord"]
        #expect(expected.isSubset(of: names))
    }

    // MARK: Round trip

    @Test func everyModel_roundTripsAllFields() throws {
        let context = container.mainContext
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let accountID = UUID(), goalID = UUID()

        let account = FinanceAccountRecord(name: "Tagesgeld", kind: .savings, createdAt: created)
        account.id = accountID
        account.countsAsLiquid = false
        account.sortIndex = 7
        account.isArchived = true
        account.note = "Notiz"
        context.insert(account)

        let balance = FinanceBalanceRecord(accountID: accountID, dayKey: "2026-12-01", amountCents: -123_456, createdAt: created)
        context.insert(balance)

        let recurring = FinanceRecurringRecord(title: "Miete", direction: .saving, amountCents: 95_050, createdAt: created)
        recurring.intervalMonths = 3
        recurring.anchorDayKey = "2026-01-31"
        recurring.endDayKey = "2028-12-31"
        recurring.adjustBasisPointsPerYear = -250
        recurring.categoryRaw = FinanceCategory.housing.rawValue
        recurring.cancelByDayKey = "2027-06-30"
        recurring.cancelTaskKey = "local:task-1"
        recurring.goalID = goalID
        recurring.isPaused = true
        recurring.note = "Hinweis"
        context.insert(recurring)

        let bare = FinanceRecurringRecord(title: "Gehalt", direction: .income, amountCents: 300_000, createdAt: created)
        context.insert(bare)

        let planned = FinancePlannedItemRecord(title: "Reparatur", direction: .expense, amountCents: 45_000, dayKey: "2027-02-14",
                                               createdAt: created)
        planned.isIncluded = false
        planned.note = "Auto"
        context.insert(planned)

        let goal = FinanceGoalRecord(title: "Urlaub", targetCents: 200_000, targetDayKey: "2027-07-01", createdAt: created)
        goal.id = goalID
        goal.savedCents = 12_345
        goal.accountID = accountID
        context.insert(goal)

        let payload = Data("{\"years\":10}".utf8)
        let calculation = FinanceCalculationRecord(kind: .loan, title: "Darlehen", parameters: payload, createdAt: created)
        calculation.parametersVersion = 2
        context.insert(calculation)
        try context.save()

        // A fresh context reads the saved rows, not the objects above.
        let fresh = ModelContext(container)
        let accounts = try fresh.fetch(FetchDescriptor<FinanceAccountRecord>())
        #expect(accounts.count == 1)
        let a = try #require(accounts.first)
        #expect(a.id == accountID && a.name == "Tagesgeld" && a.kind == .savings && a.countsAsLiquid == false)
        #expect(a.sortIndex == 7 && a.isArchived && a.note == "Notiz" && a.createdAt == created)

        let b = try #require(try fresh.fetch(FetchDescriptor<FinanceBalanceRecord>()).first)
        #expect(b.accountID == accountID && b.dayKey == "2026-12-01" && b.amountCents == -123_456 && b.createdAt == created)

        let recurrings = try fresh.fetch(FetchDescriptor<FinanceRecurringRecord>())
        let r = try #require(recurrings.first { $0.title == "Miete" })
        #expect(r.direction == .saving && r.amountCents == 95_050 && r.intervalMonths == 3 && r.anchorDayKey == "2026-01-31")
        #expect(r.endDayKey == "2028-12-31" && r.adjustBasisPointsPerYear == -250 && r.category == .housing)
        #expect(r.cancelByDayKey == "2027-06-30" && r.cancelTaskKey == "local:task-1" && r.goalID == goalID)
        #expect(r.isPaused && r.note == "Hinweis" && r.createdAt == created)
        // `nil` values stay `nil`.
        let n = try #require(recurrings.first { $0.title == "Gehalt" })
        #expect(n.endDayKey == nil && n.adjustBasisPointsPerYear == nil && n.cancelByDayKey == nil && n.cancelTaskKey == nil)
        #expect(n.goalID == nil && n.category == .other && !n.isPaused && n.intervalMonths == 1)

        let p = try #require(try fresh.fetch(FetchDescriptor<FinancePlannedItemRecord>()).first)
        #expect(p.title == "Reparatur" && p.direction == .expense && p.amountCents == 45_000 && p.dayKey == "2027-02-14")
        #expect(!p.isIncluded && p.note == "Auto" && p.createdAt == created)

        let g = try #require(try fresh.fetch(FetchDescriptor<FinanceGoalRecord>()).first)
        #expect(g.id == goalID && g.title == "Urlaub" && g.targetCents == 200_000 && g.targetDayKey == "2027-07-01")
        #expect(g.savedCents == 12_345 && g.accountID == accountID && g.createdAt == created)

        let c = try #require(try fresh.fetch(FetchDescriptor<FinanceCalculationRecord>()).first)
        #expect(c.kind == .loan && c.title == "Darlehen" && c.parametersVersion == 2 && c.parameters == payload && c.createdAt == created)
    }

    @Test func models_haveDefaultsForEveryField() {
        let account = FinanceAccountRecord(name: "", kind: .checking, createdAt: .distantPast)
        #expect(account.countsAsLiquid && account.sortIndex == 0 && !account.isArchived && account.note.isEmpty)
        let calculation = FinanceCalculationRecord(kind: .savingsPlan, title: "", parameters: Data(), createdAt: .distantPast)
        #expect(calculation.parametersVersion == 1)
        // Unreadable raw values fall back instead of crashing.
        account.kindRaw = "unknown"
        #expect(account.kind == .other)
    }

    // MARK: Settings

    @Test func settings_defaults() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        #expect(settings.financeEnabled == false)
        #expect(settings.financeIntroShown == false)
        #expect(settings.financeEncryptionPromptShown == false)
        #expect(settings.financeLockEnabled == true)
        #expect(settings.financeInBackup == true)
        #expect(settings.financeVariableSpendingCents == 0)
        #expect(settings.financeVariableMarginPercent == 15)
        #expect(settings.financeBufferCents == 0)
        #expect(settings.financeCancelTaskOffered == true)
        #expect(settings.financeBalanceTaskOffered == true)
        #expect(settings.financeBalanceTaskKey == "")
        #expect(settings.financeTaxRateMilliPercent == 26_375)
        #expect(settings.financeTaxAllowanceCents == 100_000)
        #expect(settings.financeTaxPartialExemptionPercent == 30)
        #expect(settings.financeTaxValuesDayKey == "")
    }

    // MARK: Opening an old store

    @Test func storeOpenedWithTheOldSchema_reopensWithTheNewOne() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "finance-schema-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "store.sqlite")

        let oldTypes = ModelContainerFactory.baseModelTypes
        #expect(ModelContainerFactory.financeModelTypes.count == 6)

        do {
            let oldConfiguration = ModelConfiguration(schema: Schema(oldTypes), url: url, cloudKitDatabase: .none)
            let oldContainer = try ModelContainer(for: Schema(oldTypes), configurations: oldConfiguration)
            let task = LocalTask(title: "Alt", createdAt: testNow())
            oldContainer.mainContext.insert(task)
            try oldContainer.mainContext.save()
        }

        let newConfiguration = ModelConfiguration(schema: ModelContainerFactory.schema, url: url, cloudKitDatabase: .none)
        let newContainer = try ModelContainer(for: ModelContainerFactory.schema, configurations: newConfiguration)
        let context = newContainer.mainContext
        let tasks = try context.fetch(FetchDescriptor<LocalTask>())
        #expect(tasks.map(\.title) == ["Alt"])
        #expect(try context.fetch(FetchDescriptor<FinanceAccountRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceBalanceRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceRecurringRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinancePlannedItemRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceGoalRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<FinanceCalculationRecord>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<TaskLoadRecord>()).isEmpty)
    }

    // MARK: Accounts

    @Test func addAccount_trimsAndRejectsEmptyNames() throws {
        let account = try #require(store.addAccount(name: "  Girokonto \n", kind: .checking))
        #expect(account.name == "Girokonto" && account.createdAt == clock.now)
        #expect(store.addAccount(name: "   ", kind: .savings) == nil)
        #expect(store.addAccount(name: "", kind: .cash) == nil)
        #expect(store.accounts().count == 1)
    }

    @Test func addAccount_setsLiquidByKind() throws {
        let expected: [FinanceAccountKind: Bool] = [.checking: true, .savings: true, .cash: true,
                                                    .securities: false, .liability: false, .other: false]
        for kind in FinanceAccountKind.allCases {
            let account = try addAccount(kind.rawValue, kind: kind)
            #expect(account.countsAsLiquid == expected[kind], "\(kind)")
        }
        #expect(store.accounts().map(\.kind) == FinanceAccountKind.allCases)
    }

    @Test func accounts_areSortedBySortIndexThenCreation() throws {
        let first = try addAccount("A")
        clock.now = clock.now.addingTimeInterval(60)
        let second = try addAccount("B")
        clock.now = clock.now.addingTimeInterval(60)
        let third = try addAccount("C")
        // Equal sort indexes fall back to the creation time.
        second.sortIndex = 0
        third.sortIndex = 0
        first.sortIndex = 0
        #expect(store.accounts().map(\.name) == ["A", "B", "C"])
        first.sortIndex = 5
        store.noteExternalChange()
        #expect(store.accounts().map(\.name) == ["B", "C", "A"])
        #expect(store.account(second.id)?.name == "B")
    }

    @Test func updateAccount_changesFieldsAndKeepsTheNameNonEmpty() throws {
        let account = try addAccount()
        #expect(store.updateAccount(account.id, name: " Gehalt ", kind: .savings, countsAsLiquid: false, note: " n "))
        #expect(account.name == "Gehalt" && account.kind == .savings && !account.countsAsLiquid && account.note == "n")
        #expect(!store.updateAccount(account.id, name: "  ", kind: .cash, countsAsLiquid: true, note: ""))
        #expect(account.name == "Gehalt" && account.kind == .savings)
        #expect(!store.updateAccount(UUID(), name: "X", kind: .cash, countsAsLiquid: true, note: ""))
    }

    // MARK: Balances

    @Test func setBalance_replacesTheSameDay() throws {
        let account = try addAccount()
        let first = try #require(store.setBalance(accountID: account.id, day: ago(1), cents: 100_000))
        let second = try #require(store.setBalance(accountID: account.id, day: ago(1), cents: -5_050))
        #expect(first.id == second.id)
        #expect(store.balances(of: account.id).count == 1)
        #expect(store.balances(of: account.id).first?.amountCents == -5_050)
        #expect(store.balances(of: account.id).first?.dayKey == "2026-11-17")
        // Another day adds a balance.
        store.setBalance(accountID: account.id, day: today, cents: 7)
        #expect(store.balances(of: account.id).map(\.dayKey) == ["2026-11-18", "2026-11-17"])
    }

    @Test func setBalance_inTheFuture_isRefused() throws {
        let account = try addAccount()
        let tomorrow = today.adding(days: 1, calendar: calendar)
        #expect(store.setBalance(accountID: account.id, day: tomorrow, cents: 1) == nil)
        #expect(store.balances(of: account.id).isEmpty)
        // Today itself and an unknown account.
        #expect(store.setBalance(accountID: account.id, day: today, cents: 1) != nil)
        #expect(store.setBalance(accountID: UUID(), day: today, cents: 1) == nil)
    }

    @Test func recordBalances_writesEveryActiveAccount_emptyKeepsTheLastValue() throws {
        let checking = try addAccount("Giro")
        let savings = try addAccount("Spar", kind: .savings)
        let fresh = try addAccount("Neu")
        let archived = try addAccount("Alt")
        store.archive(archived.id)
        store.setBalance(accountID: checking.id, day: ago(30), cents: 50_000)
        store.setBalance(accountID: savings.id, day: ago(30), cents: 1_000_000)

        let written = store.recordBalances(day: today, values: [checking.id: 123_456, savings.id: nil, archived.id: 9])
        // The empty field takes over the last balance, the account without any balance gets none, the archived one is skipped.
        #expect(Set(written.map(\.accountID)) == [checking.id, savings.id])
        #expect(store.latestBalance(of: checking.id)?.amountCents == 123_456)
        #expect(store.latestBalance(of: savings.id)?.amountCents == 1_000_000)
        #expect(store.latestBalance(of: savings.id)?.dayKey == "2026-11-18")
        #expect(store.balances(of: fresh.id).isEmpty && store.balances(of: archived.id).isEmpty)

        // A second sheet for the same day replaces instead of duplicating.
        store.recordBalances(day: today, values: [checking.id: 1])
        #expect(store.balances(of: checking.id).count == 2 && store.latestBalance(of: checking.id)?.amountCents == 1)
        // The future is refused as a whole.
        #expect(store.recordBalances(day: today.adding(days: 1, calendar: calendar), values: [checking.id: 5]).isEmpty)
    }

    @Test func latestBalance_isTheNewestDay() throws {
        let account = try addAccount()
        store.setBalance(accountID: account.id, day: ago(5), cents: 1)
        store.setBalance(accountID: account.id, day: ago(1), cents: 3)
        store.setBalance(accountID: account.id, day: ago(10), cents: 2)
        #expect(store.latestBalance(of: account.id)?.amountCents == 3)
        let newest = try #require(store.latestBalance(of: account.id))
        store.deleteBalance(newest.id)
        #expect(store.latestBalance(of: account.id)?.amountCents == 1)
        #expect(store.latestBalance(of: UUID()) == nil)
    }

    @Test func deleteAccount_removesBalances_andDetachesGoals() throws {
        let account = try addAccount()
        let other = try addAccount("Andere")
        store.setBalance(accountID: account.id, day: today, cents: 100)
        store.setBalance(accountID: other.id, day: today, cents: 200)
        let goal = store.addGoal(FinanceGoalDraft(title: "Urlaub", targetCents: 1_000, targetDayKey: "2027-01-01", savedCents: 5,
                                                  accountID: account.id))
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let id = account.id
        store.deleteAccount(id, undo: undo)
        #expect(store.account(id) == nil)
        #expect(store.balances(of: id).isEmpty)
        #expect(store.balances(of: other.id).count == 1)
        #expect(goal.accountID == nil && goal.savedCents == 5)
        undo.perform()
        #expect(store.account(id)?.name == "Girokonto")
        #expect(store.balances(of: id).first?.amountCents == 100)
        #expect(goal.accountID == id)
    }

    @Test func archive_keepsHistory_andLeavesTheLists() throws {
        let account = try addAccount()
        store.setBalance(accountID: account.id, day: today, cents: 100)
        store.archive(account.id)
        #expect(store.accounts().isEmpty)
        #expect(store.accounts(includingArchived: true).map(\.id) == [account.id])
        #expect(store.balances(of: account.id).count == 1)
        store.archive(account.id, false)
        #expect(store.accounts().count == 1)
    }

    // MARK: Recurring items

    @Test func recurring_amountIsPositive_intervalIsClamped() throws {
        let item = store.addRecurring(FinanceRecurringDraft(title: " Miete ", direction: .expense, amountCents: -95_000, intervalMonths: 0,
                                                            anchorDayKey: "2026-01-01"))
        #expect(item.title == "Miete" && item.amountCents == 95_000 && item.intervalMonths == 1 && item.createdAt == clock.now)
        var draft = FinanceRecurringDraft(title: "Jahr", direction: .expense, amountCents: 1, intervalMonths: 99)
        #expect(store.addRecurring(draft).intervalMonths == 24)
        draft.intervalMonths = -3
        #expect(store.addRecurring(draft).intervalMonths == 1)
        #expect(store.update(recurring: item.id, FinanceRecurringDraft(title: "Miete neu", direction: .income, amountCents: -1,
                                                                       intervalMonths: 12)))
        #expect(item.title == "Miete neu" && item.direction == .income && item.amountCents == 1 && item.intervalMonths == 12)
        #expect(!store.update(recurring: UUID(), draft))
        store.setPaused(item.id, true)
        #expect(item.isPaused)
        store.deleteRecurring(item.id)
        #expect(store.recurring().count == 2)
    }

    @Test func recurringFailedDeletionKeepsPaymentAndDoesNotOfferUndo() throws {
        let failing = FinanceStore(context: container.mainContext, saveRecurringChange: { _ in
            throw CocoaError(.fileWriteUnknown)
        })
        let id = store.addRecurring(FinanceRecurringDraft(title: "Rent", amountCents: 500)).id
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(!FinanceRecurringPage.delete(id, store: failing, undo: undo))
        #expect(undo.notice == nil)
        #expect(failing.revision == 0)
        #expect(!failing.context.hasChanges)
        #expect(failing.recurring().map(\.id) == [id])
        let reader = ModelContext(container)
        let persisted = try reader.fetch(FetchDescriptor<FinanceRecurringRecord>())
        #expect(persisted.map(\.id) == [id])
        #expect(!FinanceRecurringPage.delete(UUID(), store: store, undo: undo))
        #expect(undo.notice == nil)
    }

    @Test func recurringUndoRetriesFailedSavesWithoutLeavingDuplicates() throws {
        let id = store.addRecurring(FinanceRecurringDraft(title: "Rent", amountCents: 500)).id
        store.setPaused(id, true)
        store.setCancelTaskKey("local:rent", for: id)
        var attempt = 0
        let payments = FinanceStore(context: container.mainContext, saveRecurringChange: { context in
            attempt += 1
            if (2...3).contains(attempt) { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        #expect(FinanceRecurringPage.delete(id, store: payments, undo: undo))
        #expect(undo.notice?.caption.key == "Gelöscht")
        #expect(try ModelContext(container).fetchCount(FetchDescriptor<FinanceRecurringRecord>()) == 0)
        for _ in 0..<2 {
            undo.perform()
            #expect(undo.notice?.caption.key == "Speichern fehlgeschlagen")
            #expect(undo.notice?.actionTitle.key == "Erneut versuchen")
            #expect(undo.notice?.title == "Rent")
            #expect(payments.revision == 1)
            #expect(!payments.context.hasChanges)
            #expect(payments.recurring().isEmpty)
        }
        undo.perform()
        #expect(undo.notice == nil)
        #expect(payments.revision == 2)
        let reader = ModelContext(container)
        let persisted = try reader.fetch(FetchDescriptor<FinanceRecurringRecord>())
        #expect(persisted.map(\.id) == [id])
        let restored = try #require(persisted.first)
        #expect(restored.isPaused)
        #expect(restored.cancelTaskKey == "local:rent")
    }

    @Test func recurringDeleteAndUndoLeaveUnrelatedPendingChangesUntouched() throws {
        let account = try addAccount()
        let id = store.addRecurring(FinanceRecurringDraft(title: "Rent", amountCents: 500)).id
        account.note = "Pending edit"
        #expect(store.deleteRecurring(id) == nil)
        #expect(store.context.hasChanges)
        #expect(account.note == "Pending edit")
        #expect(store.recurring().map(\.id) == [id])
        try store.context.save()
        let deleted = try #require(store.deleteRecurring(id))
        account.note = "Another edit"
        #expect(!store.restoreRecurring(deleted))
        #expect(store.context.hasChanges)
        #expect(account.note == "Another edit")
        #expect(store.recurring().isEmpty)
        try store.context.save()
        #expect(store.restoreRecurring(deleted))
        #expect(store.recurring().map(\.id) == [id])
    }

    @Test func recurringUndoOmitsGoalDeletedInTheMeantime() throws {
        let goalID = store.addGoal(FinanceGoalDraft(title: "Travel", targetCents: 100)).id
        let id = store.addRecurring(FinanceRecurringDraft(title: "Reserve", direction: .saving,
                                                          amountCents: 10, goalID: goalID)).id
        let deleted = try #require(store.deleteRecurring(id))
        let deletion = try #require(store.goalDeletion(goalID))
        #expect(deletion.paymentIDs.isEmpty)
        #expect(store.deleteGoal(deletion))
        #expect(store.restoreRecurring(deleted))
        let restored = try #require(store.recurring().first)
        #expect(restored.id == id)
        #expect(restored.goalID == nil)
    }

    @Test func recurring_goalLinkOnlyForSavings() {
        let goal = store.addGoal(FinanceGoalDraft(title: "Ziel", targetCents: 100, targetDayKey: "2027-01-01"))
        let saving = store.addRecurring(FinanceRecurringDraft(title: "Rate", direction: .saving, amountCents: 10, goalID: goal.id))
        let expense = store.addRecurring(FinanceRecurringDraft(title: "Miete", direction: .expense, amountCents: 10, goalID: goal.id))
        #expect(saving.goalID == goal.id && expense.goalID == nil)
    }

    @Test func plannedCreationRetriesOnceAfterFailureAndIgnoresRepeatedSubmissions() throws {
        let draft = FinancePlannedItemDraft(title: "Refund", direction: .income, amountCents: 500,
                                            dayKey: "2026-01-01", isIncluded: false, note: "Receipt")
        let values = FinancePlannedFormValues(draft: draft, amount: "12", date: today.startDate(in: calendar), calendar: calendar)
        let submission = FinancePlannedSubmission()
        let mode = FinancePlannedSheet.Mode.template(draft)
        let otherStore = store
        var attempts = 0
        let items = FinanceStore(context: container.mainContext, savePlannedChange: { context in
            attempts += 1
            if attempts == 1 { throw CocoaError(.fileWriteUnknown) }
            try context.save()
            // The context is clean again, but the original submission has not returned yet.
            #expect(!submission.save(values, mode: mode, store: otherStore))
        })

        #expect(!submission.save(values, mode: mode, store: items))
        #expect(submission.showsError)
        #expect(!container.mainContext.hasChanges)
        #expect(items.plannedItems().isEmpty)
        #expect(items.revision == 0)
        #expect(!submission.save(values, mode: mode, store: items))

        submission.showsError = false
        #expect(submission.save(values, mode: mode, store: items))
        #expect(!submission.save(values, mode: mode, store: items))
        #expect(attempts == 2)
        #expect(items.revision == 1)
        var expected = draft
        expected.amountCents = 1_200
        expected.dayKey = "2026-11-18"
        let reader = ModelContext(container)
        let persisted = try reader.fetch(FetchDescriptor<FinancePlannedItemRecord>())
        #expect(persisted.map(\.editDraft) == [expected])
    }

    @Test func plannedEditRestoresOriginalOnFailureAndRetriesInPlace() throws {
        let original = FinancePlannedItemDraft(title: "Travel", amountCents: 500, dayKey: "2026-12-01")
        let id = try #require(store.addPlannedItem(original)).id
        let draft = FinancePlannedItemDraft(title: "Refund", direction: .income, isIncluded: false, note: "Receipt")
        let values = FinancePlannedFormValues(draft: draft, amount: "12", date: today.startDate(in: calendar), calendar: calendar)
        let submission = FinancePlannedSubmission()
        var fail = true
        let items = FinanceStore(context: container.mainContext, savePlannedChange: { context in
            if fail { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        #expect(!submission.save(values, mode: .edit(id), store: items))
        #expect(submission.showsError)
        #expect(!container.mainContext.hasChanges)
        #expect(items.plannedItems().map(\.editDraft) == [original])
        #expect(items.revision == 0)

        fail = false
        submission.showsError = false
        #expect(submission.save(values, mode: .edit(id), store: items))
        #expect(items.plannedItems().map(\.id) == [id])
        #expect(items.plannedItems().first?.editDraft == values.saveDraft)
        #expect(items.revision == 1)
    }

    @Test func missingPlannedItemKeepsTheEditOpenWithoutCreatingAReplacement() {
        let draft = FinancePlannedItemDraft(title: "Refund")
        let values = FinancePlannedFormValues(draft: draft, amount: "12", date: today.startDate(in: calendar), calendar: calendar)
        let submission = FinancePlannedSubmission()
        #expect(!submission.save(values, mode: .edit(UUID()), store: store))
        #expect(submission.showsError)
        #expect(store.plannedItems().isEmpty)
        #expect(store.revision == 0)
    }

    @Test func plannedSavesLeaveUnrelatedPendingChangesUntouched() throws {
        let original = FinancePlannedItemDraft(title: "Travel", amountCents: 500, dayKey: "2026-12-01")
        let id = try #require(store.addPlannedItem(original)).id
        let account = try addAccount("Cash")
        let revision = store.revision
        account.name = "Pending"
        let draft = FinancePlannedItemDraft(title: "Refund")
        let values = FinancePlannedFormValues(draft: draft, amount: "12", date: today.startDate(in: calendar), calendar: calendar)
        let submission = FinancePlannedSubmission()
        #expect(!submission.save(values, mode: .create, store: store))
        #expect(submission.showsError)
        #expect(!store.update(plannedItem: id, draft))
        #expect(store.revision == revision)
        #expect(store.plannedItems().map(\.editDraft) == [original])
        #expect(account.name == "Pending")
        #expect(container.mainContext.hasChanges)
        let reader = ModelContext(container)
        let accounts = try reader.fetch(FetchDescriptor<FinanceAccountRecord>())
        #expect(accounts.map(\.name) == ["Cash"])
    }

    @Test func plannedItems_areSortedByDay_andSavingReadsAsExpense() throws {
        let late = try #require(store.addPlannedItem(.init(title: "Spät", direction: .saving, amountCents: -500,
                                                           dayKey: "2027-03-01")))
        let early = try #require(store.addPlannedItem(.init(title: "Früh", direction: .income, amountCents: 700,
                                                            dayKey: "2026-12-01")))
        #expect(store.plannedItems().map(\.title) == ["Früh", "Spät"])
        #expect(late.direction == .expense && late.amountCents == 500 && early.direction == .income)
        store.setIncluded(early.id, false)
        #expect(!early.isIncluded)
        #expect(store.update(plannedItem: late.id, FinancePlannedItemDraft(title: "Neu", direction: .expense, amountCents: 1,
                                                                           dayKey: "2026-11-30", isIncluded: false)))
        #expect(store.plannedItems().map(\.title) == ["Neu", "Früh"])
        store.deletePlannedItem(early.id)
        #expect(store.plannedItems().map(\.title) == ["Neu"])
    }

    // MARK: Goals

    @Test func deleteGoal_detachesItems() throws {
        let goal = store.addGoal(FinanceGoalDraft(title: "Auto", targetCents: 500_000, targetDayKey: "2028-01-01", savedCents: -3))
        #expect(goal.savedCents == 0)
        let rate = store.addRecurring(FinanceRecurringDraft(title: "Rate", direction: .saving, amountCents: 20_000, goalID: goal.id))
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let goalID = goal.id
        let deletion = try #require(store.goalDeletion(goalID))
        #expect(deletion.paymentIDs == [rate.id])
        #expect(store.deleteGoal(deletion, undo: undo))
        #expect(store.goals().isEmpty)
        #expect(rate.goalID == nil && rate.amountCents == 20_000 && store.recurring().count == 1)
        undo.perform()
        #expect(store.goals().first?.id == goalID)
        #expect(rate.goalID == goalID)
    }

    @Test func goalDeletionRejectsChangedLinksEvenWithTheSameCount() throws {
        let id = store.addGoal(FinanceGoalDraft(title: "Travel")).id
        let first = store.addRecurring(FinanceRecurringDraft(title: "First", direction: .saving, goalID: id))
        let deletion = try #require(store.goalDeletion(id))
        #expect(store.update(recurring: first.id, FinanceRecurringDraft(title: "First", direction: .saving)))
        let second = store.addRecurring(FinanceRecurringDraft(title: "Second", direction: .saving, goalID: id))
        let revision = store.revision
        #expect(!store.deleteGoal(deletion))
        #expect(store.revision == revision)
        #expect(store.goals().first?.id == id && second.goalID == id)
    }

    @Test func goalDeletionFailureKeepsGoalAndAllLinksWithoutUndo() throws {
        let id = store.addGoal(FinanceGoalDraft(title: "Travel")).id
        let payment = store.addRecurring(FinanceRecurringDraft(title: "Rent", direction: .saving, goalID: id))
        let paused = store.addRecurring(FinanceRecurringDraft(title: "Extra", direction: .saving, goalID: id))
        store.setPaused(paused.id, true)
        let failing = FinanceStore(context: container.mainContext, saveRecurringChange: { _ in
            throw CocoaError(.fileWriteUnknown)
        })
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let deletion = try #require(failing.goalDeletion(id))
        #expect(deletion.paymentIDs == [payment.id, paused.id])
        #expect(!failing.deleteGoal(deletion, undo: undo))
        #expect(undo.notice == nil && failing.revision == 0)
        #expect(!failing.context.hasChanges)
        #expect(failing.goalDeletion(id) == deletion)
        let reader = ModelContext(container)
        #expect(try reader.fetch(FetchDescriptor<FinanceGoalRecord>()).map(\.id) == [id])
        let persisted = try reader.fetch(FetchDescriptor<FinanceRecurringRecord>())
        #expect(persisted.count == 2 && persisted.allSatisfy { $0.goalID == id })
        payment.title = "Pending edit"
        #expect(!store.deleteGoal(deletion, undo: undo))
        #expect(store.context.hasChanges && payment.title == "Pending edit" && payment.goalID == id)
    }

    @Test func goalUndoRetriesAndOnlyRestoresStillAvailableSavingsPayments() throws {
        let id = store.addGoal(FinanceGoalDraft(title: "Travel", targetCents: 500, savedCents: 10)).id
        let other = store.addGoal(FinanceGoalDraft(title: "Car")).id
        let payments = (1...4).map { number in
            store.addRecurring(FinanceRecurringDraft(title: "Rate \(number)", direction: .saving, amountCents: 50, goalID: id))
        }
        store.setPaused(payments[0].id, true)
        var attempt = 0
        let goals = FinanceStore(context: container.mainContext, saveRecurringChange: { context in
            attempt += 1
            if attempt == 2 { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let deletion = try #require(goals.goalDeletion(id))
        #expect(goals.deleteGoal(deletion, undo: undo))
        #expect(goals.recurring().count == 4 && payments.allSatisfy { $0.goalID == nil })
        undo.perform()
        #expect(undo.notice?.actionTitle.key == "Erneut versuchen")
        #expect(goals.revision == 1 && goals.goalDeletion(id) == nil)
        #expect(payments.allSatisfy { $0.goalID == nil })
        #expect(store.update(recurring: payments[1].id, FinanceRecurringDraft(title: "Moved", direction: .saving, goalID: other)))
        #expect(store.update(recurring: payments[2].id, FinanceRecurringDraft(title: "Expense", direction: .expense)))
        #expect(store.deleteRecurring(payments[3].id) != nil)
        let newPayment = store.addRecurring(FinanceRecurringDraft(title: "New", direction: .saving))
        undo.perform()
        #expect(undo.notice == nil && goals.revision == 2)
        let restored = try #require(goals.goalDeletion(id))
        #expect(restored.draft == deletion.draft && restored.paymentIDs == [payments[0].id])
        #expect(payments[0].isPaused && payments[0].amountCents == 50)
        #expect(payments[1].goalID == other && payments[2].goalID == nil)
        #expect(newPayment.goalID == nil && goals.recurring().count == 4)
    }

    @Test func goals_areSortedByTargetDay() {
        store.addGoal(FinanceGoalDraft(title: "Später", targetCents: 1, targetDayKey: "2029-01-01"))
        let sooner = store.addGoal(FinanceGoalDraft(title: "Früher", targetCents: 1, targetDayKey: "2027-01-01"))
        #expect(store.goals().map(\.title) == ["Früher", "Später"])
        #expect(store.update(goal: sooner.id, FinanceGoalDraft(title: " Neu ", targetCents: 9, targetDayKey: "2030-01-01", savedCents: 4)))
        #expect(sooner.title == "Neu" && sooner.targetCents == 9 && sooner.savedCents == 4)
        #expect(store.goals().map(\.title) == ["Später", "Neu"])
    }

    // MARK: Calculations

    @Test func calculation_storesParametersAndVersion() throws {
        let payload = Data("{\"principal\":1000}".utf8)
        let record = store.saveCalculation(kind: .loan, title: " Auto ", parameters: payload)
        #expect(record.kind == .loan && record.title == "Auto" && record.parameters == payload && record.parametersVersion == 1)
        let versioned = store.saveCalculation(kind: .investment, title: "Depot", parameters: payload, version: 3)
        #expect(versioned.parametersVersion == 3)
        store.renameCalculation(record.id, title: " Neu ")
        #expect(record.title == "Neu")
        #expect(store.calculations().count == 2)
        store.deleteCalculation(record.id)
        #expect(store.calculations().map(\.id) == [versioned.id])
    }

    @Test func updateCalculation_updatesInPlaceAndBumpsRevision() throws {
        let initial = Data("{\"years\":10}".utf8)
        let updated = Data("{\"years\":20}".utf8)
        let record = store.saveCalculation(kind: .savingsPlan, title: "Sparplan", parameters: initial, version: 1)
        let revisionBefore = store.revision

        let ok = store.updateCalculation(record.id, title: " Sparplan neu ", parameters: updated, version: 2)

        #expect(ok)
        #expect(store.revision > revisionBefore)
        #expect(store.calculations().count == 1)
        let stored = try #require(store.calculations().first)
        #expect(stored.id == record.id)
        #expect(stored.kind == .savingsPlan)
        #expect(stored.title == "Sparplan neu")
        #expect(stored.parameters == updated)
        #expect(stored.parametersVersion == 2)
    }

    @Test func updateCalculation_rejectsEmptyTitleAndUnknownID() throws {
        let initial = Data("{\"years\":10}".utf8)
        let replacement = Data("{\"years\":30}".utf8)
        let record = store.saveCalculation(kind: .savingsPlan, title: "Sparplan", parameters: initial, version: 1)
        let revisionBefore = store.revision

        #expect(!store.updateCalculation(record.id, title: "", parameters: replacement, version: 2))
        #expect(!store.updateCalculation(record.id, title: "   \n ", parameters: replacement, version: 2))
        #expect(!store.updateCalculation(UUID(), title: "Andere", parameters: replacement, version: 2))

        #expect(store.revision == revisionBefore)
        #expect(store.calculations().count == 1)
        let stored = try #require(store.calculations().first)
        #expect(stored.title == "Sparplan")
        #expect(stored.parameters == initial)
        #expect(stored.parametersVersion == 1)
    }

    // MARK: Task references

    @Test func cancelTaskKey_roundTripsAndFindsTheItem() {
        let item = store.addRecurring(FinanceRecurringDraft(title: "Abo", direction: .expense, amountCents: 999))
        #expect(store.recurring(forCancelTaskKey: "local:1") == nil)
        store.setCancelTaskKey("local:1", for: item.id)
        #expect(item.cancelTaskKey == "local:1")
        #expect(store.recurring(forCancelTaskKey: "local:1")?.id == item.id)
        store.setCancelTaskKey(nil, for: item.id)
        #expect(store.recurring(forCancelTaskKey: "local:1") == nil)
    }

    // MARK: Everything

    @Test func deleteAll_leavesNothing_andResetsAmounts_butKeepsSwitches() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        let account = try addAccount()
        store.setBalance(accountID: account.id, day: today, cents: 100)
        let goal = store.addGoal(FinanceGoalDraft(title: "Z", targetCents: 1, targetDayKey: "2027-01-01"))
        store.addRecurring(FinanceRecurringDraft(title: "R", direction: .income, amountCents: 1, goalID: goal.id))
        store.addPlannedItem(FinancePlannedItemDraft(title: "P", dayKey: "2027-01-01"))
        store.saveCalculation(kind: .savingsPlan, title: "S", parameters: Data())
        settings.financeEnabled = true
        settings.financeIntroShown = true
        settings.financeEncryptionPromptShown = true
        settings.financeLockEnabled = false
        settings.financeInBackup = false
        settings.financeCancelTaskOffered = false
        settings.financeBalanceTaskOffered = false
        settings.financeVariableSpendingCents = 40_000
        settings.financeVariableMarginPercent = 25
        settings.financeBufferCents = 50_000
        settings.financeTaxRateMilliPercent = 1
        settings.financeTaxAllowanceCents = 2
        settings.financeTaxPartialExemptionPercent = 0
        settings.financeTaxValuesDayKey = "2026-11-01"
        settings.financeBalanceTaskKey = "local:9"

        store.deleteAll()

        #expect(!store.hasData)
        #expect(store.accounts(includingArchived: true).isEmpty && store.recurring().isEmpty && store.plannedItems().isEmpty)
        #expect(store.goals().isEmpty && store.calculations().isEmpty && store.balances(of: account.id).isEmpty)
        #expect(settings.financeVariableSpendingCents == 0 && settings.financeVariableMarginPercent == 15 && settings.financeBufferCents == 0)
        #expect(settings.financeTaxRateMilliPercent == 26_375 && settings.financeTaxAllowanceCents == 100_000)
        #expect(settings.financeTaxPartialExemptionPercent == 30 && settings.financeTaxValuesDayKey == "" && settings.financeBalanceTaskKey == "")
        // The switches stay.
        #expect(settings.financeEnabled && settings.financeIntroShown && settings.financeEncryptionPromptShown)
        #expect(!settings.financeLockEnabled && !settings.financeInBackup)
        #expect(!settings.financeCancelTaskOffered && !settings.financeBalanceTaskOffered)
    }

    @Test func hasData() throws {
        #expect(!store.hasData)
        let account = try addAccount()
        #expect(store.hasData)
        store.deleteAccount(account.id)
        #expect(!store.hasData)
        store.saveCalculation(kind: .loan, title: "", parameters: Data())
        #expect(store.hasData)
    }

    @Test func revision_increasesOnEveryChange() throws {
        var last = store.revision
        func expectBump(_ label: String) {
            #expect(store.revision > last, "\(label)")
            last = store.revision
        }
        let account = try addAccount(); expectBump("addAccount")
        store.updateAccount(account.id, name: "X", kind: .cash, countsAsLiquid: true, note: ""); expectBump("updateAccount")
        let balance = try #require(store.setBalance(accountID: account.id, day: today, cents: 1)); expectBump("setBalance")
        store.recordBalances(day: today, values: [account.id: 2]); expectBump("recordBalances")
        store.deleteBalance(balance.id); expectBump("deleteBalance")
        let item = store.addRecurring(FinanceRecurringDraft(title: "R")); expectBump("addRecurring")
        store.setPaused(item.id, true); expectBump("setPaused")
        let planned = try #require(store.addPlannedItem(FinancePlannedItemDraft(title: "P"))); expectBump("addPlannedItem")
        store.setIncluded(planned.id, false); expectBump("setIncluded")
        let goal = store.addGoal(FinanceGoalDraft(title: "G")); expectBump("addGoal")
        let deletion = try #require(store.goalDeletion(goal.id))
        #expect(store.deleteGoal(deletion))
        expectBump("deleteGoal")
        store.setCancelTaskKey("k", for: item.id); expectBump("setCancelTaskKey")
        store.noteExternalChange(); expectBump("noteExternalChange")
        store.archive(account.id); expectBump("archive")
        store.deleteAll(); expectBump("deleteAll")
    }
}
