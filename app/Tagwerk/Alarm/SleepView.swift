import HealthBridge
import SwiftUI
import UIKit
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

@MainActor @Observable final class SleepSession {
    private static let startKey = "wake.sleepStart"
    static let pendingKey = "wake.pendingNight"
    private let defaults: UserDefaults
    private let now: () -> Date
    let history: SleepHistoryStore
    let healthSync: SleepHealthSync
    private(set) var start: Date?
    private(set) var nights: [Night] = []
    private(set) var historyError = false
    private(set) var revision = UUID()
    var error: String?
    var recording = false
    var sound = false
    private var pendingStart: UUID?
    var busy: Bool { pendingStart != nil }
    private var ownsAudio = false
    private var player: AVAudioPlayer?
    private var engine: AVAudioEngine?
    private var analyzer: SnoreAnalyzer?

    init(history: SleepHistoryStore, defaults: UserDefaults, now: @escaping () -> Date = Date.init,
         sleepHealth: (any SleepHealthStoring)? = nil) {
        healthSync = SleepHealthSync(health: sleepHealth, defaults: defaults, history: history)
        self.history = history
        self.defaults = defaults
        self.now = now
        // Restore only the timer. Audio requires a fresh, explicit session start.
        if let savedStart = defaults.object(forKey: Self.startKey) as? Date, savedStart <= now() {
            start = savedStart
        } else {
            defaults.removeObject(forKey: Self.startKey)
        }
        reloadHistory()
    }

    /// Never present a pending migration or a failed stop as an empty portable history.
    func requireCompleteHistory() throws {
        if defaults.object(forKey: Self.pendingKey) != nil || defaults.object(forKey: SleepHistoryStore.legacyKey) != nil {
            throw SleepHistoryStore.Failure.pendingMigration
        }
    }

    func reloadHistory(afterReplacement: Bool = false) {
        if afterReplacement { revision = UUID() }
        do {
            if let pending = defaults.object(forKey: Self.pendingKey) {
                guard let data = pending as? Data else { throw SleepHistoryStore.Failure.invalidData }
                let night = try JSONDecoder().decode(Night.self, from: data)
                guard night.isValid else { throw SleepHistoryStore.Failure.invalidData }
                if start == night.start {
                    defaults.removeObject(forKey: Self.startKey)
                    start = nil
                }
                try history.insert([night])
                defaults.removeObject(forKey: Self.pendingKey)
            }
            try history.migrate(defaults: defaults)
            nights = try history.nights()
            historyError = false
            healthSync.schedule()
        } catch {
            historyError = true
        }
    }

