import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct ChatDismissalTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let mode = VoiceModeMachine(language: .german, sendDelay: 2, silenceLimit: 30)

    @Test(arguments: ["", " ", "\t\n ", "\u{00a0}"])
    func emptyComposerClosesDirectly(draft: String) {
        #expect(ChatDismissal(draft: draft, dictation: nil, voiceMode: mode) == .close)
    }

    @Test(arguments: ["Frage", " \nÄnderung\n ", "👋"])
    func anyMessageRequiresConfirmation(draft: String) {
        #expect(ChatDismissal(draft: draft, dictation: nil, voiceMode: mode) == .confirmDiscard)
    }

    @Test func dictationProtectsLiveTextButIgnoresConsumedTranscript() {
        var dictation = DictationMachine(language: .german)
        _ = dictation.tapMicrophone(draft: "", explained: true, now: now)
        dictation.recordingStarted(now: now)
        #expect(ChatDismissal(draft: "", dictation: dictation, voiceMode: mode) == .close)
        dictation.received(final: "", volatile: "Heute", now: now)
        #expect(ChatDismissal(draft: "", dictation: dictation, voiceMode: mode) == .confirmDiscard)
        _ = dictation.finish()
        #expect(ChatDismissal(draft: "", dictation: dictation, voiceMode: mode) == .confirmDiscard)
        #expect(dictation.recognizerFinished(now: now) == [.fill("Heute")])
        #expect(ChatDismissal(draft: "Heute", dictation: dictation, voiceMode: mode) == .confirmDiscard)
        #expect(ChatDismissal(draft: "", dictation: dictation, voiceMode: mode) == .close)
    }

    @Test func dictationSendTakesPrecedenceUntilTheFinalResultArrives() {
        var dictation = DictationMachine(language: .german)
        _ = dictation.tapMicrophone(draft: "Bitte", explained: true, now: now)
        dictation.recordingStarted(now: now)
        dictation.received(final: "morgen", volatile: "", now: now)
        _ = dictation.send()
        #expect(ChatDismissal(draft: "Bitte", dictation: dictation, voiceMode: mode) == .waitForVoiceSend)
        #expect(dictation.recognizerFinished(now: now) == [.send("Bitte morgen")])
        #expect(ChatDismissal(draft: "", dictation: dictation, voiceMode: mode) == .close)
    }

    @Test func voiceCountdownCanReturnTextForEditingButSendingMustFinish() {
        var listening = mode
        _ = listening.start(now: now)
        listening.recordingStarted(now: now)
        listening.heard(final: "Morgen", volatile: "", now: now)
        _ = listening.tick(now: now + 1)
        #expect(ChatDismissal(draft: "", dictation: nil, voiceMode: listening) == .confirmDiscard)
        var reviewing = listening
        #expect(reviewing.end().contains(.moveToDraft("Morgen")))
        #expect(reviewing.tick(now: now + 3).isEmpty)

        _ = listening.tick(now: now + 3)
        #expect(ChatDismissal(draft: "", dictation: nil, voiceMode: listening) == .confirmDiscard)
        _ = listening.recognizerFinished(text: "Morgen", now: now + 3)
        #expect(ChatDismissal(draft: "", dictation: nil, voiceMode: listening) == .waitForVoiceSend)
        _ = listening.turnFinished(.answered(speech: "Gut", cards: .none), now: now + 4)
        #expect(ChatDismissal(draft: "", dictation: nil, voiceMode: listening) == .close)
    }
}
