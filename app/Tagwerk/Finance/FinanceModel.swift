import Foundation
import Observation
import TagwerkCore

/// What the views of the finance area read and do: the switch of the module with its first-run steps, and the figures that
/// follow from the accounts. It reads the records through `FinanceStore` and never writes them itself, except for the
/// settings of the module.
@MainActor
@Observable
final class FinanceModel {
    struct OverviewKey: Equatable {
        let revision: Int
        let today: PlanDay
        let enabled: Bool
        let protected: Bool
        let unlocked: Bool
    }

    struct ForecastKey: Equatable {
        let overview: OverviewKey
        let variable: Int
        let margin: Int
        let buffer: Int
    }

    @ObservationIgnored private let accountsCache: RevisionCache<OverviewKey, AccountLists>
    @ObservationIgnored let forecastCache: RevisionCache<ForecastKey, FinanceForecastSnapshot?>
    @ObservationIgnored let store: FinanceStore
    @ObservationIgnored let lock: FinanceLock
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let calendar: Calendar

    init(store: FinanceStore, lock: FinanceLock, settings: AppSettings, calendar: Calendar = .tagwerk) {
        self.accountsCache = RevisionCache(context: store.context)
        self.forecastCache = RevisionCache(context: store.context)
        self.store = store
        self.lock = lock
        self.settings = settings
        self.calendar = calendar
        lock.onSessionChange = { [weak self] in self?.discardOverview() }
    }

    var overviewKey: OverviewKey {
        OverviewKey(revision: store.revision, today: store.today, enabled: settings.financeEnabled,
                    protected: lock.isActive, unlocked: lock.isUnlocked)
    }

    private func discardOverview() {
        accountsCache.invalidate()
        forecastCache.invalidate()
    }

    // MARK: Switch

    /// What happens when the user switches the module on.
    enum EnableStep: Equatable {
        /// The module is on.
        case enabled
        /// The sheet with the three statements comes first; the switch stays off until it is confirmed.
        case needsIntro
    }

    /// The first time the module needs the sheet; afterwards the switch works at once.
    func requestEnable() -> EnableStep {
        guard settings.financeIntroShown else { return .needsIntro }
        settings.financeEnabled = true
        return .enabled
    }

    /// "Verstanden": the sheet was shown, the module is on and, when the device has a passcode, the lock is on too. Nothing is
    /// unlocked: the first visit of the area asks the device owner.
    func completeIntro() {
        settings.financeIntroShown = true
        settings.financeEnabled = true
        lock.refresh()
        if lock.canAuthenticate { settings.financeLockEnabled = true }
    }

    /// Switches the module off; the data stay and are still part of an encrypted backup.
    func disable() {
        settings.financeEnabled = false
        discardOverview()
    }

    /// The question "Sicherung verschlüsseln?" comes once, and only while the backup is not encrypted.
    var needsEncryptionPrompt: Bool {
        !settings.backupEncryptionEnabled && !settings.financeEncryptionPromptShown
    }

    /// Both answers of the question end it for good.
    func markEncryptionPromptShown() {
        settings.financeEncryptionPromptShown = true
    }

    /// "Alle Finanzdaten löschen": with the lock on, the device owner is asked first (the settings stand outside the lock).
    /// `false` when the check failed; nothing is deleted then.
    func deleteAll() async -> Bool {
        lock.refresh()
        if lock.isActive, !(await lock.unlock()) { return false }
        store.deleteAll()
        return true
    }

    // MARK: Entry row

    /// At least one account that is not archived.
    var hasAccounts: Bool { !accountLines.isEmpty }

    /// The day of the oldest of the latest balances of the accounts that are not archived (assumption A3); `nil` without a balance.
    var balancesDay: PlanDay? {
        accountLines.compactMap(\.balanceDay).min()
    }

    /// The second line of the row in "Aufgaben": "Gesperrt", "Konten anlegen" or "Stände vom 10. Dez.", never an amount.
    var entrySubtitle: String {
        if lock.isConcealed {
            discardOverview()
            return FinanceText.entrySubtitle(isConcealed: true, hasAccounts: false, balancesDay: nil, calendar: calendar)
        }
        let lines = accountLines
        return FinanceText.entrySubtitle(isConcealed: false, hasAccounts: !lines.isEmpty,
                                         balancesDay: lines.compactMap(\.balanceDay).min(), calendar: calendar)
    }

    // MARK: Accounts and net worth

    /// One account with its latest balance, as the overview lists it.
    struct AccountLine: Identifiable, Equatable {
        let id: UUID
        let name: String
        let kind: FinanceAccountKind
        let countsAsLiquid: Bool
        /// `nil` while the account has no balance.
        let balanceCents: Int?
        let balanceDay: PlanDay?
    }

