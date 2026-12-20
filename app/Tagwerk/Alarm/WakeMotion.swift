import SwiftUI
@preconcurrency import CoreMotion
import TagwerkCore

struct MotionCounter {
    var count = 0
    private var last = -10.0
    private var down: Double?

    mutating func record(vertical: Double, force: Double, time: Double, squat: Bool) {
        if squat {
            if let start = down {
                if time - start > 4 { down = nil }
                else if vertical > 0.12 && time - start > 0.45 {
                    count += 1
                    last = time
                    down = nil
                }
            } else if vertical < -0.12 && time - last > 0.65 { down = time }
        } else if force > 1.15 && time - last > 0.32 {
            count += 1
            last = time
        }
    }
}

struct WakeMotion: View {
    let step: WakeStep
    let pass: () -> Void
    @State private var manager = CMMotionManager()
    @State private var pedometer = CMPedometer()
    @State private var count = 0
    @State private var unavailable = false
    private var goal: Int { step.difficulty * (step.kind == .steps ? 10 : step.kind == .shake ? 4 : 2) }

    var body: some View {
        VStack {
            Text("\(count) von \(goal)").font(.title)
            ProgressView(value: Double(min(count, goal)), total: Double(goal))
            if step.kind == .squat { Text("Halte das iPhone vor der Brust und bewege dich langsam.") }
            if unavailable { Text("Sensor nicht verfügbar.") }
        }
        .onChange(of: count) { old, new in if old < goal && new >= goal { pass() } }
        .task {
            if step.kind == .steps {
                pedometer.startUpdates(from: .now) { data, _ in
                    let value = data?.numberOfSteps.intValue
                    Task { @MainActor in
                        if let value { count = value } else { unavailable = true }
                    }
                }
                return
            }
            guard manager.isDeviceMotionAvailable else { unavailable = true; return }
            manager.deviceMotionUpdateInterval = 0.04
            manager.startDeviceMotionUpdates()
            defer { manager.stopDeviceMotionUpdates() }
            var counter = MotionCounter()
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
                guard let reading = manager.deviceMotion else { continue }
                let a = reading.userAcceleration
                let g = reading.gravity
                counter.record(vertical: -(a.x*g.x + a.y*g.y + a.z*g.z),
                               force: sqrt(a.x*a.x + a.y*a.y + a.z*a.z),
                               time: reading.timestamp, squat: step.kind == .squat)
                count = counter.count
            }
        }
        .onDisappear { pedometer.stopUpdates() }
    }
}

struct BeatChallenge: View {
    let level: Int
    let pass: () -> Void
    @State private var recognizer = AppleSpeechRecognizer(allowDownloads: false)
    @State private var start = Date.now
    @State private var unavailable = false
    @State private var hits: Set<Int> = []
    private var period: Double { 2.2 - 0.18 * Double(level) }

    var body: some View {
        VStack {
            Text("Sag „Hallo“, wenn der Kreis groß ist.")
            TimelineView(.animation) { context in
                let phase = context.date.timeIntervalSince(start) / period
                Circle().fill(Color.accentColor).frame(width: 120, height: 120)
                    .scaleEffect(abs(phase - phase.rounded()) < 0.2 ? 1 : 0.5)
            }
            Text("\(hits.count) von \(level)")
            if unavailable { Text("Spracherkennung nicht verfügbar.") }
        }
        .task {
            let stream = await recognizer.start(language: .german)
            start = .now
            var beats: [Int] = []
            var previous = 0
            var loud = false
            for await event in stream {
                if Task.isCancelled { break }
                switch event {
                case .level(let value):
                    let phase = Date.now.timeIntervalSince(start) / period
                    if value > 0.32 && !loud && abs(phase - phase.rounded()) < 0.21 {
                        beats.append(Int(phase.rounded()))
                    }
                    loud = value > 0.2
                case .text(let final, let partial):
                    let words = (final + " " + partial).lowercased().split { !$0.isLetter }.filter { $0 == "hallo" }.count
                    if words > previous, let beat = beats.last,
                       Date.now.timeIntervalSince(start) / period - Double(beat) < 1.25 {
                        hits.insert(beat)
                        if hits.count >= level { await recognizer.cancel(); pass(); return }
                    }
                    previous = max(words, previous)
                case .failed: unavailable = true
                case .finished: break
                }
            }
        }
        .onDisappear { Task { await recognizer.cancel() } }
    }
}
