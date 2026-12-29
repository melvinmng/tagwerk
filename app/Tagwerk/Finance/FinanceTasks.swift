import Foundation
import Observation
import TagwerkCore
import TagwerkFinance

struct FinanceCancellationTaskFields: Equatable {
    let title: String
    let cancelByDayKey: String?

    init(title: String, cancelByDayKey: String?) {
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.cancelByDayKey = cancelByDayKey
    }
}

extension FinanceRecurringRecord {
    var cancellationTaskFields: FinanceCancellationTaskFields {
        FinanceCancellationTaskFields(title: title, cancelByDayKey: cancelByDayKey)
    }
}

/// Creates local tasks on request. The links stay with Finance, while the tasks use the normal task provider.
@MainActor
@Observable
final class FinanceTasks {
    private enum BalanceEntry: Equatable {
        case queued(UUID), awaitingAuthorization(UUID), ready(UUID)
    }

    @ObservationIgnored private let store: FinanceStore
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let lock: FinanceLock
    @ObservationIgnored private let taskList: TaskListModel
    private var balanceEntry: BalanceEntry?
    private(set) var creatingCancellationTasks: Set<UUID> = []
    private(set) var creatingBalanceTask = false

    init(store: FinanceStore, settings: AppSettings, lock: FinanceLock, taskList: TaskListModel) {
        self.store = store
        self.settings = settings
        self.lock = lock
        self.taskList = taskList
    }

    enum CancellationTaskOffer: Equatable {
        case linked, saveFirst, create(FinanceDay)
    }

    func cancellationTaskOffer(for item: FinanceRecurringRecord,
                               fields: FinanceCancellationTaskFields) -> CancellationTaskOffer? {
        guard settings.financeEnabled, settings.financeCancelTaskOffered,
              let day = fields.cancelByDayKey.flatMap(FinanceDay.init(key:)) else { return nil }
        if item.cancelTaskKey != nil { return .linked }
        return fields == item.cancellationTaskFields ? .create(day) : .saveFirst
    }

    var offersBalanceTask: Bool { settings.financeEnabled && settings.financeBalanceTaskOffered }
    var hasBalanceTask: Bool { TaskID(key: settings.financeBalanceTaskKey)?.source == .local }

    func refreshCancellationTask(for id: UUID) async {
        guard let item = store.recurring().first(where: { $0.id == id }), let key = item.cancelTaskKey,
              await taskIsMissing(key), !Task.isCancelled,
              store.recurring(forCancelTaskKey: key)?.id == id else { return }
        store.setCancelTaskKey(nil, for: id)
    }

    func refreshBalanceTask() async {
        let key = settings.financeBalanceTaskKey
        guard !key.isEmpty, await taskIsMissing(key), !Task.isCancelled, settings.financeBalanceTaskKey == key else { return }
        settings.financeBalanceTaskKey = ""
        discardBalanceEntry()
    }

    @discardableResult
    func createCancellationTask(for id: UUID, fields: FinanceCancellationTaskFields) async -> Bool {
        guard creatingCancellationTasks.insert(id).inserted else { return false }
        defer { creatingCancellationTasks.remove(id) }
        await refreshCancellationTask(for: id)
        guard !Task.isCancelled, let item = store.recurring().first(where: { $0.id == id }),
              let offer = cancellationTaskOffer(for: item, fields: fields) else { return false }
        guard case .create(let day) = offer else { return offer == .linked }

        let draft = TaskDraft(title: Self.cancellationTitle(item.title), notes: Self.taskNote,
                              due: DueDate(year: day.year, month: day.month, day: day.day))
        guard let task = await taskList.create(draft, in: .local) else { return false }
        store.setCancelTaskKey(task.id.key, for: id)
        return true
    }

    @discardableResult
    func createBalanceTask() async -> Bool {
        guard offersBalanceTask, !creatingBalanceTask else { return false }
        creatingBalanceTask = true
        defer { creatingBalanceTask = false }
        await refreshBalanceTask()
        guard !Task.isCancelled, offersBalanceTask else { return false }
        if hasBalanceTask { return true }

        let today = store.today
        let month = FinanceMonth(year: today.year, month: today.month).adding(months: 1)
        let start = PlanDay(year: month.year, month: month.month, day: 1)
        let recurrence = Recurrence(rule: .monthly(interval: 1, day: 1), start: start, end: nil, count: nil)
        let draft = TaskDraft(title: String(localized: "Kontostände eintragen"), notes: Self.taskNote,
                              due: DueDate(year: month.year, month: month.month, day: 1), recurrence: recurrence)
        guard let task = await taskList.create(draft, in: .local) else { return false }
        settings.financeBalanceTaskKey = task.id.key
        return true
    }

    private static let taskNote = String(localized: "Aus Finanzen")

    static func cancellationTitle(_ name: String) -> String {
        let isSafe = !name.isEmpty && !name.unicodeScalars.contains {
            CharacterSet.decimalDigits.contains($0) || $0.properties.generalCategory == .currencySymbol
        }
        // A title entered in Finance can itself contain an amount. Use a generic title in that case.
        return isSafe ? String(localized: "\(name) kündigen") : String(localized: "Vertrag kündigen")
    }

    private func taskIsMissing(_ key: String) async -> Bool {
        guard let id = TaskID(key: key), id.source == .local else { return true }
        guard let provider = taskList.provider(for: .local) else { return false }
        do { return try await provider.task(id: id) == nil }
        catch { return false }
    }

    // MARK: Opening the balance sheet after completing the linked task

    var queuedBalanceEntry: UUID? {
        guard case .queued(let request) = balanceEntry else { return nil }
        return request
    }

    var balanceEntryAwaitingAuthorization: UUID? {
        guard case .awaitingAuthorization(let request) = balanceEntry else { return nil }
        return request
    }

    var balanceEntryReady: UUID? {
        guard case .ready(let request) = balanceEntry else { return nil }
        return request
    }

    func taskCompleted(_ id: TaskID) {
        guard id.source == .local, offersBalanceTask, settings.financeBalanceTaskKey == id.key else { return }
        balanceEntry = .queued(UUID())
    }

    func balanceTaskReopened(_ id: TaskID) {
        guard settings.financeBalanceTaskKey == id.key else { return }
        discardBalanceEntry()
    }

    func beginBalanceEntry(_ request: UUID) -> Bool {
        guard balanceEntry == .queued(request), offersBalanceTask else { return false }
        balanceEntry = .awaitingAuthorization(request)
        return true
    }

    func authorizeBalanceEntry(_ request: UUID) async {
        guard balanceEntry == .awaitingAuthorization(request), offersBalanceTask else { return }
        lock.refresh()
        let authorized: Bool
        if lock.isConcealed { authorized = await lock.unlock() }
        else { authorized = true }

        guard balanceEntry == .awaitingAuthorization(request) else { return }
        balanceEntry = authorized && !Task.isCancelled && offersBalanceTask && !lock.isConcealed ? .ready(request) : nil
    }

    func takeBalanceEntry(_ request: UUID) -> Bool {
        guard balanceEntry == .ready(request) else { return false }
        discardBalanceEntry()
        return offersBalanceTask && !lock.isConcealed
    }

    func discardBalanceEntry() { balanceEntry = nil }
}