    private func updateHistory(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            nights = try history.nights()
            historyError = false
            return true
        } catch {
            historyError = true
            return false
        }
    }

    func delete(_ removed: [Night], undo: UndoCenter) {
        guard let first = removed.first, updateHistory({ try history.remove(removed) }) else { return }
        healthSync.setDeleted(true, for: removed)
        let title = first.start.formatted(date: .abbreviated, time: .shortened)
        undo.showDeletion(title) { [weak self, revision] in
            guard let self, self.revision == revision else { return }
            if self.updateHistory({ try self.history.insert(removed) }) { self.healthSync.setDeleted(false, for: removed) }
        }
    }

    func shorten(_ original: Night, to end: Date) -> SleepTrim? {
        var proposed = nights
        guard let trim = proposed.shorten(original, to: end),
              updateHistory({ try history.setEnd(of: original, to: end) }) else { return nil }
        healthSync.changedEnd(from: trim.original, to: trim.shortened)
        return trim
    }

    func undoTrim(_ trim: SleepTrim) {
        guard trim.restoredHistory(in: nights) != nil else { return }
        if updateHistory({ try history.setEnd(of: trim.shortened, to: trim.original.end) }) {
            healthSync.changedEnd(from: trim.shortened, to: trim.original)
        }
    }

    func begin(requestPermission: @MainActor () async -> Bool = { await AVAudioApplication.requestRecordPermission() }) async {
        guard start == nil, !busy, defaults.object(forKey: Self.pendingKey) == nil else { return }
        let request = UUID()
        pendingStart = request
        defer { if pendingStart == request { pendingStart = nil } }
        error = nil
        do {
            if recording {
                let permitted = await requestPermission()
                // An alarm may have ended this session while the permission prompt was open.
                guard pendingStart == request, !Task.isCancelled else { return }
                guard permitted else {
                    error = String(localized: "Mikrofon nicht verfügbar.")
                    return
                }
            }
            if recording || sound {
                let audio = AVAudioSession.sharedInstance()
                if recording { try audio.setCategory(.playAndRecord, options: [.defaultToSpeaker]) }
                else { try audio.setCategory(.playback) }
                try audio.setActive(true)
                ownsAudio = true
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
            let startedAt = now()
            defaults.set(startedAt, forKey: Self.startKey)
            start = startedAt
        } catch { stop(); self.error = error.localizedDescription }
    }

    func stop() {
        pendingStart = nil
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        player?.stop()
        if ownsAudio, SystemVoiceAudioSession.shared.currentMode?.isAlarm != true {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        ownsAudio = false
        if let start {
            // Stage only this stop until the save succeeds. A retry or relaunch must
            // keep the original UUID, end and analyzer count, even after an alarm.
            let night = Night(start: start, end: max(start, now()), snores: analyzer?.count,
                              timeZoneID: TimeZone.current.identifier)
            do {
                guard defaults.object(forKey: Self.pendingKey) == nil else { throw SleepHistoryStore.Failure.pendingMigration }
                let data = try JSONEncoder().encode(night)
                defaults.set(data, forKey: Self.pendingKey)
                guard defaults.data(forKey: Self.pendingKey) == data else { throw SleepHistoryStore.Failure.pendingMigration }
                healthSync.stageStop(night)
                defaults.removeObject(forKey: Self.startKey)
                self.start = nil
                reloadHistory()
            } catch {
                historyError = true
            }
        }
        player = nil
        engine = nil
        analyzer = nil
    }
}

struct SleepView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL
    @State private var editingNight: Night?

    var body: some View {
        @Bindable var session = environment.sleepSession
        let nights = session.nights
        let scale = max(43_200, nights.map(\.duration).max() ?? 0)
        Form {
            DaylightHeader(evening: true, title: String(localized: "Schlafzeit"),
                           detail: session.start == nil ? String(localized: "Bereit für die Nacht") : String(localized: "Zeitmessung läuft"))
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            Section {
                TimelineView(.everyMinute) { _ in
                    nextAlarm(at: .now)
                }
            } header: {
                Text("Nächste Weckzeit")
            }
            if session.historyError {
                Section {
                    SleepHistoryErrorView(session: session)
                }
            }
            Section {
                if let start = session.start {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(start, style: .timer).font(.largeTitle.bold()).monospacedDigit()
                        Text("Beginn: \(start.formatted(date: .abbreviated, time: .shortened))")
                            .font(.subheadline).foregroundStyle(.secondaryText)
                        if session.sound { Label("Regenrauschen", systemImage: "cloud.rain") }
                        if session.recording { Label("Schnarcherkennung aktiv", systemImage: "waveform") }
                    }
                    Button { session.stop() } label: {
                        Text("Aufzeichnung beenden")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .primaryFormAction().controlSize(.large)
                } else {
                    Toggle(isOn: $session.sound) {
                        Label {
                            WrappingTextLabel(text: String(localized: "Regenrauschen"))
                        } icon: { Image(systemName: "cloud.rain") }
                    }
                    .accessibilityLabel("Regenrauschen")
                    Toggle(isOn: $session.recording) {
                        Label {
                            WrappingTextLabel(text: String(localized: "Schnarchen erkennen"))
                        } icon: { Image(systemName: "waveform") }
                    }
                    .accessibilityLabel("Schnarchen erkennen")
                    if let error = session.error {
                        Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.redText)
                        if session.recording && AVAudioApplication.shared.recordPermission == .denied {
                            Button("Einstellungen öffnen") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }
                        }
                    }
                    Button {
                        Task {
                            guard WakeStore.shared.active == nil else { return }
                            await session.begin()
                        }
                    } label: {
                        HStack {
                            if session.busy { ProgressView() }
                            Text("Schlafzeit starten").fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, minHeight: 44)
                    }.primaryFormAction().controlSize(.large)
                        .disabled(session.historyError)
                }
            } footer: {
                WrappingTextLabel(
                    text: String(localized: "Misst die Zeit bis zum Beenden. Geräusche werden lokal ausgewertet. Es werden keine Tonaufnahmen gespeichert."),
                    style: .footnote, color: UIColor(Color.secondaryText)
                )
            }
            .disabled(session.busy)
            SleepHealthSection(sync: session.healthSync)
            if !nights.isEmpty {
                Section {
                    ForEach(nights) { night in
                        nightRow(night, scale: scale)
                            .groupedListRow()
                    }.onDelete { offsets in
                        let removed = offsets.compactMap { nights.indices.contains($0) ? nights[$0] : nil }
                        session.delete(removed, undo: environment.undo)
                    }
                    .disabled(session.historyError)
                } header: {
                    Text("Verlauf").foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("Schlaf")
        .sheet(item: $editingNight) { night in
            SleepEndEditor(night: night, session: session) { trim in
                let title = trim.original.start.formatted(date: .abbreviated, time: trim.original.timeStyle)
                let revision = session.revision
                var notice = UndoCenter.Notice(title: title) { [session] in
                    guard session.revision == revision else { return }
                    session.undoTrim(trim)
                }
                notice.caption = "Schlafzeit gekürzt"
                notice.symbol = "scissors"
                notice.actionHint = "Stellt das vorherige Ende der Schlafzeit wieder her"
                environment.undo.show(notice)
            }
            .modifier(UITestAppearance())
        }
        .onChange(of: session.recording) { _, _ in session.error = nil }
    }

    private func nextAlarm(at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch SleepAlarmPreview.current(in: WakeStore.shared, now: now) {
            case .warning(let warning):
                Label {
                    Text("Wecker prüfen").font(.headline)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                }
                .foregroundStyle(.orangeText)
                Text(warning.localizedDescription)
            case .scheduled(let date, let followUpTitle):
                if let followUpTitle {
                    Text(followUpTitle).font(.subheadline)
                }
                Text(date, format: .dateTime.day().month(.wide).year().hour().minute())
                    .font(.headline)
                    .monospacedDigit()
                Text(WakeFireText.remaining(date, now: now))
                    .font(.subheadline)
                    .foregroundStyle(.secondaryText)
            case .none:
                Text("Kein Alarm geplant")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sleep.nextAlarm")
    }

    private func nightRow(_ night: Night, scale: TimeInterval) -> some View {
        let sameDay = Calendar.current.isDate(night.start, inSameDayAs: night.end)
        let start = night.start.formatted(date: .abbreviated, time: night.timeStyle)
        let end = night.end.formatted(date: sameDay ? .omitted : .abbreviated, time: night.timeStyle)
        return VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                Text(night.formattedDuration)
                    .font(.title2.bold()).monospacedDigit()
                Text(verbatim: "\(start) – \(end)").font(.subheadline).foregroundStyle(.secondaryText)
                ProgressView(value: night.duration, total: scale)
                    .tint(.indigo).accessibilityHidden(true)
                if let count = night.snores {
                    Label("Mögliche Schnarchphasen: \(count) (ursprüngliche Aufzeichnung)", systemImage: "waveform")
                        .font(.footnote)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("sleep.night")
            if night.duration > 1 {
                Button {
                    editingNight = night
                } label: {
                    FormActionLabel("Schlafzeit kürzen", systemImage: "scissors")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityValue(Text(verbatim: start))
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }
}

struct SleepHistoryErrorView: View {
    let session: SleepSession

    var body: some View {
        WrappingTextLabel(text: String(localized: "Der Schlafverlauf konnte nicht geladen oder gespeichert werden."),
                          color: UIColor(Color.redText))
        Button { session.reloadHistory() } label: {
            Text("Erneut versuchen").fixedSize(horizontal: false, vertical: true).frame(minHeight: 44)
        }
    }
}
