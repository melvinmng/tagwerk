import SwiftUI
@preconcurrency import CoreMotion
import TagwerkCore

struct MotionCounter {
    var count = 0
    private var last = -10.0
    private var movement = SquatCycle()

    mutating func record(vertical: Double, force: Double, time: Double, squat: Bool, rotation: Double = 0) {
        if squat {
            if movement.record(vertical: vertical, force: force, rotation: rotation, time: time) {
                count += 1
            }
        } else if force > 1.15 && time - last > 0.32 {
            count += 1
            last = time
        }
    }
}

// Integrate only short, stationary-to-stationary segments. A downward impulse
// followed by braking at the bottom is only the first half of a squat.
private struct SquatCycle {
    private var previous: Double?
    private var still = 0.0
    private var duration = 0.0
    private var velocity = 0.0
    private var height = 0.0
    private var lowest = 0.0
    private var rising = false

    mutating func record(vertical: Double, force: Double, rotation: Double, time: Double) -> Bool {
        guard previous != time else { return false }
        let dt = time - (previous ?? time)
        previous = time
        let lateralSquared = max(0, force * force - vertical * vertical)
        guard dt > 0, dt < 0.15, force < 0.85, lateralSquared < 0.09, rotation < 2.2 else {
            self = SquatCycle(previous: time)
            return false
        }
        let quiet = force < 0.055 && rotation < 0.45
        if duration == 0 {
            if quiet { still += dt; return false }
            guard still >= 0.24, vertical < -0.055 else { still = 0; return false }
            still = 0
        }
        duration += dt
        let change = vertical * 9.81 * dt
        height += (velocity + change / 2) * dt
        velocity += change
        lowest = min(lowest, height)
        guard duration <= 6, abs(velocity) < 1.8, lowest > -1.05, height < 0.24 else {
            self = SquatCycle(previous: time)
            return false
        }
        if !rising, velocity > 0.16 {
            guard duration >= 0.38, lowest <= -0.22 else {
                self = SquatCycle(previous: time)
                return false
            }
            rising = true
        }
        still = quiet ? still + dt : 0
        guard rising, still >= 0.16 else { return false }
        let complete = duration >= 1.05 && height - lowest >= 0.22
            && abs(height) <= 0.16 && abs(velocity) <= 0.24
        self = SquatCycle(previous: time, still: still)
        return complete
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
            if step.kind == .squat { Text("Halte das iPhone ruhig an der Brust. Gehe langsam in die Knie, richte dich auf und halte kurz still.") }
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
                let rate = reading.rotationRate
                counter.record(vertical: -(a.x*g.x + a.y*g.y + a.z*g.z),
                               force: sqrt(a.x*a.x + a.y*a.y + a.z*a.z),
                               time: reading.timestamp, squat: step.kind == .squat,
                               rotation: sqrt(rate.x*rate.x + rate.y*rate.y + rate.z*rate.z))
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
