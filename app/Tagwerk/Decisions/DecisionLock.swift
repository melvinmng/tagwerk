import Foundation
import Observation
import SwiftData

/// Separate device session. Losing the passcode never grants access to protected cards.
@MainActor
@Observable
final class DecisionLock {
    private let settings: AppSettings
    private let authenticator: any DeviceOwnerAuthenticating
    private var unlocked = false
    private(set) var checking = false
    private(set) var externalRevision = 0
    @ObservationIgnored private var generation = 0

    init(settings: AppSettings, authenticator: any DeviceOwnerAuthenticating) {
        self.settings = settings
        self.authenticator = authenticator
    }

    var moduleEnabled: Bool { settings.decisionsModuleEnabled }
    var enabled: Bool { settings.decisionLockEnabled }
    var canRead: Bool { moduleEnabled && (!enabled || unlocked) }

    /// Invalidate outstanding authentication and any views backed by the previous dataset.
    func externalChange() {
        lockNow()
        externalRevision &+= 1
    }

    func lockNow() {
        generation &+= 1
        unlocked = false
        checking = false
    }

    /// A preference change always requires a fresh check, even in an open session.
    func authenticate(settingProtectionTo newValue: Bool? = nil) async -> Bool {
        guard moduleEnabled, !checking, authenticator.canAuthenticate() else { return false }
        let attempt = generation
        checking = true
        let accepted = await authenticator.authenticate(reason: String(localized: "Tagwerk schützt damit deine Entscheidungen."))
        guard generation == attempt else { return false }
        checking = false
        guard accepted, !Task.isCancelled, moduleEnabled else { return false }
        if let newValue {
            guard let context = settings.modelContext else { return false }
            let previous = enabled
            settings.decisionLockEnabled = newValue
            do {
                try context.save()
            } catch {
                settings.decisionLockEnabled = previous
                return false
            }
        }
        unlocked = enabled
        return true
    }
}
