import AVFoundation
import Foundation

/// A run has one clock, independent of the number of tasks, sheets or interruptions.
struct WakeSignal: Equatable {
    static let stageDuration: TimeInterval = 6
    static let quietDuration: TimeInterval = 5
    let resource: String
    let offset: TimeInterval
    let level: Float
    let stage: Int
    let speed: Float

    init(options: WakeOptions, elapsed: TimeInterval, quiet: Bool) {
        let age = max(elapsed, 0)
        let peak = age >= Self.stageDuration * 3
        resource = peak ? "Pulse" : (options.tone.resource ?? "Rise")
        offset = peak ? age.truncatingRemainder(dividingBy: Self.stageDuration) : age
        stage = Int(min(3, age / Self.stageDuration)) + 1
        let initial = min(1, max(0.1, options.volume))
        let gain = options.boost ? initial + (1 - initial) * min(1, age / 30) : initial
        level = quiet ? 0 : Float(gain)
        speed = 1 + Float(min(1, max(0, (age - 24) / 36))) * 0.25
    }
}

@MainActor
protocol WakeAudioOutput: AnyObject {
    var outputVolume: Float { get }
    func observeVolume(_ lowered: @escaping @MainActor @Sendable () -> Void)
    func play(_ signal: WakeSignal, microphone: Bool) throws
    func reset()
    func stop()
}

@MainActor
final class AlarmAudioOutput: WakeAudioOutput {
    private let session = SystemVoiceAudioSession.shared
    private var observation: NSKeyValueObservation?
    private var mode: VoiceAudioMode?
    private var player: AVAudioPlayer?
    private var resource: String?
    var outputVolume: Float {
        let session = AVAudioSession.sharedInstance()
        return session.isOutputMuted ? 0 : session.outputVolume
    }

    func observeVolume(_ lowered: @escaping @MainActor @Sendable () -> Void) {
        let session = AVAudioSession.sharedInstance()
        observation = session.observe(\.outputVolume, options: [.old, .new]) { _, change in
            guard let before = change.oldValue, let after = change.newValue, after < before else { return }
            Task { @MainActor in lowered() }
        }
    }

    func play(_ signal: WakeSignal, microphone: Bool) throws {
        let requested: VoiceAudioMode = microphone ? .alarmWithSpeech : .alarm
        if mode != requested || session.currentMode != requested || player?.isPlaying != true {
            try session.activate(requested)
            mode = requested
        }
        if let player, player.isPlaying, resource == signal.resource {
            if player.volume != signal.level { player.volume = signal.level }
            if player.rate != signal.speed { player.rate = signal.speed }
            return
        }
        // Never stop a working loop before its replacement is playing.
        if let url = Bundle.main.url(forResource: signal.resource, withExtension: "wav"),
           let next = try? AVAudioPlayer(contentsOf: url), start(next, signal: signal) { return }
        let backup = try AVAudioPlayer(data: Self.backupTone)
        guard start(backup, signal: signal) else { throw CocoaError(.fileReadUnknown) }
    }

    private func start(_ next: AVAudioPlayer, signal: WakeSignal) -> Bool {
        next.enableRate = true
        next.rate = signal.speed
        next.volume = signal.level
        next.numberOfLoops = -1
        if next.duration > signal.offset { next.currentTime = signal.offset }
        guard next.prepareToPlay(), next.play(), next.isPlaying else {
            next.stop()
            return false
        }
        player?.stop()
        player = next
        resource = signal.resource
        return true
    }

    func reset() {
        player?.stop()
        player = nil
        resource = nil
    }

    func stop() {
        observation?.invalidate()
        observation = nil
        reset()
        if let mode { session.deactivate(mode) }
        mode = nil
    }

    /// The backup is independent of every resource in the app bundle.
    static let backupTone: Data = {
        let rate = 22_050
        let length = rate / 6
        var samples = [Int16]()
        for frequency in [880.0, 1318.51, 987.77, 1318.51] {
            for index in 0..<length {
                let ramp = min(1.0, Double(index) / 125, Double(length - 1 - index) / 270)
                let phase = Double(index) * 2 * Double.pi * frequency / Double(rate)
                samples.append(Int16(21_000 * ramp * sin(phase)))
            }
        }
        return VoiceDiagnostics.wav(samples: samples, sampleRate: rate)
    }()
}
