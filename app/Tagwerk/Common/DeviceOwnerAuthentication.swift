import Foundation
import LocalAuthentication

/// Checks that the person holding the phone is its owner: Face ID or Touch ID, then the device passcode.
protocol DeviceOwnerAuthenticating: Sendable {
    /// The device can check its owner: a passcode is set.
    func canAuthenticate() -> Bool
    /// What the device offers first, for the wording of the switch ("Mit Face ID schützen").
    func biometry() -> DeviceBiometry
    /// Face ID or Touch ID, then the device passcode. `false` when the user cancels or fails.
    func authenticate(reason: String) async -> Bool
}

enum DeviceBiometry: Sendable, Equatable {
    case faceID, touchID, opticID, none
}

/// The system check (`LocalAuthentication`, policy `deviceOwnerAuthentication`).
struct SystemDeviceOwnerAuthenticator: DeviceOwnerAuthenticating {
    func canAuthenticate() -> Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func biometry() -> DeviceBiometry {
        let context = LAContext()
        var error: NSError?
        // `biometryType` is only filled after a policy was evaluated for the biometric policy.
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { return .none }
        switch context.biometryType {
        case .faceID: return .faceID
        case .touchID: return .touchID
        case .opticID: return .opticID
        default: return .none
        }
    }

    func authenticate(reason: String) async -> Bool {
        let context = LAContext()
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

#if DEBUG && targetEnvironment(simulator)
/// Answers the checks with fixed results, for the UI tests (`UITestMode.lockAuthentication`). The simulator has no Face ID
/// prompt the tests could answer. The answers are used in turn, the last one repeats.
final class FixedDeviceOwnerAuthenticator: DeviceOwnerAuthenticating, @unchecked Sendable {
    private let answers: [Bool]
    private let lock = NSLock()
    private var next = 0

    init(answers: [Bool]) { self.answers = answers }

    func canAuthenticate() -> Bool { true }
    func biometry() -> DeviceBiometry { .faceID }
    func authenticate(reason: String) async -> Bool {
        lock.withLock {
            defer { next += 1 }
            return answers[min(next, answers.count - 1)]
        }
    }
}
#endif
