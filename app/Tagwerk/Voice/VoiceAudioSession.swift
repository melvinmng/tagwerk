import AVFoundation
import Foundation
import Synchronization

/// What the shared audio session is used for at the moment.
enum VoiceAudioMode: Equatable, Sendable {
    /// Dictation: microphone only.
    case recording
    /// "Vorlesen" tapped: plays even with the ring/silent switch on, ducks other audio.
    case speakingExplicit
    /// Automatic reading: silent with the switch on, mixes with other audio.
    case speakingAutomatic
    /// Voice mode: one session for the whole conversation, recording and speaking take turns inside it.
    case conversation
    /// The alarm owns playback, including while its speech challenge borrows the microphone.
    case alarm, alarmWithSpeech

    var isAlarm: Bool { self == .alarm || self == .alarmWithSpeech }
}

/// The single owner of `AVAudioSession` for recording and reading aloud.
/// Recording wins: reading aloud never takes the session from a running recording, and a mode only ends
/// the session it activated itself. While the voice mode holds `.conversation`, recording and speaking
/// neither reconfigure nor end the session.
protocol VoiceAudioSession: AnyObject, Sendable {
    var currentMode: VoiceAudioMode? { get }
    func activate(_ mode: VoiceAudioMode) throws
    /// Deactivates only when `mode` is still the active one.
    func deactivate(_ mode: VoiceAudioMode)
}

extension VoiceAudioSession {
    var isRecording: Bool { currentMode == .recording }
}

final class SystemVoiceAudioSession: VoiceAudioSession, @unchecked Sendable {
    static let shared = SystemVoiceAudioSession()
    private let mode = Mutex<VoiceAudioMode?>(nil)

    var currentMode: VoiceAudioMode? { mode.withLock { $0 } }

    func activate(_ mode: VoiceAudioMode) throws {
        try self.mode.withLock { current in
            guard Self.reconfigures(requested: mode, current: current) else { return }
            try configure(mode)
            current = mode
        }
    }

    /// An alarm takes priority even over a conversation. Its speech challenge must not switch to record-only.
    static func reconfigures(requested: VoiceAudioMode, current: VoiceAudioMode?) -> Bool {
        if requested.isAlarm { return true }
        if current?.isAlarm == true { return false }
        return current != .conversation || requested == .conversation
    }

    func deactivate(_ mode: VoiceAudioMode) {
        self.mode.withLock { current in
            guard current == mode else { return }
            current = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func configure(_ mode: VoiceAudioMode) throws {
        let session = AVAudioSession.sharedInstance()
        switch mode {
        case .alarm:
            try session.setCategory(.playback, mode: .default)
        case .alarmWithSpeech:
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        case .recording:
            try session.setCategory(.record, mode: .measurement)
        case .speakingExplicit:
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        case .speakingAutomatic:
            try session.setCategory(.ambient, mode: .spokenAudio, options: [.mixWithOthers])
        case .conversation:
            // No echo cancellation: the microphone is off while Tagwerk speaks (plan voice-chat, stage 2).
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        }
        try session.setActive(true)
    }
}
