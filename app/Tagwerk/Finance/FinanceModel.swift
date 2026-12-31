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

    enum AccountNameMatch: Equatable {
        case active, archived, both
    }

    /// The sheet only needs to know where the name occurs. Never look up accounts behind the lock.
    func accountNameMatch(_ name: String, excluding id: UUID?) -> AccountNameMatch? {
        let candidate = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, settings.financeEnabled, !lock.isConcealed else { return nil }

        var match: AccountNameMatch?
        for account in store.accounts(includingArchived: true) where account.id != id {
            let existing = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard existing.caseInsensitiveCompare(candidate) == .orderedSame else { continue }
            let status: AccountNameMatch = account.isArchived ? .archived : .active
            if let match, match != status { return .both }
            match = status
        }
        return match
    }

    // MARK: Writing accounts

    /// Creates an account (`id == nil`) or changes one. A new account may get a first balance, dated today by default.
    /// Returns `false` while locked or when the store rejects the change.
    @discardableResult
    func saveAccount(id: UUID?, name: String, kind: FinanceAccountKind, countsAsLiquid: Bool, note: String,
                     firstBalanceCents: Int? = nil, firstBalanceDay: PlanDay? = nil) -> Bool {
        guard !lock.isConcealed else { return false }
        if let id {
            return store.updateAccount(id, name: name, kind: kind, countsAsLiquid: countsAsLiquid, note: note)
        }
        let firstBalance = firstBalanceCents.map { (cents: $0, day: firstBalanceDay) }
        return store.addAccount(name: name, kind: kind, countsAsLiquid: countsAsLiquid, note: note, firstBalance: firstBalance) != nil
    }

    // MARK: Balances

    struct HistoryLine {
        let balance: FinanceBalanceRecord
        let changeCents: Decimal?
    }

    func balanceHistory(of accountID: UUID) -> [HistoryLine] {
        let balances = store.balances(of: accountID)
        // The store returns newest first. Subtract in Decimal so even opposite extremes from a backup fit.
        return balances.indices.map { index in
            let balance = balances[index]
            let previous = index + 1
            let change = previous < balances.count
                ? Decimal(balance.amountCents) - Decimal(balances[previous].amountCents)
                : nil
            return HistoryLine(balance: balance, changeCents: change)
        }
    }

    struct BalanceEntryLine: Identifiable {
        let id: UUID
        let name: String
        let carried: BalanceEntryValue?
        let latest: BalanceEntryValue?
    }

    struct BalanceEntryValue: Equatable {
        let cents: Int
        let day: PlanDay?

        init(_ record: FinanceBalanceRecord) {
            cents = record.amountCents
            day = NoteDayKey.day(record.dayKey)
        }
    }

    /// Returns value snapshots so typing in the balance sheet does not require further database reads.
    func balanceEntryLines(on day: PlanDay) -> [BalanceEntryLine] {
        guard !lock.isConcealed else { return [] }
        let accounts = store.accounts()
        guard !accounts.isEmpty else { return [] }
        let sources = store.balanceSources(on: day)
        return accounts.map { account in
            BalanceEntryLine(id: account.id, name: account.name,
                             carried: sources.carried[account.id].map(BalanceEntryValue.init),
                             latest: sources.latest[account.id].map(BalanceEntryValue.init))
        }
    }

    /// Writes one balance per account for `day` from what the user typed. An empty field uses the latest balance on or before that day.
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

    /// Corrects the amount of the selected balance while the finance area is open.
    func correctBalance(id: UUID, accountID: UUID, dayKey: String, expectedCents: Int,
                        text: String, locale: Locale = .current) -> Bool {
        guard !lock.isConcealed,
              let day = NoteDayKey.day(dayKey),
              let cents = MoneyField.cents(from: text, allowsNegative: true, locale: locale)
        else { return false }
        return store.correctBalance(id: id, accountID: accountID, day: day, expectedCents: expectedCents, cents: cents)
    }

    func deleteBalance(_ id: UUID, date: String, undo: UndoCenter) {
        guard let snapshot = store.deleteBalance(id) else {
            showHistoryError("Löschen fehlgeschlagen. Bitte erneut versuchen.", undo: undo)
            return
        }
        var notice = UndoCenter.Notice(title: date) { [weak undo, self] in
            guard let undo else { return }
            switch store.restoreBalance(snapshot) {
            case .restored: return
            case .dayOccupied:
                showHistoryError("Für diesen Tag gibt es bereits einen Stand. Er bleibt unverändert.", undo: undo)
            case .accountMissing:
                showHistoryError("Das Konto gibt es nicht mehr.", undo: undo)
            case .failed:
                showHistoryError("Der Stand konnte nicht wiederhergestellt werden.", undo: undo)
            }
        }
        notice.caption = "Gelöscht"
        notice.symbol = "trash.circle.fill"
        notice.actionHint = "Trägt den Stand wieder ein"
        undo.show(notice)
    }

    private func showHistoryError(_ message: LocalizedStringResource, undo: UndoCenter) {
        var notice = UndoCenter.Notice(title: String(localized: message), action: {})
        notice.caption = "Kontoverlauf"
        notice.symbol = "exclamationmark.triangle.fill"
        notice.showsAction = false
        notice.titleLineLimit = nil
        undo.show(notice)
    }
}
