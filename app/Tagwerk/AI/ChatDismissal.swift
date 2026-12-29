import Foundation
import TagwerkCore

/// Closing the sheet tears down voice input. A regular text send runs independently of the sheet.
enum ChatDismissal: Equatable {
    case close
    case confirmDiscard
    case waitForVoiceSend

    init(draft: String, dictation: DictationMachine?, voiceMode: VoiceModeMachine) {
        if dictation?.phase == .stopping(.send) || voiceMode.phase == .sending {
            self = .waitForVoiceSend
        } else if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !voiceMode.text.isEmpty {
            self = .confirmDiscard
        } else if let dictation {
            // The recognizer retains its last transcript even after the composer was cleared.
            switch dictation.phase {
            case .preparing, .recording, .stopping:
                self = dictation.displayText.isEmpty ? .close : .confirmDiscard
            case .idle, .explaining, .notice:
                self = .close
            }
        } else {
            self = .close
        }
    }
}
