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

/// Replace instructions that the device cannot currently carry out. Keep the
/// alternative task immediately below the explanation, above the sound controls.
private struct UnavailableChallenge: View {
    let message: LocalizedStringResource
    let completed: Int
    let goal: Int

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(Daylight.gold)
                .accessibilityHidden(true)
            Text(message).font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            if completed > 0 {
                Text("\(completed) von \(goal)").font(.subheadline.monospacedDigit())
                    .foregroundStyle(Daylight.nightHint)
            }
        }
        .multilineTextAlignment(.center)
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Daylight.nightControl, in: RoundedRectangle(cornerRadius: 18))
    }
}

struct WakeMotion: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let step: WakeStep
    let pass: () -> Void
    @State private var manager = CMMotionManager()
    @State private var pedometer = CMPedometer()
    @State private var count = 0
    @State private var unavailable = false
    private var goal: Int { step.motionGoal }

    var body: some View {
        VStack(spacing: 14) {
            let counter = Text("\(count) von \(goal)").font(.largeTitle.bold()).monospacedDigit()
            if unavailable {
                UnavailableChallenge(message: "Sensor nicht verfügbar.", completed: count, goal: goal)
            } else if step.kind == .steps {
                ZStack {
                    Circle().stroke(.white.opacity(0.16), lineWidth: 13)
                    Circle().trim(from: 0, to: CGFloat(min(count, goal)) / CGFloat(goal))
                        .stroke(Daylight.gold, style: StrokeStyle(lineWidth: 13, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if !typeSize.isAccessibilitySize {
                        counter.padding(20).lineLimit(1).minimumScaleFactor(0.65)
                    } else {
                        Image(systemName: step.kind.symbol).font(.largeTitle).foregroundStyle(Daylight.gold)
                            .accessibilityHidden(true)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: typeSize.isAccessibilitySize ? 130 : 210)
                .padding(10)
                if typeSize.isAccessibilitySize { counter }
                Text("Gehe mit deinem iPhone weiter.")
            } else if step.kind == .shake {
                HStack(spacing: 5) {
                    ForEach(0..<goal, id: \.self) { position in
                        Capsule().fill(position < count ? Daylight.gold : Color.white.opacity(0.2))
                            .frame(height: 32 + CGFloat(position % 4) * 16)
                    }
                }.accessibilityHidden(true)
                counter
            } else {
                HStack {
                    Image(systemName: "figure.stand")
                    Image(systemName: "arrow.right").font(.title)
                    Image(systemName: "figure.strengthtraining.traditional")
                }.font(.system(size: 66)).foregroundStyle(Daylight.gold).accessibilityHidden(true)
                counter
            }
            if !unavailable && (step.kind == .squat || step.kind == .shake) {
                let instruction = step.kind == .squat
                    ? String(localized: "Halte das iPhone ruhig an der Brust. Gehe langsam in die Knie, richte dich auf und halte kurz still.")
                    : String(localized: "Halte das iPhone gut fest. Lass zwischen den Bewegungen eine kurze Pause.")
                WrappingTextLabel(text: instruction, color: .white, alignment: .center)
                    .padding(14)
                    .background(Daylight.nightControl, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .multilineTextAlignment(.center)
        .onChange(of: count) { old, new in if old < goal && new >= goal { pass() } }
        .task {
            if UITestMode.isActive { unavailable = !UITestMode.isChallengeReady; return }
            if step.kind == .steps {
                guard CMPedometer.isStepCountingAvailable() else { unavailable = true; return }
                pedometer.startUpdates(from: .now) { data, _ in
                    let value = data?.numberOfSteps.intValue
                    Task { @MainActor in
                        unavailable = value == nil
                        if let value { count = value }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var recognizer = AppleSpeechRecognizer(allowDownloads: false)
    @State private var start = Date.now
    @State private var unavailable = false
    @State private var hits: Set<Int> = []
    private var period: Double { 2.2 - 0.18 * Double(level) }

    private var beat: some View {
        VStack {
            if reduceMotion { Text("Sag „Hallo“, sobald „Jetzt!“ erscheint.") }
            else { Text("Sag „Hallo“, wenn der Kreis groß ist.") }
            let diameter: CGFloat = typeSize.isAccessibilitySize ? 116 : 160
            TimelineView(.animation(paused: UITestMode.isActive)) { context in
                let phase = UITestMode.isActive ? 0 : context.date.timeIntervalSince(start) / period
                let active = abs(phase - phase.rounded()) < 0.2
                Circle().fill(reduceMotion && !active ? Daylight.gold.opacity(0.18) : Daylight.gold).frame(width: diameter, height: diameter)
                    .overlay { Circle().stroke(Daylight.gold.opacity(0.25), lineWidth: 18) }
                    .overlay {
                        if active {
                            Text("Jetzt!").font(.title.bold()).foregroundStyle(Daylight.ink)
                                .lineLimit(1).minimumScaleFactor(0.5)
                                .padding(.horizontal, 12)
                        }
                    }
                    .scaleEffect(active || reduceMotion ? 1 : 0.55).padding()
            }
            if !typeSize.isAccessibilitySize {
                HStack {
                    ForEach(0..<level, id: \.self) { index in
                        Image(systemName: index < hits.count ? "checkmark.circle.fill" : "circle")
                    }
                }
                .foregroundStyle(Daylight.gold).font(.title2).accessibilityHidden(true)
            }
            Text("\(hits.count) von \(level)").monospacedDigit()
        }
        .multilineTextAlignment(.center)
    }

    var body: some View {
        VStack {
            if unavailable {
                UnavailableChallenge(message: "Spracherkennung nicht verfügbar.", completed: hits.count, goal: level)
            } else {
                beat
            }
        }
        .task {
            // A layout run must never start recording audio.
            if UITestMode.isActive { unavailable = !UITestMode.isChallengeReady; return }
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
