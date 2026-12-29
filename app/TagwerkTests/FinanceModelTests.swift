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
        let ids = addDemoAccounts()
        store.archive(ids["Depot"]!)
        #expect(model.netWorthCents == 2_185_018 - 1_421_000)
        // The oldest balance is now the one of two days ago.
        #expect(model.balancesDay == today.adding(days: -2, calendar: calendar))
        #expect(model.accountLines.map(\.name) == ["Girokonto", "Tagesgeld", "Studienkredit"])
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
        #expect(model.saveAccount(id: nil, name: "  Bausparer ", kind: .savings, countsAsLiquid: false, note: "Vertrag 2", firstBalanceCents: 123_456))
        let line = try #require(model.accountLines.first)
        #expect(line.name == "Bausparer" && !line.countsAsLiquid && line.balanceCents == 123_456 && line.balanceDay == today)
        #expect(store.account(line.id)?.note == "Vertrag 2")
        // An empty name is rejected and creates nothing.
        #expect(!model.saveAccount(id: nil, name: "  ", kind: .cash, countsAsLiquid: true, note: ""))
        #expect(model.accountLines.count == 1)
        // Changing keeps the balance.
        #expect(model.saveAccount(id: line.id, name: "Bausparer neu", kind: .savings, countsAsLiquid: true, note: ""))
        #expect(model.accountLines.first?.balanceCents == 123_456)
        #expect(model.accountLines.first?.name == "Bausparer neu")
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

        #expect(model.correctBalance(id: targetID, accountID: account.id, dayKey: dayKey, text: "−12,34", locale: locale))
        #expect(store.balance(targetID, accountID: account.id, dayKey: dayKey)?.amountCents == -1234)
        #expect(model.correctBalance(id: targetID, accountID: account.id, dayKey: dayKey, text: "0", locale: locale))

        let corrected = try #require(store.balance(targetID, accountID: account.id, dayKey: dayKey))
        #expect(corrected.amountCents == 0)
        #expect(corrected.createdAt == createdAt)
        #expect(store.balances(of: account.id).map(\.amountCents) == [200, 0, 100])
        #expect(store.latestBalance(of: account.id)?.id == later.id)
        #expect(store.balances(of: otherAccount.id).map(\.id) == [otherBalance.id])
        #expect(store.latestBalance(of: otherAccount.id)?.amountCents == 300)
    }

    @Test func correctBalance_rejectsMissingOrReplacedRecords() throws {
        settings.financeLockEnabled = false
        let account = try #require(store.addAccount(name: "Girokonto", kind: .checking))
        let removed = try #require(store.setBalance(accountID: account.id, day: today, cents: 100))
        let removedID = removed.id
        let dayKey = removed.dayKey
        store.deleteBalance(removedID)
        let revision = store.revision

        #expect(!model.correctBalance(id: removedID, accountID: account.id, dayKey: dayKey, text: "1"))
        #expect(store.balances(of: account.id).isEmpty)
        #expect(store.revision == revision)

        let replacement = try #require(store.setBalance(accountID: account.id, day: today, cents: 200))
        #expect(!model.correctBalance(id: removedID, accountID: account.id, dayKey: dayKey, text: "1"))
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
            #expect(!model.correctBalance(id: target.id, accountID: account.id, dayKey: target.dayKey, text: text, locale: locale))
        }
        lock.lockNow()
        #expect(lock.isConcealed)
        #expect(!model.correctBalance(id: target.id, accountID: account.id, dayKey: target.dayKey, text: "2", locale: locale))

        #expect(store.balances(of: account.id).map(\.amountCents) == [100])
        #expect(store.revision == revision)
    }

    @Test func deleteBalance_canBeRestored() throws {
        let ids = addDemoAccounts()
        store.setBalance(accountID: ids["Girokonto"]!, day: today, cents: 219_840)
        let newest = try #require(store.latestBalance(of: ids["Girokonto"]!))
        let deleted = try #require(model.deleteBalance(newest))
        #expect(store.latestBalance(of: ids["Girokonto"]!)?.amountCents == 234_018)
        model.restore(deleted)
        #expect(store.latestBalance(of: ids["Girokonto"]!)?.amountCents == 219_840)
        #expect(store.balances(of: ids["Girokonto"]!).count == 2)
    }
}
