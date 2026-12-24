#if DEBUG && targetEnvironment(simulator)
@preconcurrency import AlarmKit
import Foundation
import Observation

/// Keep the alarm store, stop intent, presentation and playback clock in the UI tests.
/// Only the system registrations and speaker are simulated, even when an editor saves an enabled alarm.
@MainActor @Observable
final class UITestWakeSystem: WakeScheduling, WakeAudioOutput {
    static let shared = UITestWakeSystem()
    let authorized = true
    private var alarms: [UUID: WakeRegistration] = [:]
    private var preparingAt: Date?
    private var requestedRecovery = false
    private var simulateDecrease = false
    @ObservationIgnored private var volumeLowered: (@MainActor @Sendable (TimeInterval) -> Void)?
    private(set) var outputVolume: Float = 0.8
    var recoveryCleared: Bool { requestedRecovery && alarms.isEmpty }

    func makeStore() -> WakeStore {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        return WakeStore(file: file, system: self, output: self, clock: { self.preparingAt ?? .now })
    }

    func requestAccess() async throws -> Bool { true }
    func registrations() throws -> [UUID: WakeRegistration] { alarms }
    func schedule(_ ticket: WakeTicket, plan: WakePlan) async throws {
        if ticket.recovery == true { requestedRecovery = true }
        alarms[ticket.id] = WakeRegistration(schedule: try ticket.schedule(for: plan), state: .scheduled)
    }
    func cancel(_ id: UUID) throws { alarms.removeValue(forKey: id) }

    func observeVolume(_ lowered: @escaping @MainActor @Sendable (TimeInterval) -> Void) {
        volumeLowered = lowered
    }

    /// Drive the same observation as a hardware volume change, without changing the host's volume.
    func reduceVolumeDuringTyping() {
        guard simulateDecrease, let volumeLowered else { return }
        simulateDecrease = false
        outputVolume = 0.6
        volumeLowered(WakeRinger.timestamp())
    }

    func play(_ signal: WakeSignal, microphone: Bool) throws {}
    func reset() {}
    func stop() {
        volumeLowered = nil
        simulateDecrease = false
    }

    /// Save a single occurrence just before its minute, then deliver its stop through the app intent.
    func handOff(muted: Bool, typing: Bool = false) async throws {
        let date = Date.now
        let calendar = Calendar.current
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        var plan = WakePlan(time: minute, date: date)
        if typing { plan.options.steps = [WakeStep(kind: .typing, difficulty: 1)] }
        simulateDecrease = typing
        outputVolume = muted ? 0 : 0.8
        requestedRecovery = false
        preparingAt = WakePlan.at(minute, on: date, calendar: calendar).addingTimeInterval(-120)
        let saved = await WakeStore.shared.save(plan)
        preparingAt = nil
        guard saved, let id = alarms.keys.first else { throw WakeScheduleError.unconfirmed }
        alarms.removeValue(forKey: id)
        _ = try await WakeIntent(id).perform()
    }
}
#endif
