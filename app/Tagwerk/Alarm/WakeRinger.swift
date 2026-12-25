import Foundation
import Observation

@MainActor @Observable
final class WakeRinger {
    enum Status: Equatable {
        case ready, unavailable, interrupted, zeroVolume
    }

    private let output: (any WakeAudioOutput)?
    private let now: () -> TimeInterval
    private var started: TimeInterval = 0
    private var options = WakeOptions()
    private var runID: UUID?
    private var microphone = false
    private var previousVolume: Float?
    private var resumeAt: TimeInterval?
    private var lastResume: TimeInterval?
    private var interrupted = false
    @ObservationIgnored private var updating = false
    private var status: Status?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var onStatus: ((Status) -> Void)?
    private(set) var stage = 1
    private(set) var remaining: TimeInterval = 0
    var quiet: Bool { remaining > 0 }
    var problem: Status? { status == .ready ? nil : status }

    init(output: (any WakeAudioOutput)?, now: @escaping () -> TimeInterval = WakeRinger.timestamp) {
        self.output = output
        self.now = now
    }

    // Count elapsed time through a screen lock, independent of changes to the wall clock.
    nonisolated static func timestamp() -> TimeInterval {
        let duration = origin.duration(to: ContinuousClock.now).components
        return Double(duration.seconds) + Double(duration.attoseconds) / 1e18
    }
    private nonisolated static let origin = ContinuousClock.now

    func start(_ run: WakeRun, microphone: Bool, statusChanged: @escaping (Status) -> Void) {
        guard runID != run.id else { setMicrophone(microphone); return }
        stop()
        runID = run.id
        self.microphone = microphone
        options = run.plan.options
        onStatus = statusChanged
        let date = Date.now
        let delay = run.quietUntil.map { min(WakeSignal.quietDuration, max(0, $0.timeIntervalSince(date))) } ?? 0
        started = now() - max(0, run.beganAt.map { date.timeIntervalSince($0) } ?? 0)
        if delay > 0 { resumeAt = now() + delay }
        tick()
        let id = run.id
        output?.observeVolume { [weak self] observedAt in
            guard let self, self.runID == id, !self.interrupted, self.resumeAt == nil else { return }
            if let lastResume = self.lastResume, observedAt <= lastResume { return }
            self.resumeAt = observedAt + WakeSignal.quietDuration
            self.tick()
        }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(125)) } catch { break }
                guard let self, self.runID == id else { break }
                self.tick()
            }
        }
    }

    func setMicrophone(_ enabled: Bool) {
        guard runID != nil, microphone != enabled else { return }
        microphone = enabled
        previousVolume = nil
        tick()
    }

    func silenceBriefly() {
        guard runID != nil, resumeAt == nil else { return }
        resumeAt = now() + WakeSignal.quietDuration
        tick()
    }

    func resume() {
        lastResume = now()
        resumeAt = nil
        previousVolume = nil
        tick()
    }

    func interruption(began: Bool) {
        interrupted = began
        previousVolume = nil
        if !began { output?.reset() }
        tick()
    }

    func routeChanged() {
        // A headset and the speaker can remember different volumes.
        previousVolume = nil
        tick()
    }

    func tick() {
        guard runID != nil, !updating else { return }
        updating = true
        defer { updating = false }
        let time = now()
        if let output, !interrupted {
            let volume = output.outputVolume
            // iOS reports the changed volume, not which key or control changed it.
            if let previousVolume, volume < previousVolume - 0.001, resumeAt == nil {
                resumeAt = time + WakeSignal.quietDuration
            }
            previousVolume = volume
        }
        // Consume any change since the preceding sample within the existing pause.
        // Expiring first could turn its final 125 ms into another five seconds.
        if let deadline = resumeAt, time >= deadline {
            resumeAt = nil
            lastResume = time
        }
        let left = max(0, (resumeAt ?? time) - time)
        if left != remaining { remaining = left }
        let signal = WakeSignal(options: options, elapsed: time - started, quiet: quiet)
        if stage != signal.stage { stage = signal.stage }
        guard let output else { return } // Silent challenge preview.
        if interrupted { report(.interrupted); return }
        do {
            do {
                try output.play(signal, microphone: microphone)
            } catch where microphone {
                // A failed recording route must not suspend an otherwise playable alarm.
                // Keep playback stable until the next speech step requests the input again.
                try output.play(signal, microphone: false)
                microphone = false
            }
            previousVolume = output.outputVolume
            report(output.outputVolume > 0 ? .ready : .zeroVolume)
        } catch {
            report(.unavailable)
        }
    }

    private func report(_ value: Status) {
        guard status != value else { return }
        status = value
        onStatus?(value)
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
        onStatus = nil
        if runID != nil { output?.stop() }
        runID = nil
        interrupted = false
        resumeAt = nil
        lastResume = nil
        previousVolume = nil
        status = nil
        remaining = 0
    }
}
