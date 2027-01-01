import Foundation
import Observation
import SwiftData
import TagwerkCore

/// The values of a recurring item as a view edits them. The store applies the rules (positive amount, interval 1...24).
struct FinanceRecurringDraft: Equatable {
    var title = ""
    var direction: FinanceItemDirection = .expense
    var amountCents = 0
    var intervalMonths = 1
    var anchorDayKey = ""
    var endDayKey: String?
    var adjustBasisPointsPerYear: Int?
    var category: FinanceCategory = .other
    var cancelByDayKey: String?
    var goalID: UUID?
    var note = ""
}

/// The values of a one-off planned item as a view edits them.
struct FinancePlannedItemDraft: Equatable {
    var title = ""
    var direction: FinanceItemDirection = .expense
    var amountCents = 0
    var dayKey = ""
    var isIncluded = true
    var note = ""
}

/// The values of a savings goal as a view edits them.
struct FinanceGoalDraft: Equatable {
    var title = ""
    var targetCents = 0
    var targetDayKey = ""
    var savedCents = 0
    var accountID: UUID?
}

/// The finance data on this device: accounts, balances, recurring and planned items, goals and stored calculations. The only place
/// that writes the six finance models (`FinanceRecords.swift`); views and models read through it and never change a record
/// themselves. Nothing here leaves the device except in an encrypted backup.
@MainActor
@Observable
final class FinanceStore {
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored let now: () -> Date
    @ObservationIgnored let calendar: Calendar
    @ObservationIgnored private let saveHistoryChange: (ModelContext) throws -> Void
    @ObservationIgnored private let saveRecurringChange: (ModelContext) throws -> Void
    @ObservationIgnored private let savePlannedChange: (ModelContext) throws -> Void
    @ObservationIgnored private var savingPlannedItem = false
    @ObservationIgnored private let saveBalanceCorrection: (ModelContext) throws -> Void
    /// Bumped by every write (and by `noteExternalChange()`); views read it to follow changes.
    private(set) var revision = 0

    init(context: ModelContext, now: @escaping () -> Date = Date.init, calendar: Calendar = .tagwerk,
         saveBalanceCorrection: @escaping (ModelContext) throws -> Void = { try $0.save() },
         saveHistoryChange: @escaping (ModelContext) throws -> Void = { try $0.save() },
         savePlannedChange: @escaping (ModelContext) throws -> Void = { try $0.save() },
         saveRecurringChange: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.saveHistoryChange = saveHistoryChange
        self.saveBalanceCorrection = saveBalanceCorrection
        self.savePlannedChange = savePlannedChange
        self.saveRecurringChange = saveRecurringChange
        self.context = context
        self.now = now
        self.calendar = calendar
    }

    /// The calendar day of the store's clock.
    var today: PlanDay { PlanDay(date: now(), calendar: calendar) }

    // MARK: Accounts

    /// By `sortIndex`, then by the time they were created.
    func accounts(includingArchived: Bool = false) -> [FinanceAccountRecord] {
        _ = revision
        let all = (try? context.fetch(FetchDescriptor<FinanceAccountRecord>())) ?? []
        return all.filter { includingArchived || !$0.isArchived }.sorted {
            ($0.sortIndex, $0.createdAt, $0.id.uuidString) < ($1.sortIndex, $1.createdAt, $1.id.uuidString)
        }
    }

    func account(_ id: UUID) -> FinanceAccountRecord? {
        _ = revision
        return accountRecord(id)
    }

