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
}
