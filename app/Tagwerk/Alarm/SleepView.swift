import SwiftUI
import AVFoundation
@preconcurrency import SoundAnalysis

private final class SnoreAnalyzer: NSObject, SNResultsObserving, @unchecked Sendable {
    private let analyzer: SNAudioStreamAnalyzer
    private let lock = NSLock()
    private var last = -60.0
    private var episodes = 0
    var count: Int { lock.withLock { episodes } }

    init(format: AVAudioFormat) throws {
        analyzer = SNAudioStreamAnalyzer(format: format)
        super.init()
        try analyzer.add(SNClassifySoundRequest(classifierIdentifier: .version1), withObserver: self)
    }

    func process(_ buffer: AVAudioPCMBuffer, at position: AVAudioFramePosition) {
        analyzer.analyze(buffer, atAudioFramePosition: position)
    }

    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        guard let result = result as? SNClassificationResult,
              result.classifications.contains(where: { $0.identifier == "snoring" && $0.confidence >= 0.7 }) else { return }
        let time = result.timeRange.start.seconds
        lock.withLock {
            if time - last > 30 { episodes += 1 }
            last = time
        }
    }
}

private struct Night: Identifiable, Codable {
    var id = UUID()
    var start: Date
    var end: Date
    var snores: Int?
}

@MainActor @Observable private final class SleepSession {
    static let shared = SleepSession()
    var start: Date?
    var nights = UserDefaults.standard.data(forKey: "wake.nights").flatMap { try? JSONDecoder().decode([Night].self, from: $0) } ?? []
    var error: String?
    var recording = false
    var sound = false
    var busy = false
    private var player: AVAudioPlayer?
    private var engine: AVAudioEngine?
    private var analyzer: SnoreAnalyzer?

    func begin() async {
        guard start == nil, !busy else { return }
        busy = true
        defer { busy = false }
        error = nil
        do {
            if recording {
                guard await AVAudioApplication.requestRecordPermission() else {
                    error = String(localized: "Mikrofon nicht verfügbar.")
                    return
                }
            }
            if recording || sound {
                let audio = AVAudioSession.sharedInstance()
                if recording { try audio.setCategory(.playAndRecord, options: [.defaultToSpeaker]) }
                else { try audio.setCategory(.playback) }
                try audio.setActive(true)
            }
            if recording {
                let engine = AVAudioEngine()
                let node = engine.inputNode
                let format = node.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.fileReadUnknown) }
                let analyzer = try SnoreAnalyzer(format: format)
                self.analyzer = analyzer
                self.engine = engine
                try node.installAudioTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
                    analyzer.process(AVAudioPCMBuffer(copying: buffer), at: time.sampleTime)
                }
                try engine.start()
            }
            if sound, let url = Bundle.main.url(forResource: "Rain", withExtension: "wav") {
                let player = try AVAudioPlayer(contentsOf: url)
                player.numberOfLoops = -1
                player.volume = 0.25
                player.play()
                self.player = player
            }
            start = .now
        } catch { stop(); self.error = error.localizedDescription }
    }

    func stop() {
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        player?.stop()
        if engine != nil || player != nil { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        if let start {
            nights.insert(Night(start: start, end: .now, snores: analyzer?.count), at: 0)
            UserDefaults.standard.set(try? JSONEncoder().encode(nights), forKey: "wake.nights")
        }
        player = nil
        engine = nil
        analyzer = nil
        start = nil
    }
}

struct SleepView: View {
    static func endSession() { SleepSession.shared.stop() }
    var body: some View {
        @Bindable var session = SleepSession.shared
        let scale = max(43200, session.nights.map { $0.end.timeIntervalSince($0.start) }.max() ?? 0)
        Form {
            DaylightHeader(evening: true, title: String(localized: "Schlafzeit"),
                           detail: session.start == nil ? String(localized: "Bereit für die Nacht") : String(localized: "Aufzeichnung läuft"))
            Section {
                if let start = session.start {
                    Text(start, style: .timer).font(.largeTitle.bold()).monospacedDigit()
                    Button("Aufzeichnung beenden") { session.stop() }
                } else {
                    Toggle("Regenrauschen", isOn: $session.sound)
                    Toggle("Schnarchen erkennen", isOn: $session.recording)
                    Button("Schlafzeit starten") { Task { await session.begin() } }.buttonStyle(.borderedProminent).controlSize(.large).disabled(session.busy)
                }
                if let error = session.error { Text(error) }
            } footer: {
                Text("Misst die Zeit bis zum Beenden. Geräusche werden lokal ausgewertet. Es werden keine Tonaufnahmen gespeichert.")
            }
            Section("Verlauf") {
                ForEach(session.nights) { night in
                    VStack(alignment: .leading) {
                        Text(night.start.formatted())
                        let seconds = max(0, night.end.timeIntervalSince(night.start))
                        Text(Duration.seconds(seconds).formatted(.time(pattern: .hourMinute)))
                            .font(.title2.bold()).monospacedDigit()
                        ProgressView(value: seconds, total: scale)
                            .tint(.indigo).accessibilityHidden(true)
                        if let count = night.snores { Text("Mögliche Schnarchphasen: \(count)") }
                    }
                }.onDelete { offsets in
                    session.nights.remove(atOffsets: offsets)
                    UserDefaults.standard.set(try? JSONEncoder().encode(session.nights), forKey: "wake.nights")
                }
            }
        }.navigationTitle("Schlaf")
    }
}