    /// Adds an account at the end of the list and saves its optional first balance with it.
    /// Returns `nil` for an empty name or if the balance day is invalid or after today.
    @discardableResult
    func addAccount(name: String, kind: FinanceAccountKind, countsAsLiquid: Bool? = nil, note: String = "",
                    firstBalance: (cents: Int, day: PlanDay?)? = nil) -> FinanceAccountRecord? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let createdAt = now()
        let balanceDayKey: String?
        if let firstBalance {
            let today = PlanDay(date: createdAt, calendar: calendar)
            let day = firstBalance.day ?? today
            guard day <= today, PlanDay(date: day.startDate(in: calendar), calendar: calendar) == day else { return nil }
            balanceDayKey = NoteDayKey.string(day)
        } else {
            balanceDayKey = nil
        }
        let all = (try? context.fetch(FetchDescriptor<FinanceAccountRecord>())) ?? []
        let record = FinanceAccountRecord(name: trimmed, kind: kind, createdAt: createdAt)
        record.countsAsLiquid = countsAsLiquid ?? kind.countsAsLiquidByDefault
        record.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        record.sortIndex = (all.map(\.sortIndex).max() ?? -1) + 1
        context.insert(record)
        if let firstBalance, let balanceDayKey {
            context.insert(FinanceBalanceRecord(accountID: record.id, dayKey: balanceDayKey, amountCents: firstBalance.cents,
                                                createdAt: createdAt))
        }
        save()
        return record
    }

    /// `false` when the account does not exist or the name is empty after trimming.
    @discardableResult
    func updateAccount(_ id: UUID, name: String, kind: FinanceAccountKind, countsAsLiquid: Bool, note: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let record = accountRecord(id), !trimmed.isEmpty else { return false }
        record.name = trimmed
        record.kind = kind
        record.countsAsLiquid = countsAsLiquid
        record.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
        return true
    }

    /// An archived account leaves the lists and the sums; its history stays.
    func archive(_ id: UUID, _ archived: Bool = true) {
        guard let record = accountRecord(id) else { return }
        record.isArchived = archived
        save()
    }

    func goals(linkedTo accountID: UUID) -> [FinanceGoalRecord] {
        _ = revision
        return goalRecords().filter { $0.accountID == accountID }
    }

    /// Removes the account and its balances; a goal that read the account keeps its typed amount.
    func deleteAccount(_ id: UUID, undo: UndoCenter? = nil) {
        guard let record = accountRecord(id) else { return }
        let copy = FinanceAccountRecord(name: record.name, kind: record.kind, createdAt: record.createdAt)
        copy.id = id
        copy.countsAsLiquid = record.countsAsLiquid
        copy.isArchived = record.isArchived
        copy.sortIndex = record.sortIndex
        copy.note = record.note
        let balances = balanceRecords(of: id).map { balance in
            let snapshot = FinanceBalanceRecord(accountID: id, dayKey: balance.dayKey, amountCents: balance.amountCents,
                                                createdAt: balance.createdAt)
            snapshot.id = balance.id
            context.delete(balance)
            return snapshot
        }
        let linkedGoals = goals(linkedTo: id)
        let linked = Set(linkedGoals.map(\.id))
        for goal in linkedGoals { goal.accountID = nil }
        context.delete(record)
        save()
        undo?.showDeletion(copy.name) { [self] in
            guard accountRecord(id) == nil else { return }
            context.insert(copy)
            for balance in balances { context.insert(balance) }
            for goal in goalRecords() where linked.contains(goal.id) && goal.accountID == nil { goal.accountID = id }
            save()
        }
    }

    // MARK: Balances

    /// Newest day first.
    func balances(of accountID: UUID) -> [FinanceBalanceRecord] {
        _ = revision
        return balanceRecords(of: accountID).sorted { ($0.dayKey, $0.createdAt) > ($1.dayKey, $1.createdAt) }
    }

    func balance(_ id: UUID, accountID: UUID, dayKey: String) -> FinanceBalanceRecord? {
        _ = revision
        let descriptor = FetchDescriptor<FinanceBalanceRecord>(predicate: #Predicate {
            $0.id == id && $0.accountID == accountID && $0.dayKey == dayKey
        })
        return try? context.fetch(descriptor).first
    }

    func latestBalance(of accountID: UUID) -> FinanceBalanceRecord? {
        balances(of: accountID).first
    }

    /// Same ordering as balances(of:), with a single scan for the whole overview.
    func latestBalances() -> [UUID: FinanceBalanceRecord] {
        _ = revision
        let records = (try? context.fetch(FetchDescriptor<FinanceBalanceRecord>())) ?? []
        var result: [UUID: FinanceBalanceRecord] = [:]
        for record in records {
            if let previous = result[record.accountID],
               (previous.dayKey, previous.createdAt) >= (record.dayKey, record.createdAt) { continue }
            result[record.accountID] = record
        }
        return result
    }

    /// A separate reader sees corrections made outside the editor's context.
    func storedBalanceAmount(id: UUID, accountID: UUID, dayKey: String) throws -> Int? {
        let reader = ModelContext(context.container)
        let descriptor = FetchDescriptor<FinanceBalanceRecord>(predicate: #Predicate {
            $0.id == id && $0.accountID == accountID && $0.dayKey == dayKey
        })
        return try reader.fetch(descriptor).first?.amountCents
    }

    /// Compare the original amount immediately before changing the selected history entry.
    func correctBalance(id: UUID, accountID: UUID, day: PlanDay, expectedCents: Int, cents: Int) -> Bool {
        guard day <= today, accountRecord(accountID) != nil,
              let record = balance(id, accountID: accountID, dayKey: NoteDayKey.string(day)),
              record.amountCents == expectedCents,
              (try? storedBalanceAmount(id: id, accountID: accountID, dayKey: record.dayKey)) == expectedCents
        else { return false }
        guard cents != expectedCents else { return true }

        record.amountCents = cents
        do {
            try saveBalanceCorrection(context)
            revision += 1
            return true
        } catch {
            // The context is shared. Preserve unrelated edits when restoring this amount.
            record.amountCents = expectedCents
            return false
        }
    }

    /// Writes the balance of an account on a day, replacing an existing balance of that day.
    @discardableResult
    func setBalance(accountID: UUID, day: PlanDay, cents: Int) -> FinanceBalanceRecord? {
        guard accountRecord(accountID) != nil, day <= today else { return nil }
        let dayKey = NoteDayKey.string(day)
        let record = writeBalance(accountID: accountID, dayKey: dayKey, cents: cents)
        save()
        return record
    }

    struct DeletedBalance {
        let id: UUID
        let accountID: UUID
        let dayKey: String
        let cents: Int
        let createdAt: Date
    }

    enum BalanceRestoreResult: Equatable {
        case restored, dayOccupied, accountMissing, failed
    }

    @discardableResult
    func deleteBalance(_ id: UUID) -> DeletedBalance? {
        let matches = FetchDescriptor<FinanceBalanceRecord>(predicate: #Predicate { $0.id == id })
        guard let record = try? context.fetch(matches).first, NoteDayKey.day(record.dayKey) != nil else { return nil }
        let snapshot = DeletedBalance(id: id, accountID: record.accountID, dayKey: record.dayKey,
                                      cents: record.amountCents, createdAt: record.createdAt)
        guard commitHistoryChange({ context.delete(record) }) else { return nil }
        return snapshot
    }

    func restoreBalance(_ snapshot: DeletedBalance) -> BalanceRestoreResult {
        let accountID = snapshot.accountID
        let dayKey = snapshot.dayKey
        let id = snapshot.id
        guard let day = NoteDayKey.day(dayKey), day <= today else { return .failed }
        do {
            let accounts = FetchDescriptor<FinanceAccountRecord>(predicate: #Predicate { $0.id == accountID })
            guard try !context.fetch(accounts).isEmpty else { return .accountMissing }
            let conflicts = FetchDescriptor<FinanceBalanceRecord>(predicate: #Predicate {
                $0.id == id || ($0.accountID == accountID && $0.dayKey == dayKey)
            })
            guard try context.fetch(conflicts).isEmpty else { return .dayOccupied }
            let record = FinanceBalanceRecord(accountID: accountID, dayKey: dayKey, amountCents: snapshot.cents,
                                              createdAt: snapshot.createdAt)
            record.id = id
            return commitHistoryChange { context.insert(record) } ? .restored : .failed
        } catch {
            return .failed
        }
    }

    private func commitHistoryChange(_ change: () -> Void) -> Bool {
        // Never roll back edits from another feature in the shared context.
        guard !context.hasChanges else { return false }
        change()
        do {
            try saveHistoryChange(context)
            revision += 1
            return true
        } catch {
            context.rollback()
            return false
        }
    }

    /// Fetches the sources for both previews in one pass. The carried balance includes the selected day.
    func balanceSources(on day: PlanDay) -> (latest: [UUID: FinanceBalanceRecord], carried: [UUID: FinanceBalanceRecord]) {
        _ = revision
        let dayKey = NoteDayKey.string(day)
        let records = (try? context.fetch(FetchDescriptor<FinanceBalanceRecord>())) ?? []
        var latest: [UUID: FinanceBalanceRecord] = [:]
        var carried: [UUID: FinanceBalanceRecord] = [:]

        func isNewer(_ record: FinanceBalanceRecord, than previous: FinanceBalanceRecord?) -> Bool {
            guard let previous else { return true }
            return (record.dayKey, record.createdAt) > (previous.dayKey, previous.createdAt)
        }

        for record in records {
            let id = record.accountID
            if isNewer(record, than: latest[id]) { latest[id] = record }
            if record.dayKey <= dayKey, isNewer(record, than: carried[id]) { carried[id] = record }
        }
        return (latest, carried)
    }

    /// Writes one balance for every account that is not archived (the sheet "Stände eintragen"). An empty value takes over the
    /// newest balance up to that day; an account that has none yet gets no balance. Nothing is written when the day lies after
    /// today.
    @discardableResult
    func recordBalances(day: PlanDay, values: [UUID: Int?]) -> [FinanceBalanceRecord] {
        guard day <= today else { return [] }
        let dayKey = NoteDayKey.string(day)
        let activeAccounts = accounts()
        let hasEmptyFields = activeAccounts.contains { (values[$0.id] ?? nil) == nil }
        let carried = hasEmptyFields ? balanceSources(on: day).carried : [:]
        var written: [FinanceBalanceRecord] = []
        for account in activeAccounts {
            let typed = values[account.id] ?? nil
            guard let cents = typed ?? carried[account.id]?.amountCents else { continue }
            written.append(writeBalance(accountID: account.id, dayKey: dayKey, cents: cents))
        }
        if !written.isEmpty { save() }
        return written
    }

    // MARK: Recurring items

    /// Exclusion only. Project the linkage column without reading amounts, titles or notes.
    func cancellationTaskKeysToExclude() throws -> Set<String> {
        var descriptor = FetchDescriptor<FinanceRecurringRecord>(predicate: #Predicate { $0.cancelTaskKey != nil })
        descriptor.propertiesToFetch = [\.cancelTaskKey]
        return Set(try context.fetch(descriptor).compactMap(\.cancelTaskKey))
    }

    /// Oldest first.
    func recurring() -> [FinanceRecurringRecord] {
        _ = revision
        return recurringRecords().sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    @discardableResult
    func addRecurring(_ draft: FinanceRecurringDraft) -> FinanceRecurringRecord {
        let record = FinanceRecurringRecord(title: "", direction: draft.direction, amountCents: 0, createdAt: now())
        apply(draft, to: record)
        context.insert(record)
        save()
        return record
    }

    @discardableResult
    func update(recurring id: UUID, _ draft: FinanceRecurringDraft) -> Bool {
        guard let record = recurringRecord(id) else { return false }
        apply(draft, to: record)
        save()
        return true
    }

    struct DeletedRecurring {
        let id: UUID
        let draft: FinanceRecurringDraft
        let createdAt: Date
        let isPaused: Bool
        let cancelTaskKey: String?
    }

    @discardableResult
    func deleteRecurring(_ id: UUID) -> DeletedRecurring? {
        guard let record = recurringRecord(id) else { return nil }
        let snapshot = DeletedRecurring(id: id, draft: record.editDraft, createdAt: record.createdAt,
                                        isPaused: record.isPaused, cancelTaskKey: record.cancelTaskKey)
        guard commitRecurringChange({ context.delete(record) }) else { return nil }
        return snapshot
    }

    func restoreRecurring(_ snapshot: DeletedRecurring) -> Bool {
        guard !context.hasChanges else { return false }
        let id = snapshot.id
        do {
            // A failed lookup must never be treated as permission to insert another copy.
            let matches = FetchDescriptor<FinanceRecurringRecord>(predicate: #Predicate { $0.id == id })
            if try context.fetch(matches).first != nil { return true }
            let record = FinanceRecurringRecord(title: "", direction: snapshot.draft.direction,
                                                amountCents: 0, createdAt: snapshot.createdAt)
            apply(snapshot.draft, to: record)
            if let goalID = record.goalID {
                let goals = FetchDescriptor<FinanceGoalRecord>(predicate: #Predicate { $0.id == goalID })
                if try context.fetch(goals).isEmpty { record.goalID = nil }
            }
            record.id = id
            record.isPaused = snapshot.isPaused
            record.cancelTaskKey = snapshot.cancelTaskKey
            return commitRecurringChange { context.insert(record) }
        } catch {
            return false
        }
    }

    private func commitRecurringChange(_ change: () -> Void) -> Bool {
        // This synchronous operation may roll back only if it started with a clean shared context.
        guard !context.hasChanges else { return false }
        change()
        do {
            try saveRecurringChange(context)
            revision += 1
            return true
        } catch {
            context.rollback()
            return false
        }
    }

    func setPaused(_ id: UUID, _ paused: Bool) {
        guard let record = recurringRecord(id) else { return }
        record.isPaused = paused
        save()
    }

    // MARK: Planned items

    /// By day, then oldest first.
    func plannedItems() -> [FinancePlannedItemRecord] {
        _ = revision
        return plannedRecords().sorted { ($0.dayKey, $0.createdAt, $0.id.uuidString) < ($1.dayKey, $1.createdAt, $1.id.uuidString) }
    }

    @discardableResult
    func addPlannedItem(_ draft: FinancePlannedItemDraft) -> FinancePlannedItemRecord? {
        let record = FinancePlannedItemRecord(title: "", direction: .expense, amountCents: 0, dayKey: "", createdAt: now())
        apply(draft, to: record)
        return commitPlannedChange({ context.insert(record) }) ? record : nil
    }

    @discardableResult
    func update(plannedItem id: UUID, _ draft: FinancePlannedItemDraft) -> Bool {
        guard let record = plannedRecord(id) else { return false }
        return commitPlannedChange { apply(draft, to: record) }
    }

    private func commitPlannedChange(_ change: () -> Void) -> Bool {
        // Saving and rolling back both affect the entire shared context.
        guard !savingPlannedItem, !context.hasChanges else { return false }
        savingPlannedItem = true
        defer { savingPlannedItem = false }
        change()
        do {
            try savePlannedChange(context)
            revision += 1
            return true
        } catch {
            context.rollback()
            return false
        }
    }

    func deletePlannedItem(_ id: UUID, undo: UndoCenter? = nil) {
        guard let record = plannedRecord(id) else { return }
        let copy = FinancePlannedItemRecord(title: record.title, direction: record.direction, amountCents: record.amountCents,
                                            dayKey: record.dayKey, createdAt: record.createdAt)
        copy.note = record.note
        copy.isIncluded = record.isIncluded
        copy.id = id
        context.delete(record)
        save()
        undo?.showDeletion(copy.title) { [self] in
            guard plannedRecord(id) == nil else { return }
            context.insert(copy)
            save()
        }
    }

    func setIncluded(_ id: UUID, _ included: Bool) {
        guard let record = plannedRecord(id) else { return }
        record.isIncluded = included
        save()
    }

    // MARK: Goals

    /// By target day, then oldest first.
    func goals() -> [FinanceGoalRecord] {
        _ = revision
        return goalRecords().sorted { ($0.targetDayKey, $0.createdAt, $0.id.uuidString) < ($1.targetDayKey, $1.createdAt, $1.id.uuidString) }
    }

    @discardableResult
    func addGoal(_ draft: FinanceGoalDraft) -> FinanceGoalRecord {
        let record = FinanceGoalRecord(title: "", targetCents: 0, targetDayKey: "", createdAt: now())
        apply(draft, to: record)
        context.insert(record)
        save()
        return record
    }

    @discardableResult
    func update(goal id: UUID, _ draft: FinanceGoalDraft) -> Bool {
        guard let record = goalRecords().first(where: { $0.id == id }) else { return false }
        apply(draft, to: record)
        save()
        return true
    }

    struct GoalDeletion: Equatable {
        let id: UUID
        let draft: FinanceGoalDraft
        let createdAt: Date
        let paymentIDs: Set<UUID>
    }

    private func goalDeletionTargets(_ id: UUID) throws -> (FinanceGoalRecord, [FinanceRecurringRecord])? {
        let goals = FetchDescriptor<FinanceGoalRecord>(predicate: #Predicate { $0.id == id })
        guard let goal = try context.fetch(goals).first else { return nil }
        let payments = try context.fetch(FetchDescriptor<FinanceRecurringRecord>()).filter { $0.goalID == id }
        return (goal, payments)
    }

    func goalDeletion(_ id: UUID) -> GoalDeletion? {
        guard let (goal, payments) = try? goalDeletionTargets(id) else { return nil }
        return GoalDeletion(id: id, draft: goal.editDraft, createdAt: goal.createdAt, paymentIDs: Set(payments.map(\.id)))
    }

    /// Reject a stale confirmation even when the number of linked payments stayed the same.
    func deleteGoal(_ deletion: GoalDeletion, undo: UndoCenter? = nil) -> Bool {
        guard let (goal, payments) = try? goalDeletionTargets(deletion.id),
              goal.editDraft == deletion.draft, goal.createdAt == deletion.createdAt,
              Set(payments.map(\.id)) == deletion.paymentIDs else { return false }
        guard commitRecurringChange({
            for payment in payments { payment.goalID = nil }
            context.delete(goal)
        }) else { return false }
        undo?.showDeletion(deletion.draft.title) { [self, weak undo] in
            if let undo { restoreGoal(deletion, undo: undo) }
        }
        return true
    }

    private func restoreGoalIfAbsent(_ deletion: GoalDeletion) throws -> Bool {
        let id = deletion.id
        let goals = FetchDescriptor<FinanceGoalRecord>(predicate: #Predicate { $0.id == id })
        guard try context.fetch(goals).isEmpty else { return true }
        var draft = deletion.draft
        if let accountID = draft.accountID {
            let accounts = FetchDescriptor<FinanceAccountRecord>(predicate: #Predicate { $0.id == accountID })
            if try context.fetch(accounts).isEmpty { draft.accountID = nil }
        }
        let payments = try context.fetch(FetchDescriptor<FinanceRecurringRecord>()).filter {
            deletion.paymentIDs.contains($0.id) && $0.goalID == nil && $0.direction == .saving
        }
        let goal = FinanceGoalRecord(title: draft.title, targetCents: draft.targetCents,
                                     targetDayKey: draft.targetDayKey, createdAt: deletion.createdAt)
        goal.id = id
        goal.savedCents = draft.savedCents
        goal.accountID = draft.accountID
        return commitRecurringChange {
            context.insert(goal)
            for payment in payments { payment.goalID = id }
        }
    }

    private func restoreGoal(_ deletion: GoalDeletion, undo: UndoCenter) {
        guard (try? restoreGoalIfAbsent(deletion)) != true else { return }
        var notice = UndoCenter.Notice(title: deletion.draft.title) { [self, weak undo] in
            if let undo { restoreGoal(deletion, undo: undo) }
        }
        notice.caption = "Speichern fehlgeschlagen"
        notice.symbol = "exclamationmark.triangle"
        notice.actionTitle = "Erneut versuchen"
        notice.actionSymbol = "arrow.clockwise"
        notice.actionHint = "Gelöschten Eintrag wiederherstellen"
        undo.show(notice)
    }

    // MARK: Calculations

    /// The overview needs the count without loading the saved calculator inputs.
    var calculationCount: Int {
        _ = revision
        return (try? context.fetchCount(FetchDescriptor<FinanceCalculationRecord>())) ?? 0
    }

    /// Newest first.
    func calculations() -> [FinanceCalculationRecord] {
        _ = revision
        return calculationRecords().sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
    }

    /// Stores the inputs of a calculation (JSON of the `Codable` input) with the version of their format.
    @discardableResult
    func saveCalculation(kind: FinanceCalculationKind, title: String, parameters: Data, version: Int = 1) -> FinanceCalculationRecord {
        let record = FinanceCalculationRecord(kind: kind, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                              parameters: parameters, createdAt: now())
        record.parametersVersion = version
        context.insert(record)
        save()
        return record
    }

    /// Updates an existing calculation in place; returns `false` when the trimmed title is empty or the record no longer exists.
    @discardableResult
    func updateCalculation(_ id: UUID, title: String, parameters: Data, version: Int = 1) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let record = calculationRecords().first(where: { $0.id == id }) else { return false }
        record.title = trimmed
        record.parameters = parameters
        record.parametersVersion = version
        save()
        return true
    }

    func renameCalculation(_ id: UUID, title: String) {
        guard let record = calculationRecords().first(where: { $0.id == id }) else { return }
        record.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
    }

    func deleteCalculation(_ id: UUID, undo: UndoCenter? = nil) {
        guard let record = calculationRecords().first(where: { $0.id == id }) else { return }
        let copy = FinanceCalculationRecord(kind: record.kind, title: record.title, parameters: record.parameters,
                                            createdAt: record.createdAt)
        copy.parametersVersion = record.parametersVersion
        copy.id = id
        context.delete(record)
        save()
        undo?.showDeletion(copy.title) { [self] in
            guard !calculationRecords().contains(where: { $0.id == id }) else { return }
            context.insert(copy)
            save()
        }
    }

    // MARK: Task references

    /// Remembers the task created for the cancellation of a recurring item (`nil` forgets it).
    func setCancelTaskKey(_ key: String?, for id: UUID) {
        guard let record = recurringRecord(id) else { return }
        record.cancelTaskKey = key
        save()
    }

    func recurring(forCancelTaskKey key: String) -> FinanceRecurringRecord? {
        _ = revision
        return recurringRecords().first { $0.cancelTaskKey == key }
    }

    // MARK: Everything

    /// Any record of the six models exists.
    var hasData: Bool {
        _ = revision
        return !((try? context.fetch(FetchDescriptor<FinanceAccountRecord>())) ?? []).isEmpty
            || !((try? context.fetch(FetchDescriptor<FinanceBalanceRecord>())) ?? []).isEmpty
            || !recurringRecords().isEmpty || !plannedRecords().isEmpty || !goalRecords().isEmpty || !calculationRecords().isEmpty
    }

    /// Removes all six models and sets the estimates, the buffer, the tax values and the reference to the balance task back
    /// to their start values. The switches of the area stay as they are.
    func deleteAll() {
        for record in (try? context.fetch(FetchDescriptor<FinanceAccountRecord>())) ?? [] { context.delete(record) }
        for record in (try? context.fetch(FetchDescriptor<FinanceBalanceRecord>())) ?? [] { context.delete(record) }
        recurringRecords().forEach { context.delete($0) }
        plannedRecords().forEach { context.delete($0) }
        goalRecords().forEach { context.delete($0) }
        calculationRecords().forEach { context.delete($0) }
        if let settings = try? context.fetch(FetchDescriptor<AppSettings>()).first {
            let start = AppSettings()
            settings.financeVariableSpendingCents = start.financeVariableSpendingCents
            settings.financeVariableMarginPercent = start.financeVariableMarginPercent
            settings.financeBufferCents = start.financeBufferCents
            settings.financeTaxRateMilliPercent = start.financeTaxRateMilliPercent
            settings.financeTaxAllowanceCents = start.financeTaxAllowanceCents
            settings.financeTaxPartialExemptionPercent = start.financeTaxPartialExemptionPercent
            settings.financeTaxValuesDayKey = start.financeTaxValuesDayKey
            settings.financeBalanceTaskKey = start.financeBalanceTaskKey
        }
        save()
    }

    /// The records were replaced behind the store (a restore): everything that follows `revision` reads them again.
    func noteExternalChange() {
        revision += 1
    }

    // MARK: Private

    /// Writes or replaces the balance of one account and day; the caller saves.
    private func writeBalance(accountID: UUID, dayKey: String, cents: Int) -> FinanceBalanceRecord {
        let existing = balanceRecords(of: accountID).filter { $0.dayKey == dayKey }
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        if let keep = existing.first {
            // Self-heal a restored duplicate: one balance per account and day.
            existing.dropFirst().forEach { context.delete($0) }
            keep.amountCents = cents
            return keep
        }
        let record = FinanceBalanceRecord(accountID: accountID, dayKey: dayKey, amountCents: cents, createdAt: now())
        context.insert(record)
        return record
    }

    private func apply(_ draft: FinanceRecurringDraft, to record: FinanceRecurringRecord) {
        record.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        record.direction = draft.direction
        record.amountCents = abs(draft.amountCents)
        record.intervalMonths = min(max(draft.intervalMonths, 1), 24)
        record.anchorDayKey = draft.anchorDayKey
        record.endDayKey = draft.endDayKey
        record.adjustBasisPointsPerYear = draft.adjustBasisPointsPerYear
        record.category = draft.category
        record.cancelByDayKey = draft.cancelByDayKey
        // A savings goal belongs to a savings rate only.
        record.goalID = draft.direction == .saving ? draft.goalID : nil
        record.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func apply(_ draft: FinancePlannedItemDraft, to record: FinancePlannedItemRecord) {
        record.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        // A one-off item is income or expense; a savings direction is read as an expense.
        record.direction = draft.direction == .income ? .income : .expense
        record.amountCents = abs(draft.amountCents)
        record.dayKey = draft.dayKey
        record.isIncluded = draft.isIncluded
        record.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func apply(_ draft: FinanceGoalDraft, to record: FinanceGoalRecord) {
        record.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        record.targetCents = max(draft.targetCents, 0)
        record.targetDayKey = draft.targetDayKey
        record.savedCents = max(draft.savedCents, 0)
        record.accountID = draft.accountID
    }

    private func accountRecord(_ id: UUID) -> FinanceAccountRecord? {
        try? context.fetch(FetchDescriptor<FinanceAccountRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func balanceRecords(of accountID: UUID) -> [FinanceBalanceRecord] {
        (try? context.fetch(FetchDescriptor<FinanceBalanceRecord>(predicate: #Predicate { $0.accountID == accountID }))) ?? []
    }

    private func recurringRecords() -> [FinanceRecurringRecord] {
        (try? context.fetch(FetchDescriptor<FinanceRecurringRecord>())) ?? []
    }

    private func recurringRecord(_ id: UUID) -> FinanceRecurringRecord? {
        try? context.fetch(FetchDescriptor<FinanceRecurringRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func plannedRecords() -> [FinancePlannedItemRecord] {
        (try? context.fetch(FetchDescriptor<FinancePlannedItemRecord>())) ?? []
    }

    private func plannedRecord(_ id: UUID) -> FinancePlannedItemRecord? {
        try? context.fetch(FetchDescriptor<FinancePlannedItemRecord>(predicate: #Predicate { $0.id == id })).first
    }

    private func goalRecords() -> [FinanceGoalRecord] {
        (try? context.fetch(FetchDescriptor<FinanceGoalRecord>())) ?? []
    }

    private func calculationRecords() -> [FinanceCalculationRecord] {
        (try? context.fetch(FetchDescriptor<FinanceCalculationRecord>())) ?? []
    }

    private func save() {
        try? context.save()
        revision += 1
    }
}
