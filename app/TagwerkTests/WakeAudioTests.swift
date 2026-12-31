import AVFoundation
import Foundation
import SwiftData
import Testing
@testable import Tagwerk

@MainActor
private final class WakeTestAudio: WakeAudioOutput {
    var time: TimeInterval = 0
    var outputVolume: Float = 0.8
    var fail = false
    var rejectMicrophone = false
    var requestedInputs: [Bool] = []
    var signals: [WakeSignal] = []
    var microphones: [Bool] = []
    var resets = 0
    var stops = 0
    var lowered: (@MainActor @Sendable (TimeInterval) -> Void)?

    func observeVolume(_ lowered: @escaping @MainActor @Sendable (TimeInterval) -> Void) {
        self.lowered = lowered
    }

    func play(_ signal: WakeSignal, microphone: Bool) throws {
        requestedInputs.append(microphone)
        if fail || (microphone && rejectMicrophone) { throw CocoaError(.fileReadUnknown) }
        signals.append(signal)
        microphones.append(microphone)
    }
    func reset() { resets += 1 }
    func stop() { stops += 1 }
}

@MainActor
struct WakeAudioTests {
    @Test func sleepTimerSurvivesRelaunchAndSavesOneNightWhenStopped() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        let session = SleepSession(history: history, defaults: defaults)
        #expect(session.start == nil)
        await session.begin()
        let start = try #require(session.start)
        #expect(defaults.object(forKey: "wake.sleepStart") as? Date == start)
        #expect(defaults.data(forKey: "wake.nights") == nil)

        let restored = SleepSession(history: history, defaults: defaults)
        #expect(restored.start == start)
        #expect(!restored.recording)
        #expect(!restored.sound)
        #expect(!restored.busy)
        restored.recording = true
        await restored.begin {
            Issue.record("An active sleep timer cannot request microphone permission.")
            return false
        }
        #expect(restored.start == start)