    func balanceCents(for accountID: UUID, on day: PlanDay) -> Int? {
        let key = NoteDayKey.string(day)
        return store.balances(of: accountID).first { $0.dayKey == key }?.amountCents
    }

    private struct AccountLists {
        var active: [AccountLine] = []
        var archived: [AccountLine] = []
    }

    /// Both lists share the store order and one scan of the balance history per revision.
    private var accountLists: AccountLists {
        accountsCache.value(for: overviewKey, cacheable: !lock.isConcealed) {
            let accounts = store.accounts(includingArchived: true)
            var lists = AccountLists()
            guard !accounts.isEmpty else { return lists }
            let balances = store.latestBalances()
            for account in accounts {
                let latest = balances[account.id]
                let line = AccountLine(id: account.id, name: account.name, kind: account.kind, countsAsLiquid: account.countsAsLiquid,
                                       balanceCents: latest?.amountCents, balanceDay: latest.flatMap { NoteDayKey.day($0.dayKey) })
                if account.isArchived {
                    lists.archived.append(line)
                } else {
                    lists.active.append(line)
                }
            }
            return lists
        }
    }

    var accountLines: [AccountLine] { accountLists.active }

    var archivedAccountLines: [AccountLine] {
        guard !lock.isConcealed else { return [] }
        return accountLists.archived
    }

    /// The sum of the latest balances of the accounts that are not archived; a liability counts with its negative balance. An account
    /// without a balance counts nothing.
    var netWorthCents: Int {
        accountLines.reduce(0) { $0 + ($1.balanceCents ?? 0) }
    }

    /// At least one account has a balance, so the net worth means something.
    var hasBalances: Bool {
        accountLines.contains { $0.balanceCents != nil }
    }

    /// From this many days on, the head of the overview says that the balances are old (assumption A3).
    static let staleAfterDays = 35

    /// Whole days from the oldest of the latest balances to today; `nil` without a balance.
    var balancesAgeInDays: Int? {
        balancesDay.map { $0.days(to: store.today, calendar: calendar) }
    }

    /// The balances are at least `staleAfterDays` old.
    var hasStaleBalances: Bool {
        (balancesAgeInDays ?? 0) >= Self.staleAfterDays
    }

    // MARK: Writing accounts

    /// Creates an account (`id == nil`) or changes one. A new account may get a first balance of today. `false` when the name is
    /// empty or the account does not exist.
    @discardableResult
    func saveAccount(id: UUID?, name: String, kind: FinanceAccountKind, countsAsLiquid: Bool, note: String,
                     firstBalanceCents: Int? = nil) -> Bool {
        if let id {
            return store.updateAccount(id, name: name, kind: kind, countsAsLiquid: countsAsLiquid, note: note)
        }
        guard let record = store.addAccount(name: name, kind: kind) else { return false }
        store.updateAccount(record.id, name: name, kind: kind, countsAsLiquid: countsAsLiquid, note: note)
        if let firstBalanceCents { store.setBalance(accountID: record.id, day: store.today, cents: firstBalanceCents) }
        return true
    }

    // MARK: Balances

    /// What "Rückgängig" needs to bring a deleted balance back.
    struct DeletedBalance: Equatable {
        let accountID: UUID
        let day: PlanDay
        let cents: Int
    }

    /// Writes one balance per account for `day` from what the user typed: an empty text keeps the account at its last balance.
    /// `false` when a text is not an amount or the day lies after today; nothing is written then.
    @discardableResult
    func recordBalances(day: PlanDay, texts: [UUID: String]) -> Bool {
        var values: [UUID: Int?] = [:]
        for (id, text) in texts {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let cents = MoneyField.cents(from: trimmed, allowsNegative: true) else { return false }
            values[id] = cents
        }
        guard day <= store.today else { return false }
        store.recordBalances(day: day, values: values)
        return true
    }

    /// Deletes one balance of the history and returns what brings it back; `nil` when its day cannot be read.
    func deleteBalance(_ record: FinanceBalanceRecord) -> DeletedBalance? {
        guard let day = NoteDayKey.day(record.dayKey) else { return nil }
        let deleted = DeletedBalance(accountID: record.accountID, day: day, cents: record.amountCents)
        store.deleteBalance(record.id)
        return deleted
    }

    /// Writes a deleted balance again; an account that is gone meanwhile gets nothing.
    func restore(_ deleted: DeletedBalance) {
        store.setBalance(accountID: deleted.accountID, day: deleted.day, cents: deleted.cents)
    }
}
