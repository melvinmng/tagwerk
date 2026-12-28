import Foundation
import Observation

/// The lock session of the finance area (FM9b): one unlock opens every finance page until the app goes to the background or the
/// area is locked by hand. It hides content and is independent of the lock of the notes: unlocking one does not open the other.
/// The check is the device owner check shared with the notes (`DeviceOwnerAuthenticating`).
@MainActor
@Observable
final class FinanceLock {
    private(set) var isUnlocked = false
    /// The device has a passcode; read again when the app becomes active (`refresh()`).
    private(set) var canAuthenticate: Bool
    private(set) var biometry: DeviceBiometry

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let authenticator: any DeviceOwnerAuthenticating
    /// Incremented whenever the session closes, so an in-flight prompt cannot unlock a closed session.
    @ObservationIgnored private var lockGeneration = 0
    /// The check that runs right now; a second request waits for it instead of asking again.
    @ObservationIgnored private var pending: Task<Bool, Never>?
    @ObservationIgnored var onSessionChange: (() -> Void)?

    init(settings: AppSettings, authenticator: any DeviceOwnerAuthenticating) {
        self.settings = settings
        self.authenticator = authenticator
        canAuthenticate = authenticator.canAuthenticate()
        biometry = authenticator.biometry()
    }

    /// The switch is on and the device can check its owner: the area is protected.
    var isActive: Bool { settings.financeLockEnabled && canAuthenticate }

    /// Protected and not unlocked: the area shows the lock screen and no figure, title or count.
    var isConcealed: Bool { isActive && !isUnlocked }

    /// Reads the passcode state again (it may have changed in the iOS settings).
    func refresh() {
        let previous = canAuthenticate
        canAuthenticate = authenticator.canAuthenticate()
        biometry = authenticator.biometry()
        if previous != canAuthenticate { onSessionChange?() }
    }

    // MARK: Session

    /// Asks once; a second call while a prompt is open waits for the first. `true` when the session is open afterwards.
    func unlock(reason: String = FinanceLock.reason) async -> Bool {
        if isUnlocked { return true }
        guard canAuthenticate else { return false }
        if let pending { return await pending.value }
        let generation = lockGeneration
        let task = Task { [authenticator] in
            let succeeded = await authenticator.authenticate(reason: reason)
            guard succeeded, !Task.isCancelled, self.lockGeneration == generation else { return false }
            self.isUnlocked = true
            self.onSessionChange?()
            return true
        }
        pending = task
        let succeeded = await task.value
        if lockGeneration == generation { pending = nil }
        return succeeded
    }

    /// Closes the session; a prompt that is still open cannot open it afterwards.
    func lockNow() {
        lockGeneration &+= 1
        pending?.cancel()
        pending = nil
        isUnlocked = false
        onSessionChange?()
    }

    /// The app went to the background: everything is closed again.
    func appDidEnterBackground() {
        lockNow()
    }

    // MARK: Settings

    /// Turning the protection on asks once and leaves the session open; turning it off asks too. Without a device passcode
    /// nothing can be protected, so it cannot be turned on; it can always be turned off then, because nothing is protected anyway.
    func setEnabled(_ enabled: Bool) async -> Bool {
        guard enabled != settings.financeLockEnabled else { return true }
        refresh()
        if enabled {
            guard canAuthenticate, await unlock() else { return false }
            settings.financeLockEnabled = true
            return true
        }
        if canAuthenticate, !(await unlock()) { return false }
        settings.financeLockEnabled = false
        lockNow()
        return true
    }

    /// The reason the system prompt shows.
    static var reason: String { String(localized: "Tagwerk entsperrt damit den Bereich Finanzen.") }
}
