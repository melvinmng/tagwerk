import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The switch of the finance module with its first-run steps, and the figures of the overview. All names and amounts are invented.
@MainActor
struct FinanceModelTests {
    final class Clock { var now = testNow() }
    let container: ModelContainer
    let settings: AppSettings
    let authenticator = FakeDeviceOwnerAuthenticator()
    let lock: FinanceLock
    let store: FinanceStore
    let model: FinanceModel
    let clock = Clock()
    let calendar = testCalendar()
    /// The day of `testNow()`.
    var today: PlanDay { PlanDay(date: clock.now, calendar: calendar) }

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        lock = FinanceLock(settings: settings, authenticator: authenticator)
        let clock = self.clock
        store = FinanceStore(context: container.mainContext, now: { clock.now }, calendar: testCalendar())
        model = FinanceModel(store: store, lock: lock, settings: settings, calendar: testCalendar())
    }

    // MARK: Switch and first run

    @Test func enable_firstTime_needsTheIntro() {
        #expect(!settings.financeEnabled && !settings.financeIntroShown)
        #expect(model.requestEnable() == .needsIntro)
        // The switch stays off until the sheet is confirmed.
        #expect(!settings.financeEnabled)
    }

    @Test func enable_afterTheIntro_switchesOnAtOnce() {
        model.completeIntro()
        model.disable()
        #expect(!settings.financeEnabled)
        #expect(model.requestEnable() == .enabled)
        #expect(settings.financeEnabled)
    }

    @Test func intro_done_turnsTheLockOnWhenAPasscodeIsSet() {
        settings.financeLockEnabled = false
        model.completeIntro()
        #expect(settings.financeEnabled && settings.financeIntroShown)
        #expect(settings.financeLockEnabled)
        // Nothing is unlocked by the sheet: the first visit of the area asks.
        #expect(lock.isConcealed)
        #expect(authenticator.prompts == 0)
    }

    @Test func intro_done_withoutAPasscode_leavesTheLockAlone() {
        authenticator.passcode = false
        settings.financeLockEnabled = false
        model.completeIntro()
        #expect(settings.financeEnabled)
        #expect(!settings.financeLockEnabled)
    }

    @Test func introCancelled_leavesTheModuleOff() {
        #expect(model.requestEnable() == .needsIntro)
        // Cancelling the sheet changes nothing: neither the switch nor the flag of the sheet.
        #expect(!settings.financeEnabled && !settings.financeIntroShown && !settings.financeEncryptionPromptShown)
    }

    @Test func encryptionPrompt_onlyWhenEncryptionIsOff_andOnlyOnce() {
        #expect(!settings.backupEncryptionEnabled)
        #expect(model.needsEncryptionPrompt)
        // Both answers ("Verschlüsselung einrichten" and "Nicht jetzt") end the question for good.
        model.markEncryptionPromptShown()
        #expect(!model.needsEncryptionPrompt)
        // Switching the module off and on again does not ask a second time.
        model.completeIntro()
        model.disable()
        #expect(model.requestEnable() == .enabled)
        #expect(!model.needsEncryptionPrompt)
    }

    @Test func encryptionPrompt_neverWhenTheBackupIsEncrypted() {
        settings.backupEncryptionEnabled = true
        #expect(!model.needsEncryptionPrompt)
    }

    @Test func disable_keepsTheData() throws {
        model.completeIntro()
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        store.setBalance(accountID: account.id, day: today, cents: 234_018)
        model.disable()
        #expect(!settings.financeEnabled)
        #expect(store.hasData)
        #expect(store.latestBalance(of: account.id)?.amountCents == 234_018)
    }

    @Test func deleteAll_needsTheCheckWhenLocked() async throws {
        model.completeIntro()
        _ = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        settings.financeBufferCents = 850_000
        // The lock is on and the check fails: nothing is deleted.
        authenticator.result = false
        #expect(!(await model.deleteAll()))
        #expect(store.hasData)
        #expect(settings.financeBufferCents == 850_000)
        // The check passes.
        authenticator.result = true
        #expect(await model.deleteAll())
        #expect(!store.hasData)
        #expect(settings.financeBufferCents == 0)
        // The switches stay.
        #expect(settings.financeEnabled)
    }

    @Test func deleteAll_withoutTheLock_asksNothing() async throws {
        settings.financeLockEnabled = false
        _ = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        #expect(await model.deleteAll())
        #expect(authenticator.prompts == 0)
        #expect(!store.hasData)
    }

    // MARK: Accounts and net worth

    @Test func overviewChangesWithAccessSettingsDayAndRestoredRecords() async throws {
        model.completeIntro()
        let account = try #require(store.addAccount(name: "Cash", kind: .checking))
        let balance = try #require(store.setBalance(accountID: account.id, day: today, cents: 120_000))
        let concealed = model.entrySubtitle
        #expect(lock.isConcealed)
        #expect(await lock.unlock())
        #expect(model.entrySubtitle != concealed)
        #expect(model.accountLines.first?.balanceCents == 120_000)
        #expect(model.forecastSnapshot?.input.liquidStart.cents == 120_000)
        settings.financeBufferCents = 45_000
        settings.financeVariableSpendingCents = 33_000
        settings.financeVariableMarginPercent = 25
        try container.mainContext.save()
        let input = try #require(model.forecastSnapshot?.input)
        #expect(input.buffer.cents == 45_000)
        #expect(input.variablePerMonth.cents == 33_000)
        #expect(input.marginPercent == 25)
        clock.now = today.adding(days: 1, calendar: calendar).startDate(in: calendar)
        #expect(model.forecastSnapshot?.input.today.key == NoteDayKey.string(today))
        #expect(model.balancesAgeInDays == 1)
        balance.amountCents = 85_000
        try container.mainContext.save()
        #expect(model.netWorthCents == 85_000)
        #expect(model.forecastSnapshot?.input.liquidStart.cents == 85_000)
        lock.appDidEnterBackground()
        #expect(model.entrySubtitle == concealed)
        store.noteExternalChange()
        store.setBalance(accountID: account.id, day: today, cents: 88_000)
        #expect(model.entrySubtitle == concealed)
        #expect(await lock.unlock())
        #expect(model.netWorthCents == 88_000)
        #expect(model.forecastSnapshot?.input.liquidStart.cents == 88_000)
        store.archive(account.id)
        #expect(model.accountLines.isEmpty && model.forecastSnapshot == nil)
        store.archive(account.id, false)
        #expect(model.accountLines.first?.balanceCents == 88_000)
        store.deleteAll()
        #expect(model.accountLines.isEmpty && model.forecastSnapshot == nil)
    }

    /// The four accounts of the demo data on the day of `testNow()`: Girokonto 2.340,18 €, Tagesgeld 8.500,00 €, Depot 14.210,00 €
    /// (11 days old) and Studienkredit −3.200,00 €.
    @discardableResult
    private func addDemoAccounts() -> [String: UUID] {
        var ids: [String: UUID] = [:]
        let specs: [(String, FinanceAccountKind, Int, Int)] = [
            ("Girokonto", .checking, 234_018, 2), ("Tagesgeld", .savings, 850_000, 2),
            ("Depot", .securities, 1_421_000, 11), ("Studienkredit", .liability, -320_000, 2),
        ]
        for (name, kind, cents, daysAgo) in specs {
            let record = store.addAccount(name: name, kind: kind)!
            store.setBalance(accountID: record.id, day: today.adding(days: -daysAgo, calendar: calendar), cents: cents)
            ids[name] = record.id
        }
        return ids
    }

    @Test func balanceComparisonUsesOnlyTheSelectedDay() throws {
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Alltag", kind: .checking))
        let earlier = today.adding(days: -2, calendar: calendar)
        store.setBalance(accountID: account.id, day: today, cents: 124000)
        let before = try #require(model.balanceEntryLines(on: earlier).first)
        #expect(before.carried == nil)
        store.setBalance(accountID: account.id, day: earlier, cents: 95000)
        let after = try #require(model.balanceEntryLines(on: earlier).first)
        #expect(after.carried?.day == earlier)
        #expect(after.carried?.cents == 95000)
        #expect(after.latest?.cents == 124000)
        #expect(model.accountLines.first?.balanceCents == 124000)
    }

    @Test func netWorth_sumsLatestBalances_liabilitiesNegative() {
        addDemoAccounts()
        #expect(model.netWorthCents == 2_185_018)
        // A newer balance replaces the older one of its account; the older one stays in the history.
        let girokonto = store.accounts().first { $0.name == "Girokonto" }!
        store.setBalance(accountID: girokonto.id, day: today, cents: 219_840)
        #expect(model.netWorthCents == 2_185_018 - 234_018 + 219_840)
    }

    @Test func netWorth_ofAnAccountWithoutABalance_countsNothing() {
        store.addAccount(name: "Bausparer", kind: .savings)
        #expect(model.netWorthCents == 0)
        #expect(!model.hasBalances)
        #expect(model.hasAccounts)
    }

    @Test func balancesDate_isTheOldestLatestBalance() {
        addDemoAccounts()
        #expect(model.balancesDay == today.adding(days: -11, calendar: calendar))
        #expect(model.balancesAgeInDays == 11)
    }

    @Test func staleHint_from35Days() {
        let record = store.addAccount(name: "Girokonto", kind: .checking)!
        store.setBalance(accountID: record.id, day: today.adding(days: -34, calendar: calendar), cents: 10_000)
        #expect(!model.hasStaleBalances)
        store.setBalance(accountID: record.id, day: today.adding(days: -35, calendar: calendar), cents: 10_000)
        // Two balances of the account: the newer one (34 days) still counts.
        #expect(!model.hasStaleBalances)
        store.deleteAccount(record.id)
        let old = store.addAccount(name: "Tagesgeld", kind: .savings)!
        store.setBalance(accountID: old.id, day: today.adding(days: -35, calendar: calendar), cents: 10_000)
        #expect(model.hasStaleBalances)
    }

    @Test func archivedAccounts_doNotCount() {
        settings.financeLockEnabled = false
        let ids = addDemoAccounts()
        store.archive(ids["Depot"]!)
        #expect(model.netWorthCents == 2_185_018 - 1_421_000)
        // The oldest balance is now the one of two days ago.
        #expect(model.balancesDay == today.adding(days: -2, calendar: calendar))
        #expect(model.accountLines.map(\.name) == ["Girokonto", "Tagesgeld", "Studienkredit"])
        #expect(model.archivedAccountLines.map(\.name) == ["Depot"])
    }

    @Test func archivingAndReactivatingTheOnlyAccountMovesItsLatestBalance() throws {
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        store.setBalance(accountID: account.id, day: today.adding(days: -30, calendar: calendar), cents: 90_000)
        store.setBalance(accountID: account.id, day: today, cents: 30_000)
        let line = try #require(model.accountLines.first)
        #expect(model.archivedAccountLines.isEmpty)
        #expect(model.variableSpendingSuggestion != nil)
        #expect(model.forecastSnapshot?.input.liquidStart.cents == 30_000)

        store.archive(account.id)
        #expect(model.archivedAccountLines == [line])
        #expect(model.archivedAccountLines.first?.balanceCents == 30_000)
        #expect(model.archivedAccountLines.first?.balanceDay == today)
        #expect(model.accountLines.isEmpty)
        #expect(!model.hasBalances)
        #expect(model.netWorthCents == 0)
        #expect(model.forecastSnapshot == nil)
        #expect(model.variableSpendingSuggestion == nil)

        store.archive(account.id, false)
        #expect(model.archivedAccountLines.isEmpty)
        #expect(model.accountLines == [line])
        #expect(model.netWorthCents == 30_000)
        #expect(model.forecastSnapshot?.input.liquidStart.cents == 30_000)
    }

    @Test func lockingHidesPreviouslyVisibleArchivedAccounts() async throws {
        model.completeIntro()
        let account = try #require(store.addAccount(name: "Reserve", kind: .savings))
        store.archive(account.id)
        #expect(await lock.unlock())
        #expect(model.archivedAccountLines.map(\.id) == [account.id])
        lock.lockNow()
        #expect(lock.isConcealed)
        #expect(model.archivedAccountLines.isEmpty)
    }

    @Test func undoRestoresDeletedAccountAndBalanceToTheArchive() throws {
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Reserve", kind: .savings))
        let id = account.id
        store.setBalance(accountID: id, day: today, cents: 12_345)
        store.archive(id)
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        store.deleteAccount(id, undo: undo)
        #expect(model.archivedAccountLines.isEmpty)
        undo.perform()
        #expect(model.archivedAccountLines.map(\.id) == [id])
        #expect(model.archivedAccountLines.first?.balanceCents == 12_345)
        #expect(model.accountLines.isEmpty)
    }

    @Test func accountNameMatch_ignoresCaseAndEdgeWhitespaceButExcludesSelf() throws {
        settings.financeEnabled = true
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Rücklage Haus", kind: .savings))
        #expect(model.accountNameMatch("  RÜCKLAGE haus\n", excluding: nil) == .active)
        #expect(model.accountNameMatch("Rücklage Haus", excluding: account.id) == nil)
        #expect(model.accountNameMatch(" \t\n", excluding: nil) == nil)
        #expect(model.accountNameMatch("Rücklage  Haus", excluding: nil) == nil)
        #expect(model.accountNameMatch("Rucklage Haus", excluding: nil) == nil)
    }

    @Test func accountNameMatch_includesArchivedAndAllowsDuplicateSaves() throws {
        settings.financeEnabled = true
        settings.financeLockEnabled = false
        let archived = try #require(store.addAccount(name: "Reise", kind: .savings))
        store.archive(archived.id)
        #expect(model.accountNameMatch("reise", excluding: nil) == .archived)
        #expect(model.accountNameMatch("reise", excluding: archived.id) == nil)
        #expect(model.saveAccount(id: nil, name: "Reise", kind: .cash, countsAsLiquid: true, note: ""))
        let other = try #require(store.addAccount(name: "Reserve", kind: .checking))
        #expect(model.accountNameMatch("Reise", excluding: other.id) == .both)
        #expect(model.saveAccount(id: other.id, name: "reise", kind: .checking, countsAsLiquid: true, note: ""))
        #expect(store.account(other.id)?.name == "reise")
        #expect(store.accounts().count == 2)
    }

    @Test func accountNameMatch_hidesMatchesWhenLockedOrDisabled() async throws {
        model.completeIntro()
        _ = try #require(store.addAccount(name: "Reserve", kind: .cash))
        #expect(model.accountNameMatch("Reserve", excluding: nil) == nil)
        #expect(authenticator.prompts == 0)
        #expect(await lock.unlock())
        #expect(model.accountNameMatch("Reserve", excluding: nil) == .active)
        lock.appDidEnterBackground()
        #expect(model.accountNameMatch("Reserve", excluding: nil) == nil)
        settings.financeLockEnabled = false
        model.disable()
        #expect(model.accountNameMatch("Reserve", excluding: nil) == nil)
    }

    @Test func saveAccount_createsWithLiquidFlagNoteAndFirstBalance() throws {
        settings.financeLockEnabled = false
        clock.now = today.startDate(in: calendar).addingTimeInterval(15 * 60)
        #expect(model.saveAccount(id: nil, name: "  Bausparer ", kind: .savings, countsAsLiquid: false, note: "Vertrag 2", firstBalanceCents: 123_456))
        let line = try #require(model.accountLines.first)
        #expect(line.name == "Bausparer" && !line.countsAsLiquid && line.balanceCents == 123_456 && line.balanceDay == today)
        #expect(store.account(line.id)?.note == "Vertrag 2")
        // An empty name is rejected and creates nothing.
        #expect(!model.saveAccount(id: nil, name: "  ", kind: .cash, countsAsLiquid: true, note: ""))
        #expect(model.accountLines.count == 1)
        // Editing never adds or replaces a balance.
        let earlier = today.adding(days: -2, calendar: calendar)
        #expect(model.saveAccount(id: line.id, name: "Bausparer neu", kind: .savings, countsAsLiquid: true, note: "",
                                  firstBalanceCents: 0, firstBalanceDay: earlier))
        #expect(model.accountLines.first?.balanceCents == 123_456)
        #expect(model.accountLines.first?.name == "Bausparer neu")
        #expect(store.balances(of: line.id).map(\.dayKey) == [NoteDayKey.string(today)])
    }

    @Test func saveAccount_backdatesTheFirstBalanceWithoutATodayEntry() throws {
        settings.financeLockEnabled = false
        let earlier = today.adding(days: -2, calendar: calendar)
        #expect(model.saveAccount(id: nil, name: "Kredit", kind: .liability, countsAsLiquid: false, note: "",
                                  firstBalanceCents: -123_456, firstBalanceDay: earlier))
        let line = try #require(model.accountLines.first)
        let history = store.balances(of: line.id)
        #expect(history.map(\.dayKey) == [NoteDayKey.string(earlier)])
        #expect(history.map(\.amountCents) == [-123_456])
        #expect(line.balanceDay == earlier)
    }

    @Test func saveAccount_distinguishesAnEmptyBalanceFromZero() throws {
        settings.financeLockEnabled = false
        let earlier = today.adding(days: -2, calendar: calendar)
        #expect(model.saveAccount(id: nil, name: "Neu", kind: .cash, countsAsLiquid: true, note: "",
                                  firstBalanceDay: earlier))
        #expect(model.saveAccount(id: nil, name: "Leer", kind: .cash, countsAsLiquid: true, note: "",
                                  firstBalanceCents: 0, firstBalanceDay: earlier))
        let withoutBalance = try #require(model.accountLines.first { $0.name == "Neu" })
        let withZero = try #require(model.accountLines.first { $0.name == "Leer" })
        #expect(store.balances(of: withoutBalance.id).isEmpty)
        #expect(store.balances(of: withZero.id).map(\.amountCents) == [0])
        #expect(withZero.balanceDay == earlier)
    }

    @Test func saveAccount_rejectsInvalidBalanceDatesBeforeCreatingTheAccount() {
        settings.financeLockEnabled = false
        let tomorrow = today.adding(days: 1, calendar: calendar)
        let invalid = PlanDay(year: today.year - 1, month: 2, day: 30)
        for day in [tomorrow, invalid] {
            #expect(!model.saveAccount(id: nil, name: "Neu", kind: .cash, countsAsLiquid: true, note: "",
                                       firstBalanceCents: 0, firstBalanceDay: day))
        }
        #expect(!store.hasData)
    }

    @Test func saveAccount_requiresAnOpenFinanceSessionWhenProtected() async throws {
        settings.financeLockEnabled = true
        #expect(!model.saveAccount(id: nil, name: "Neu", kind: .cash, countsAsLiquid: true, note: "",
                                   firstBalanceCents: 0, firstBalanceDay: today))
        #expect(!store.hasData)
        #expect(await lock.unlock())
        #expect(model.saveAccount(id: nil, name: "Neu", kind: .cash, countsAsLiquid: true, note: "",
                                  firstBalanceCents: 0, firstBalanceDay: today))
        let account = try #require(store.accounts().first)
        lock.lockNow()
        #expect(!model.saveAccount(id: account.id, name: "Geändert", kind: .cash, countsAsLiquid: true, note: ""))
        #expect(account.name == "Neu")
    }

    // MARK: Recording, correcting and deleting balances

    @Test func recordBalances_writesTypedAmounts_andKeepsEmptyFields() throws {
        let ids = addDemoAccounts()
        let texts = [ids["Girokonto"]!: "2.198,40", ids["Depot"]!: "14455", ids["Tagesgeld"]!: "  ", ids["Studienkredit"]!: ""]
        #expect(model.recordBalances(day: today, texts: texts))
        // Girokonto 2.198,40 + Tagesgeld 8.500,00 + Depot 14.455,00 − Studienkredit 3.200,00 = 21.953,40.
        #expect(model.netWorthCents == 2_195_340)
        // Every account got a balance of the day: the empty fields took over the last one.
        #expect(model.balancesDay == today)
        #expect(store.balances(of: ids["Tagesgeld"]!).count == 2)
        #expect(store.latestBalance(of: ids["Tagesgeld"]!)?.amountCents == 850_000)
    }

    @Test func balanceEntryPreview_usesTheLatestBalanceThroughTheSelectedDay_andMatchesSavedBalances() throws {
        settings.financeLockEnabled = false
        let wednesday = today
        let monday = wednesday.adding(days: -2, calendar: calendar)
        let friday = wednesday.adding(days: 2, calendar: calendar)
        clock.now = friday.startDate(in: calendar)
        let checking = try #require(store.addAccount(name: "Checking", kind: .checking))
        let laterOnly = try #require(store.addAccount(name: "Savings", kind: .savings))
        let empty = try #require(store.addAccount(name: "Cash", kind: .cash))
        let onWednesday = try #require(store.addAccount(name: "Credit", kind: .liability))
        let archived = try #require(store.addAccount(name: "Archived", kind: .checking))
        store.setBalance(accountID: checking.id, day: monday, cents: 10_000)
        store.setBalance(accountID: checking.id, day: friday, cents: 15_000)
        store.setBalance(accountID: laterOnly.id, day: friday, cents: 5_000)
        let exact = try #require(store.setBalance(accountID: onWednesday.id, day: wednesday, cents: 0))
        store.setBalance(accountID: archived.id, day: monday, cents: 1_000)
        store.archive(archived.id)

        #expect(model.balanceEntryLines(on: friday).first?.carried?.cents == 15_000)
        let lines = model.balanceEntryLines(on: wednesday)
        #expect(lines.map(\.id) == [checking.id, laterOnly.id, empty.id, onWednesday.id])
        let checkingLine = try #require(lines.first)
        #expect(checkingLine.carried?.cents == 10_000)
        #expect(checkingLine.carried?.day == monday)
        #expect(checkingLine.latest?.cents == 15_000)
        #expect(checkingLine.latest?.day == friday)
        #expect(lines.first { $0.id == laterOnly.id }?.carried == nil)
        #expect(lines.first { $0.id == empty.id }?.carried == nil)
        #expect(lines.first { $0.id == onWednesday.id }?.carried == FinanceModel.BalanceEntryValue(exact))
        #expect(model.balanceEntryLines(on: monday).first?.carried?.day == monday)

        #expect(model.recordBalances(day: wednesday, texts: [checking.id: " \n "]))
        for line in lines {
            let saved = store.balances(of: line.id).filter { $0.dayKey == NoteDayKey.string(wednesday) }
            let expected = line.carried.map { [$0.cents] } ?? []
            #expect(saved.map(\.amountCents) == expected)
        }
        #expect(store.balances(of: onWednesday.id).map(\.id) == [exact.id])
        #expect(store.latestBalance(of: checking.id)?.amountCents == 15_000)
        #expect(store.balances(of: archived.id).count == 1)
    }

    @Test func balanceEntryPreview_staysBehindTheFinanceLock() async throws {
        let account = try #require(store.addAccount(name: "Checking", kind: .checking))
        store.setBalance(accountID: account.id, day: today, cents: 10_000)
        settings.financeLockEnabled = true

        #expect(model.balanceEntryLines(on: today).isEmpty)
        #expect(await lock.unlock())
        #expect(model.balanceEntryLines(on: today).first?.carried?.cents == 10_000)
        lock.lockNow()
        #expect(model.balanceEntryLines(on: today).isEmpty)
    }

    @Test func recordBalances_rejectsAnUnreadableAmount_andWritesNothing() {
        let ids = addDemoAccounts()
        let before = model.netWorthCents
        for invalid in ["12,345", "12 € 34 €", "12 34"] {
            #expect(!model.recordBalances(day: today, texts: [ids["Girokonto"]!: "2198,40", ids["Depot"]!: invalid]))
            #expect(model.netWorthCents == before)
            #expect(store.balances(of: ids["Girokonto"]!).count == 1)
        }
    }

    @Test func recordBalances_rejectsADayAfterToday() {
        let ids = addDemoAccounts()
        #expect(!model.recordBalances(day: today.adding(days: 1, calendar: calendar), texts: [ids["Girokonto"]!: "1"]))
        #expect(store.balances(of: ids["Girokonto"]!).count == 1)
    }

    @Test func balanceHistory_comparesAdjacentDaysAfterCorrectionDeletionAndUndo() throws {
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        let id = account.id
        func changes() -> [Decimal?] {
            model.balanceHistory(of: id).map(\.changeCents)
        }

        #expect(changes().isEmpty)
        _ = try #require(store.setBalance(accountID: id, day: today, cents: -100))
        #expect(changes() == [nil])
        _ = try #require(store.setBalance(accountID: id, day: today.adding(days: -7, calendar: calendar), cents: 200))
        let middleDay = today.adding(days: -2, calendar: calendar)
        let middle = try #require(store.setBalance(accountID: id, day: middleDay, cents: -100))
        #expect(changes() == [0, -300, nil])

        #expect(model.correctBalance(id: middle.id, accountID: id, dayKey: middle.dayKey,
                                     expectedCents: -100, text: "3"))
        #expect(changes() == [-400, 100, nil])
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.deleteBalance(middle.id, date: middle.dayKey, undo: undo)
        #expect(changes() == [-300, nil])
        undo.perform()
        #expect(changes() == [-400, 100, nil])
    }

    @Test func correctBalance_changesOnlyTheSelectedRecord_andAcceptsNegativeAndZero() async throws {
        try #require(await lock.unlock())
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        let otherAccount = try #require(store.addAccount(name: "Tagesgeld", kind: .savings))
        let earlier = today.adding(days: -1, calendar: calendar)
        let sameDay = try #require(store.setBalance(accountID: account.id, day: earlier, cents: 100))
        let later = try #require(store.setBalance(accountID: account.id, day: today, cents: 200))
        let otherDay = earlier.adding(days: -1, calendar: calendar)
        let otherBalance = try #require(store.setBalance(accountID: otherAccount.id, day: otherDay, cents: 300))
        // A restored history can contain two records on the same day.
        let target = FinanceBalanceRecord(accountID: account.id, dayKey: NoteDayKey.string(earlier),
                                          amountCents: 400, createdAt: sameDay.createdAt.addingTimeInterval(1))
        container.mainContext.insert(target)
        try container.mainContext.save()
        let targetID = target.id
        let dayKey = target.dayKey
        let createdAt = target.createdAt
        let locale = Locale(identifier: "de_DE")

        #expect(model.correctBalance(id: targetID, accountID: account.id, dayKey: dayKey,
                                     expectedCents: 400, text: "−12,34", locale: locale))
        #expect(store.balance(targetID, accountID: account.id, dayKey: dayKey)?.amountCents == -1234)
        #expect(model.correctBalance(id: targetID, accountID: account.id, dayKey: dayKey,
                                     expectedCents: -1234, text: "0", locale: locale))

        let corrected = try #require(store.balance(targetID, accountID: account.id, dayKey: dayKey))
        #expect(corrected.amountCents == 0)
        #expect(corrected.createdAt == createdAt)
        #expect(store.balances(of: account.id).map(\.amountCents) == [200, 0, 100])
        #expect(model.balanceHistory(of: account.id).map(\.changeCents) == [200, -100, nil])
        #expect(store.latestBalance(of: account.id)?.id == later.id)
        #expect(store.balances(of: otherAccount.id).map(\.id) == [otherBalance.id])
        #expect(store.latestBalance(of: otherAccount.id)?.amountCents == 300)
    }

    @Test func correctBalance_rejectsChangedAmountEvenWhenDraftMatchesCurrentValue() throws {
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        let target = try #require(store.setBalance(accountID: account.id, day: today, cents: 100))
        let updated = try #require(store.setBalance(accountID: account.id, day: today, cents: 200))
        try #require(updated.id == target.id)
        let revision = store.revision

        for draft in ["3", "2"] {
            #expect(!model.correctBalance(id: target.id, accountID: account.id, dayKey: target.dayKey,
                                          expectedCents: 100, text: draft))
        }
        #expect(target.amountCents == 200)
        #expect(store.revision == revision)
    }

    @Test func correctBalance_rechecksThePersistedAmountAcrossContexts() throws {
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        let target = try #require(store.setBalance(accountID: account.id, day: today, cents: 100))
        let id = target.id
        let key = target.dayKey
        let other = ModelContext(container)
        let descriptor = FetchDescriptor<FinanceBalanceRecord>(predicate: #Predicate { $0.id == id })
        let changed = try #require(try other.fetch(descriptor).first)
        changed.amountCents = 200
        try other.save()
        #expect(!store.correctBalance(id: id, accountID: account.id, day: today, expectedCents: 100, cents: 300))
        #expect(try store.storedBalanceAmount(id: id, accountID: account.id, dayKey: key) == 200)
        other.delete(changed)
        try other.save()
        #expect(!store.correctBalance(id: id, accountID: account.id, day: today, expectedCents: 200, cents: 300))
        #expect(try store.storedBalanceAmount(id: id, accountID: account.id, dayKey: key) == nil)
    }

    @Test func correctBalance_restoresOnlyTheAmountAndAllowsRetryAfterSaveFailure() throws {
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        let target = try #require(store.setBalance(accountID: account.id, day: today, cents: 100))
        var attempts = 0
        let clock = self.clock
        let retryStore = FinanceStore(context: container.mainContext, now: { clock.now }, calendar: calendar,
                                      saveBalanceCorrection: { context in
            attempts += 1
            if attempts == 1 { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let editor = FinanceModel(store: retryStore, lock: lock, settings: settings, calendar: calendar)
        account.note = "Pending edit"
        func save() -> Bool {
            editor.correctBalance(id: target.id, accountID: account.id, dayKey: target.dayKey,
                                  expectedCents: 100, text: "3")
        }

        #expect(!save())
        #expect(target.amountCents == 100)
        #expect(account.note == "Pending edit")
        #expect(retryStore.revision == 0)
        #expect(save())
        #expect(target.amountCents == 300)
        #expect(attempts == 2)
        #expect(retryStore.revision == 1)
    }

    @Test func correctBalance_rejectsMissingOrReplacedRecords() throws {
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        let removed = try #require(store.setBalance(accountID: account.id, day: today, cents: 100))
        let removedID = removed.id
        let dayKey = removed.dayKey
        store.deleteBalance(removedID)
        let revision = store.revision

        #expect(!model.correctBalance(id: removedID, accountID: account.id, dayKey: dayKey,
                                      expectedCents: 100, text: "1"))
        #expect(store.balances(of: account.id).isEmpty)
        #expect(store.revision == revision)

        let replacement = try #require(store.setBalance(accountID: account.id, day: today, cents: 200))
        #expect(!model.correctBalance(id: removedID, accountID: account.id, dayKey: dayKey,
                                      expectedCents: 100, text: "1"))
        #expect(store.balances(of: account.id).map(\.id) == [replacement.id])
        #expect(store.latestBalance(of: account.id)?.amountCents == 200)
    }

    @Test func correctBalance_rejectsEmptyOrInvalidInput_andRespectsTheLock() async throws {
        try #require(await lock.unlock())
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        let target = try #require(store.setBalance(accountID: account.id, day: today, cents: 100))
        let locale = Locale(identifier: "de_DE")
        let revision = store.revision

        for text in ["", " ", "12,345", "-"] {
            #expect(!model.correctBalance(id: target.id, accountID: account.id, dayKey: target.dayKey,
                                          expectedCents: 100, text: text, locale: locale))
        }
        lock.lockNow()
        #expect(lock.isConcealed)
        #expect(!model.correctBalance(id: target.id, accountID: account.id, dayKey: target.dayKey,
                                      expectedCents: 100, text: "2", locale: locale))

        #expect(store.balances(of: account.id).map(\.amountCents) == [100])
        #expect(store.revision == revision)
    }

    @Test func deleteBalance_canBeRestored() throws {
        let ids = addDemoAccounts()
        store.setBalance(accountID: ids["Girokonto"]!, day: today, cents: 219_840)
        let newest = try #require(store.latestBalance(of: ids["Girokonto"]!))
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let originalID = newest.id
        model.deleteBalance(originalID, date: newest.dayKey, undo: undo)
        #expect(undo.notice?.showsAction == true)
        #expect(store.latestBalance(of: ids["Girokonto"]!)?.amountCents == 234_018)
        undo.perform()
        #expect(store.latestBalance(of: ids["Girokonto"]!)?.id == originalID)
        #expect(store.latestBalance(of: ids["Girokonto"]!)?.amountCents == 219_840)
        #expect(store.balances(of: ids["Girokonto"]!).count == 2)
    }

    @Test func balanceUndo_allowsSameDayOnAnotherAccountAndPreservesPendingEdits() throws {
        let first = try #require(store.addAccount(name: "A", kind: .checking))
        let second = try #require(store.addAccount(name: "B", kind: .checking))
        let original = try #require(store.setBalance(accountID: first.id, day: today, cents: -100))
        let id = original.id
        store.setBalance(accountID: second.id, day: today, cents: 200)
        let revision = store.revision
        second.name = "Pending"
        #expect(store.deleteBalance(id) == nil)
        #expect(store.revision == revision)
        #expect(second.name == "Pending")
        #expect(container.mainContext.hasChanges)
        try container.mainContext.save()

        let deleted = try #require(store.deleteBalance(id))
        #expect(store.restoreBalance(deleted) == .restored)
        #expect(store.latestBalance(of: first.id)?.amountCents == -100)
        #expect(store.latestBalance(of: second.id)?.amountCents == 200)
    }

    @Test func balanceUndo_keepsReplacementAndReportsConflict() throws {
        let account = try #require(store.addAccount(name: "A", kind: .checking))
        let original = try #require(store.setBalance(accountID: account.id, day: today, cents: 100))
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.deleteBalance(original.id, date: original.dayKey, undo: undo)
        let replacement = try #require(store.setBalance(accountID: account.id, day: today, cents: -200))
        let revision = store.revision
        undo.perform()
        #expect(store.balances(of: account.id).map(\.id) == [replacement.id])
        #expect(replacement.amountCents == -200)
        #expect(store.revision == revision)
        #expect(undo.notice?.showsAction == false)
        #expect(undo.notice?.title == String(localized: "Für diesen Tag gibt es bereits einen Stand. Er bleibt unverändert."))
    }

    @Test func balanceUndo_reportsMissingAccountWithoutInsertingOrphan() throws {
        let account = try #require(store.addAccount(name: "A", kind: .checking))
        let id = account.id
        let original = try #require(store.setBalance(accountID: id, day: today, cents: 100))
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        model.deleteBalance(original.id, date: original.dayKey, undo: undo)
        store.deleteAccount(id)
        let revision = store.revision
        undo.perform()
        #expect(store.balances(of: id).isEmpty)
        #expect(store.revision == revision)
        #expect(undo.notice?.showsAction == false)
        #expect(undo.notice?.title == String(localized: "Das Konto gibt es nicht mehr."))
    }

    @Test func balanceHistory_rollsBackFailedDeleteAndRestore() throws {
        let account = try #require(store.addAccount(name: "A", kind: .checking))
        let original = try #require(store.setBalance(accountID: account.id, day: today, cents: 100))
        let id = original.id
        let date = original.dayKey
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let clock = self.clock
        var attempt = 0
        let failing = FinanceStore(context: container.mainContext, now: { clock.now }, calendar: calendar,
                                   saveHistoryChange: { context in
            attempt += 1
            guard attempt == 2 else { throw CocoaError(.fileWriteUnknown) }
            try context.save()
        })
        let failingModel = FinanceModel(store: failing, lock: lock, settings: settings, calendar: calendar)
        failingModel.deleteBalance(id, date: date, undo: undo)
        #expect(undo.notice?.showsAction == false)
        #expect(undo.notice?.title == String(localized: "Löschen fehlgeschlagen. Bitte erneut versuchen."))
        #expect(store.balances(of: account.id).map(\.id) == [id])
        #expect(failing.revision == 0)

        failingModel.deleteBalance(id, date: date, undo: undo)
        #expect(undo.notice?.showsAction == true)
        #expect(failing.revision == 1)
        undo.perform()
        #expect(undo.notice?.showsAction == false)
        #expect(undo.notice?.title == String(localized: "Der Stand konnte nicht wiederhergestellt werden."))
        #expect(store.balances(of: account.id).isEmpty)
        #expect(failing.revision == 1)
        #expect(!container.mainContext.hasChanges)
    }
}
