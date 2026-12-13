import Foundation
import Observation
import TagwerkCore

/// What the views of the finance area read and do: the switch of the module with its first-run steps, and the figures that
/// follow from the accounts. It reads the records through `FinanceStore` and never writes them itself, except for the
/// settings of the module.
@MainActor
@Observable
final class FinanceModel {
    @ObservationIgnored let store: FinanceStore
    @ObservationIgnored let lock: FinanceLock
    @ObservationIgnored let settings: AppSettings
    @ObservationIgnored let calendar: Calendar

    init(store: FinanceStore, lock: FinanceLock, settings: AppSettings, calendar: Calendar = .tagwerk) {
        self.store = store
        self.lock = lock
        self.settings = settings
        self.calendar = calendar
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
    var hasAccounts: Bool { !store.accounts().isEmpty }

    /// The day of the oldest of the latest balances of the accounts that are not archived (assumption A3); `nil` without a balance.
    var balancesDay: PlanDay? {
        store.accounts().compactMap { store.latestBalance(of: $0.id) }.compactMap { NoteDayKey.day($0.dayKey) }.min()
    }

    /// The second line of the row in "Aufgaben": "Gesperrt", "Konten anlegen" or "Stände vom 10. Dez.", never an amount.
    var entrySubtitle: String {
        FinanceText.entrySubtitle(isConcealed: lock.isConcealed, hasAccounts: hasAccounts, balancesDay: balancesDay, calendar: calendar)
    }
}
