import Foundation
import SwiftData
import Testing
@testable import Tagwerk

/// The lock session of the finance area, with a device check the test controls (`FakeDeviceOwnerAuthenticator`).
@MainActor
struct FinanceLockTests {
    let container: ModelContainer
    let settings: AppSettings
    let authenticator = FakeDeviceOwnerAuthenticator()
    let lock: FinanceLock

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        lock = FinanceLock(settings: settings, authenticator: authenticator)
    }

    // MARK: Concealment

    @Test func concealed_whenEnabledAndPasscodeSet() {
        #expect(settings.financeLockEnabled)
        #expect(lock.isActive && lock.isConcealed && !lock.isUnlocked)
    }

    @Test func notConcealed_withoutPasscode_orWithSwitchOff() {
        authenticator.passcode = false
        lock.refresh()
        #expect(!lock.canAuthenticate && !lock.isActive && !lock.isConcealed)
        authenticator.passcode = true
        lock.refresh()
        #expect(lock.isConcealed)
        settings.financeLockEnabled = false
        #expect(!lock.isActive && !lock.isConcealed)
    }

    // MARK: Session

    @Test func unlock_opensUntilBackground() async {
        #expect(await lock.unlock())
        #expect(lock.isUnlocked && !lock.isConcealed)
        // Unlocked once: the next request does not ask again.
        #expect(await lock.unlock())
        #expect(authenticator.prompts == 1)
        lock.appDidEnterBackground()
        #expect(!lock.isUnlocked && lock.isConcealed)
        #expect(await lock.unlock())
        #expect(authenticator.prompts == 2)
    }

    @Test func failedCheck_staysLocked() async {
        authenticator.result = false
        #expect(!(await lock.unlock()))
        #expect(!lock.isUnlocked && lock.isConcealed)
    }

    @Test func unlock_withoutPasscode_isRefusedWithoutAPrompt() async {
        authenticator.passcode = false
        lock.refresh()
        #expect(!(await lock.unlock()))
        #expect(authenticator.prompts == 0)
    }

    @Test func secondRequest_waitsForTheFirstPrompt() async {
        authenticator.holds = true
        async let first = lock.unlock()
        // The second request comes while the first prompt is open.
        while authenticator.waitingCount == 0 { await Task.yield() }
        async let second = lock.unlock()
        for _ in 0..<20 { await Task.yield() }
        authenticator.release()
        let results = await [first, second]
        #expect(results == [true, true])
        #expect(authenticator.prompts == 1)
        #expect(lock.isUnlocked)
    }

    /// Locking while a prompt is open must not let the late answer open the session (the generation counter).
    @Test func lockNow_duringAPrompt_staysLocked() async {
        authenticator.holds = true
        async let result = lock.unlock()
        while authenticator.waitingCount == 0 { await Task.yield() }
        lock.lockNow()
        authenticator.release()
        #expect(await result == false)
        #expect(!lock.isUnlocked && lock.isConcealed)
        // The next request asks again.
        authenticator.holds = false
        #expect(await lock.unlock())
        #expect(authenticator.prompts == 2)
    }

    // MARK: Switch

    @Test func enable_withoutPasscode_isRefused() async {
        settings.financeLockEnabled = false
        authenticator.passcode = false
        #expect(!(await lock.setEnabled(true)))
        #expect(!settings.financeLockEnabled)
        #expect(authenticator.prompts == 0)
    }

    @Test func enable_asksOnce_andLeavesTheSessionOpen() async {
        settings.financeLockEnabled = false
        #expect(await lock.setEnabled(true))
        #expect(settings.financeLockEnabled && lock.isUnlocked)
        #expect(authenticator.prompts == 1)
        // A failed check keeps it off.
        lock.lockNow()
        settings.financeLockEnabled = false
        authenticator.result = false
        #expect(!(await lock.setEnabled(true)))
        #expect(!settings.financeLockEnabled)
    }

    @Test func disable_needsTheCheck() async {
        authenticator.result = false
        #expect(!(await lock.setEnabled(false)))
        #expect(settings.financeLockEnabled)
        authenticator.result = true
        #expect(await lock.setEnabled(false))
        #expect(!settings.financeLockEnabled && !lock.isConcealed && !lock.isUnlocked)
        // Without a passcode nothing is protected, so it can always be turned off.
        settings.financeLockEnabled = true
        authenticator.passcode = false
        let prompts = authenticator.prompts
        #expect(await lock.setEnabled(false))
        #expect(!settings.financeLockEnabled && authenticator.prompts == prompts)
    }

    @Test func switchingToTheCurrentValue_asksNothing() async {
        #expect(await lock.setEnabled(true))
        #expect(authenticator.prompts == 0)
    }

    // MARK: Separate sessions

    @Test func notesAndFinance_haveSeparateSessions() async {
        let notes = NoteLock(settings: settings, authenticator: authenticator)
        settings.noteLockEnabled = true
        // Notes unlocked: the finance area stays hidden.
        #expect(await notes.unlock(reason: "Test"))
        #expect(notes.isUnlocked && !lock.isUnlocked && lock.isConcealed)
        // And the other way round: locking the notes leaves an open finance session alone, and the reverse.
        #expect(await lock.unlock())
        notes.lockNow()
        #expect(lock.isUnlocked && !lock.isConcealed && !notes.isUnlocked)
        lock.lockNow()
        #expect(await notes.unlock(reason: "Test"))
        #expect(notes.isUnlocked && lock.isConcealed)
        // Finance first, notes closed.
        notes.lockNow()
        #expect(await lock.unlock())
        #expect(lock.isUnlocked && !notes.isUnlocked)
    }
}