        restored.stop()
        restored.stop()
        #expect(restored.start == nil)
        #expect(defaults.object(forKey: "wake.sleepStart") == nil)
        #expect(SleepSession(history: history, defaults: defaults).start == nil)
        #expect(defaults.object(forKey: "wake.nights") == nil)
        #expect(defaults.object(forKey: "wake.pendingNight") == nil)
        let nights = try history.nights()
        #expect(nights == restored.nights)
        #expect(nights.first?.timeZoneID == TimeZone.current.identifier)
        try #require(nights.count == 1)
        #expect(nights[0].start == start)
        #expect(nights[0].end >= start)
        #expect(nights[0].snores == nil)
    }

    @Test func firingTheScheduledAlarmStopsTheRestoredTimerExactlyOnce() async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        let file = URL.temporaryDirectory.appending(path: suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        let container = try ModelContainerFactory.make(inMemory: true)
        let start = try #require(Calendar.current.date(from: DateComponents(year: 2027, month: 4, day: 19, hour: 5)))
        let fire = start.addingTimeInterval(3600)
        let system = WakeTestScheduler()
        let store = WakeStore(file: file, system: system, output: WakeTestAudio(), clock: { start })
        try #require(await store.save(WakePlan(time: 360, date: start)))
        let ticket = try #require(system.writes.first)
        let history = SleepHistoryStore(context: container.mainContext)
        defaults.set(start, forKey: "wake.sleepStart")
        let session = SleepSession(history: history, defaults: defaults, now: { fire })
        let atWake = WakeStore(file: file, system: system, output: WakeTestAudio(), clock: { fire })
        atWake.sleepSession = session
        system.live.removeValue(forKey: ticket.id)
        await atWake.begin(ticket.id)
        await atWake.begin(ticket.id)
        #expect(atWake.active != nil)
        #expect(session.start == nil)
        #expect(session.nights.count == 1)
        #expect(session.nights.first?.duration == 3600)
        #expect(try history.nights() == session.nights)
        #expect(defaults.object(forKey: "wake.nights") == nil)
    }

    @Test func aFutureSleepStartIsDiscardedWithoutSavingANight() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Date.now.addingTimeInterval(3600), forKey: "wake.sleepStart")

        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        let session = SleepSession(history: history, defaults: defaults)
        #expect(session.start == nil)
        #expect(defaults.object(forKey: "wake.sleepStart") == nil)
        session.stop()
        #expect(defaults.data(forKey: "wake.nights") == nil)
    }

    @Test(arguments: [true, false])
    func endingSleepCancelsAPendingMicrophoneRequest(granted: Bool) async throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let container = try ModelContainerFactory.make(inMemory: true)
        let history = SleepHistoryStore(context: container.mainContext)
        let session = SleepSession(history: history, defaults: defaults)
        session.recording = true
        await session.begin {
            #expect(session.busy)
            session.stop()
            // No audio device should be used even if a stale permission result gets through.
            session.recording = false
            return granted
        }
        #expect(!session.busy)
        #expect(session.error == nil)
        #expect(session.start == nil)
        #expect(defaults.object(forKey: "wake.sleepStart") == nil)
        #expect(defaults.data(forKey: "wake.nights") == nil)
    }

    @Test func standardTonesAreAudibleFromTheFirstNoteAndGrowStrongerInEveryStage() throws {
        for resource in ["Rise", "Dawn", "Pulse"] {
            let url = try #require(Bundle.main.url(forResource: resource, withExtension: "wav"))
            let file = try AVAudioFile(forReading: url)
            #expect(file.fileFormat.channelCount == 1)
            let rate = file.processingFormat.sampleRate
            let count = AVAudioFrameCount(file.length)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count))
            try file.read(into: buffer)
            let samples = try #require(buffer.floatChannelData?[0])
            let stage = Int(rate * WakeSignal.stageDuration)
            let stages = resource == "Pulse" ? 1 : 4
            try #require(Int(buffer.frameLength) == stage * stages)
            var previous: Float = 0
            for index in 0..<stages {
                var energy: Float = 0
                var initialPeak: Float = 0
                var peak: Float = 0
                for offset in 0..<stage {
                    let sample = samples[stage * index + offset]
                    energy += sample * sample
                    peak = max(peak, abs(sample))
                    if offset < Int(rate * 0.03) { initialPeak = max(initialPeak, abs(sample)) }
                }
                let rms = sqrt(energy / Float(stage))
                #expect(initialPeak > 0.25)
                #expect(peak < 1)
                #expect(rms > previous)
                previous = rms
            }
        }
        let backupData = try #require(AlarmAudioOutput.backupTone)
        let backup = try AVAudioPlayer(data: backupData)
        #expect(abs(backup.duration - 3) < 0.01)
        #expect(backup.numberOfChannels == 1)
    }

    @Test func escalationNeverDropsAtALoopBoundaryOrAfterAnInterruption() {
        let options = WakeOptions(boost: true, volume: 0.4)
        var previous: Float = 0
        for second in 0...120 {
            let signal = WakeSignal(options: options, elapsed: Double(second), quiet: false)
            #expect(signal.level >= previous)
            #expect(signal.level <= 1)
            #expect(signal.stage == min(4, second / 6 + 1))
            if second >= 18 {
                #expect(signal.resource == "Pulse")
                #expect(signal.offset < WakeSignal.stageDuration)
            }
            if second >= 30 { #expect(signal.level == 1) }
            previous = signal.level
        }
        let late = WakeSignal(options: options, elapsed: 3600, quiet: false)
        #expect(late.level == 1 && late.stage == 4 && late.speed == 1.25)
        #expect(WakeSignal(options: options, elapsed: 3600, quiet: true).level == 0)
        let fixed = WakeOptions(boost: false, volume: 0.5, sound: 1)
        #expect(WakeSignal(options: fixed, elapsed: 0, quiet: false).resource == "Dawn")
        #expect(WakeSignal(options: fixed, elapsed: 120, quiet: false).level == 0.5)
        #expect(WakeOptions(sound: 2).tone.resource == nil)
    }

    @Test func loweringVolumeGivesExactlyOneFiveSecondPauseEvenOnRepeatedPresses() throws {
        let audio = WakeTestAudio()
        let ringer = WakeRinger(output: audio, now: { audio.time })
        let run = WakeRun(plan: WakePlan())
        ringer.start(run, microphone: false) { _ in }
        defer { ringer.stop() }
        #expect((audio.signals.last?.level ?? 0) > 0)
        audio.time = 7
        audio.outputVolume = 0.7
        ringer.tick()
        #expect(ringer.remaining == 5)
        #expect(audio.signals.last?.level == 0)
        audio.time = 9
        ringer.silenceBriefly()
        audio.outputVolume = 0.6
        ringer.tick()
        #expect(ringer.remaining == 3)
        audio.time = 11.99
        ringer.tick()
        #expect(ringer.quiet)
        audio.time = 12
        ringer.tick()
        #expect(!ringer.quiet)
        #expect(ringer.stage == 3)
        #expect((audio.signals.last?.level ?? 0) > 0)
        audio.time = 13
        audio.outputVolume = 0.8
        ringer.tick()
        #expect(!ringer.quiet)
        ringer.silenceBriefly()
        #expect(ringer.quiet)
        ringer.resume()
        #expect(!ringer.quiet)
    }

    @Test func lateVolumeNotificationsCannotRestartAnExpiredOrCancelledPause() throws {
        let audio = WakeTestAudio()
        let ringer = WakeRinger(output: audio, now: { audio.time })
        ringer.start(WakeRun(plan: WakePlan()), microphone: false) { _ in }
        defer { ringer.stop() }
        let lowered = try #require(audio.lowered)

        ringer.silenceBriefly()
        audio.time = 4.99
        audio.outputVolume = 0.6
        // Both the next poll and the notification arrive after the deadline.
        audio.time = 5.01
        ringer.tick()
        #expect(!ringer.quiet)
        lowered(4.99)
        #expect(!ringer.quiet)
        #expect((audio.signals.last?.level ?? 0) > 0)

        audio.time = 7
        audio.outputVolume = 0.5
        lowered(7)
        #expect(ringer.remaining == 5)
        audio.time = 8
        audio.outputVolume = 0.4
        ringer.resume()
        lowered(7.99)
        #expect(!ringer.quiet)
        #expect((audio.signals.last?.level ?? 0) > 0)

        // A later, separate press must still pause the same run.
        audio.time = 9.25
        audio.outputVolume = 0.3
        lowered(9)
        #expect(ringer.remaining == 4.75)
    }

    @Test func anImmediateVolumeChangeCannotMuteAnotherAlarmAfterCompletion() throws {
        let audio = WakeTestAudio()
        let ringer = WakeRinger(output: audio, now: { audio.time })
        ringer.start(WakeRun(plan: WakePlan()), microphone: false) { _ in }
        let lowered = try #require(audio.lowered)
        lowered(audio.time)
        #expect(ringer.remaining == 5)
        audio.time = 3
        lowered(audio.time)
        ringer.tick()
        #expect(ringer.remaining == 2)
        ringer.stop()
        ringer.start(WakeRun(plan: WakePlan()), microphone: false) { _ in }
        defer { ringer.stop() }
        lowered(audio.time)
        #expect(!ringer.quiet)
    }

    @Test func microphoneCameraAndReappearingViewsPreserveOnePlaybackClock() {
        let audio = WakeTestAudio()
        let ringer = WakeRinger(output: audio, now: { audio.time })
        let run = WakeRun(plan: WakePlan(options: WakeOptions(steps: [WakeStep(kind: .beat)])))
        ringer.start(run, microphone: true) { _ in }
        #expect(audio.microphones == [true])
        audio.time = 15
        ringer.setMicrophone(false)
        #expect(audio.signals.last?.stage == 3)
        audio.time = 26
        ringer.start(run, microphone: true) { _ in }
        #expect(audio.signals.last?.resource == "Pulse")
        #expect(audio.microphones == [true, false, true])
        #expect(audio.stops == 0)
        ringer.stop()
        ringer.tick()
        #expect(audio.stops == 1)
        #expect(audio.signals.count == 3)
    }

    @Test func unavailableMicrophoneFallsBackToPlaybackWithoutRestartingTheAlarm() {
        let audio = WakeTestAudio()
        let ringer = WakeRinger(output: audio, now: { audio.time })
        defer { ringer.stop() }
        var statuses: [WakeRinger.Status] = []
        audio.rejectMicrophone = true
        ringer.start(WakeRun(plan: WakePlan()), microphone: true) { statuses.append($0) }
        #expect(audio.requestedInputs == [true, false])
        #expect((audio.signals.last?.level ?? 0) > 0)
        audio.time = 19
        ringer.tick()
        #expect(audio.requestedInputs == [true, false, false])
        #expect(audio.signals.last?.stage == 4)
        audio.rejectMicrophone = false
        ringer.setMicrophone(false)
        ringer.setMicrophone(true)
        #expect(audio.microphones.last == true)
        #expect(audio.signals.last?.stage == 4)
        #expect(statuses == [.ready])
    }

    @Test func playbackFailureInterruptionAndZeroVolumeAreReportedAndRetried() {
        let audio = WakeTestAudio()
        let ringer = WakeRinger(output: audio, now: { audio.time })
        var statuses: [WakeRinger.Status] = []
        audio.fail = true
        ringer.start(WakeRun(plan: WakePlan()), microphone: false) { statuses.append($0) }
        defer { ringer.stop() }
        ringer.tick()
        #expect(statuses == [.unavailable])
        audio.fail = false
        audio.time = 2
        ringer.tick()
        ringer.interruption(began: true)
        audio.time = 50
        ringer.tick()
        #expect(audio.signals.count == 1)
        ringer.interruption(began: false)
        #expect(audio.resets == 1)
        #expect(audio.signals.last?.stage == 4)
        audio.outputVolume = 0
        ringer.tick()
        #expect(ringer.quiet)
        audio.time = 56
        ringer.tick()
        #expect(!ringer.quiet)
        #expect(ringer.problem == .zeroVolume)
        audio.outputVolume = 0.5
        ringer.tick()
        #expect(statuses == [.unavailable, .ready, .interrupted, .ready, .zeroVolume, .ready])
        #expect(ringer.problem == nil)
    }

    @Test func speechCannotStealAlarmPlayback() {
        for mode in [VoiceAudioMode.alarm, .alarmWithSpeech] {
            #expect(SystemVoiceAudioSession.reconfigures(requested: mode, current: .conversation))
            #expect(!SystemVoiceAudioSession.reconfigures(requested: .recording, current: mode))
            #expect(!SystemVoiceAudioSession.reconfigures(requested: .speakingAutomatic, current: mode))
            #expect(!SystemVoiceAudioSession.reconfigures(requested: .conversation, current: mode))
        }
        #expect(SystemVoiceAudioSession.reconfigures(requested: .alarmWithSpeech, current: .alarm))
    }
}
