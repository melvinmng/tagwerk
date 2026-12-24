import SwiftUI
import AVFoundation
import TagwerkCore

struct WakeMission: View {
    let run: WakeRun
    @Environment(\.dismiss) private var dismiss
    @State private var steps: [WakeStep]
    @State private var index = 0
    @State private var exiting = false
    @State private var finishing = false
    @State private var ringer: WakeRinger
    @State private var issue: String?
    @State private var retrySnooze = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var height

    init(run: WakeRun) {
        self.run = run
        _ringer = State(initialValue: run.preview ? WakeRinger(output: nil) : WakeStore.shared.ringer)
        _steps = State(initialValue: run.plan.options.sequence())
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 16) {
                        if index < steps.count {
                            let step = steps[index]
                            challengeHeader
                            if steps.count > 12 {
                                ProgressView(value: Double(index + 1), total: Double(steps.count)).accessibilityHidden(true)
                            } else if steps.count > 1 {
                                HStack(spacing: 4) {
                                    ForEach(steps.indices, id: \.self) { position in
                                        Capsule().fill(position <= index ? Daylight.gold : Color.white.opacity(0.25))
                                            .frame(height: 5)
                                    }
                                }.accessibilityHidden(true)
                            }
                            Label(step.kind.name, systemImage: step.kind.symbol)
                                .font(.title2.bold()).multilineTextAlignment(.center)
                                .accessibilityLabel(step.kind.name)
                                .accessibilityAddTraits(.isHeader)
                            WakePuzzle(step: step) {
                                guard !finishing else { return }
                                if index + 1 == steps.count { finish() } else { index += 1 }
                            }
                            .id(index).id(step.id)
                            if step.kind != .math {
                                Button("Ersatzaufgabe") { steps[index] = WakeStep(kind: .math) }.controlSize(.large).buttonStyle(NightActionStyle())
                            }
                        } else {
                            confirmation
                        }
                        if !run.preview && run.plan.options.limit > 0 {
                            Button("Schlummern") { finish(snooze: true) }.controlSize(.large).buttonStyle(NightActionStyle())
                        }
                    }
                    .frame(maxWidth: 480)
                    .padding()
                    .frame(maxWidth: .infinity)
                    .disabled(finishing)
                }
                .scrollDismissesKeyboard(.interactively)
                WakeSoundControls(ringer: ringer, preview: run.preview)
            }
            .background(Daylight.night.ignoresSafeArea())
            .tint(Daylight.gold)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        exiting = true
                    } label: {
                        Text("Notausstieg").foregroundStyle(Daylight.emergency)
                    }
                    .disabled(finishing)
                    .confirmationDialog("Wecker ohne weitere Prüfung beenden?", isPresented: $exiting) {
                        Button("Beenden", role: .destructive) { finish(emergency: true) }
                    }
                }
            }
            .navigationTitle(run.preview ? Text("Vorschau") : Text("Wecker"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .alert("Wecker konnte nicht geändert werden", isPresented: Binding(
            get: { issue != nil }, set: { if !$0 { issue = nil } }
        )) {
            Button("Erneut versuchen") { finish(snooze: retrySnooze) }
            Button("Abbrechen", role: .cancel) {}
        } message: { Text(issue ?? "") }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
        .onAppear {
            let id = run.id
            ringer.start(run, microphone: speaking) { status in
                WakeStore.shared.playbackChanged(status, runID: id)
            }
        }
        .onChange(of: speaking) { _, value in ringer.setMicrophone(value) }
        .onDisappear {
            // Presenting the camera temporarily hides a real challenge.
            if run.preview { ringer.stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.didBecomeInactiveNotification)
            .receive(on: DispatchQueue.main)) { event in
            let context = event.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
            if context?.interruptionContext != nil { ringer.interruption(began: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.resumptionRecommendationNotification)
            .receive(on: DispatchQueue.main)) { _ in
            if ringer.problem == .interrupted { ringer.interruption(began: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in
            ringer.routeChanged()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: DispatchQueue.main)) { _ in
            ringer.interruption(began: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if ringer.problem == .interrupted { ringer.interruption(began: false) }
            else { ringer.tick() }
        }
    }

    private var speaking: Bool { steps.indices.contains(index) && steps[index].kind == .beat }

    private var confirmation: some View {
        VStack(spacing: 16) {
            if height != .compact && !textSize.isAccessibilitySize {
                Image(systemName: "sunrise.fill")
                    .font(.system(size: 46, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Daylight.gold)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 4) {
                TimelineView(.everyMinute) { context in
                    Text(context.date, style: .time)
                        .font(.system(size: 74, weight: .semibold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                        .accessibilityIdentifier("wake.confirm.time")
                }
                if let title = run.plan.customTitle {
                    Text(title).font(.title3.bold()).foregroundStyle(Daylight.gold)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.center)
            Button { finish() } label: {
                Label("Ich bin wach", systemImage: "checkmark.circle.fill")
                    .font(.headline).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .padding(6)
                    .foregroundStyle(Daylight.ink)
                    .background(Daylight.sunrise, in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, height == .compact ? 0 : 12)
        }
        .padding(.top, height == .compact || textSize.isAccessibilitySize ? 0 : 46)
    }

    @ViewBuilder private var challengeHeader: some View {
        let progress = Text("Aufgabe \(index + 1) von \(steps.count)").font(.subheadline.monospacedDigit())
        if let name = run.plan.customTitle {
            let title = Text(name).font(.headline).foregroundStyle(Daylight.gold)
            if steps.count > 1 {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        title.fixedSize()
                        Spacer(minLength: 0)
                        progress.fixedSize()
                    }
                    VStack(spacing: 4) {
                        title
                        progress
                    }
                    .multilineTextAlignment(.center)
                }
            } else {
                title.multilineTextAlignment(.center)
            }
        } else if steps.count > 1 {
            progress.foregroundStyle(Daylight.gold)
        }
    }

    private func finish(snooze: Bool = false, emergency: Bool = false) {
        guard !finishing else { return }
        finishing = true
        Task {
            if await WakeStore.shared.finish(run, snooze: snooze, emergency: emergency) {
                if run.preview {
                    ringer.stop()
                    dismiss()
                }
            } else {
                retrySnooze = snooze
                issue = WakeStore.shared.error ?? String(localized: "Bitte erneut versuchen.")
                finishing = false
            }
        }
    }
}

/// Keep the same contrast throughout the gradient, including in the lower half of a scrolled challenge.
private struct NightActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Daylight.gold)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 48)
            .background(Daylight.nightControl, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Daylight.gold.opacity(0.42)))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A disabled answer has its own subdued fill. The memory pattern must still be legible before taps are allowed.
private struct NightPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private enum ArithmeticSign: String, CaseIterable {
    case plus = "+", minus = "−", multiply = "×", divide = "÷"

    var symbol: String {
        switch self {
        case .plus: "plus"
        case .minus: "minus"
        case .multiply: "multiply"
        case .divide: "divide"
        }
    }
}

struct WakePuzzle: View {
    let step: WakeStep
    let pass: () -> Void
    @State private var left = Int.random(in: 2...9)
    @State private var right = Int.random(in: 2...9)
    @State private var seed = Int.random(in: 1...999)
    @State private var answer = ""
    @State private var showing = true
    @State private var marked: Set<Int> = []
    @State private var cells = Array((0..<25).shuffled())
    @State private var failed = false
    @State private var repetitions = 0
    private var target: HomeObject? {
        let objects = HomeObject.allCases.filter { step.targets.contains($0) }
        return objects.isEmpty ? nil : objects[seed % objects.count]
    }
    @Environment(\.dynamicTypeSize) private var typeSize
    private var level: Int { step.difficulty }
    @State private var shapeAid = false

    private var correction: String {
        let expected = Array(step.phrase)
        let actual = Array(answer)
        let offset = zip(expected, actual).prefix { $0.0 == $0.1 }.count
        if offset == expected.count { return String(localized: "Entferne die Zeichen am Ende.") }
        return String(localized: "Prüfe Zeichen \(offset + 1) · erwartet wird „\(String(expected[offset]))“.")
    }

    var body: some View {
        Group {
            switch step.kind {
            case .colors, .memory: grid
            case .typing: input(step.phrase, solution: step.phrase)
            case .math:
                let question = step.calculation(left: left, right: right)
                input(question.prompt, solution: question.answer)
            case .symbol:
                let plus = seed.isMultiple(of: 2)
                Text(step.missingSign(left: left, right: right, plus: plus))
                    .font(.largeTitle.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 2 : 4)
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ArithmeticSign.allCases, id: \.self) { sign in
                        Button { check(sign == (plus ? .plus : .minus)) } label: {
                            Image(systemName: sign.symbol)
                                .font(.title.bold())
                                .foregroundStyle(Daylight.ink)
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .padding(.vertical, 6)
                                .background(Daylight.answerSurface, in: RoundedRectangle(cornerRadius: 16))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(NightPressStyle())
                        .accessibilityLabel(Text(verbatim: sign.rawValue))
                        .accessibilityIdentifier("wake.sign." + sign.rawValue)
                    }
                }
            case .steps, .squat, .shake: WakeMotion(step: step, pass: pass)
            case .beat: BeatChallenge(level: level, pass: pass)
            case .photo, .code, .hunt:
                if let target {
                    Text("Fotografiere diesen Gegenstand").font(.headline)
                    Text(target.name).font(.largeTitle.bold())
                } else if step.kind == .photo {
                    Text("Stelle das Foto nach.")
                } else {
                    Text("Scanne deinen gespeicherten Code.")
                }
                if let bytes = step.reference, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 18))
                }
                if step.captureGoal > 1 {
                    ProgressView(value: Double(repetitions), total: Double(step.captureGoal)) {
                        Text("\(repetitions) von \(step.captureGoal)").font(.headline.monospacedDigit())
                    }
                }
                WakeCaptureButton(title: String(localized: "Kamera öffnen"), onNightBackground: true) { bytes in
                    let goal = target
                    let valid = await Task.detached { [step] in
                        switch step.kind {
                        case .hunt: return goal.map { (try? WakeVision.contains($0, image: bytes)) == true } ?? false
                        case .photo: return step.reference.map { (try? WakeVision.matches($0, image: bytes)) == true } ?? false
                        case .code: return (try? WakeVision.barcode(bytes)) == step.barcode
                        default: return false
                        }
                    }.value
                    if valid {
                        repetitions += 1
                        if repetitions >= step.captureGoal { pass() }
                    }
                    return valid
                }
            }
        }
        if failed && step.kind == .symbol {
            Label("Bitte erneut versuchen.", systemImage: "exclamationmark.circle")
                .foregroundStyle(Daylight.gold)
        }
    }

    private func input(_ prompt: String, solution: String) -> some View {
        VStack(spacing: 18) {
            Text(prompt).font(step.kind == .math ? .largeTitle.bold() : .title2.bold())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.disabled)
            if failed {
                Label(step.kind == .typing ? correction : String(localized: "Bitte erneut versuchen."), systemImage: "exclamationmark.circle")
                    .foregroundStyle(Daylight.gold)
            }
            TextField("Antwort", text: $answer, prompt: Text("Antwort").foregroundStyle(Daylight.nightHint))
                .font(.title2.monospacedDigit()).multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding()
                .background(Daylight.nightControl, in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(failed ? Daylight.gold : Daylight.nightHint.opacity(0.7), lineWidth: failed ? 2 : 1)
                        .allowsHitTesting(false)
                }
                .onChange(of: answer) { _, value in if !value.isEmpty || step.kind == .typing { failed = false } }
                .textFieldStyle(.plain).autocorrectionDisabled()
                .keyboardType(step.kind == .math ? .numberPad : .default)
                .onSubmit { check(answer == solution) }
            Button { check(answer == solution) } label: {
                Text("Prüfen").font(.headline)
                    .foregroundStyle(answer.isEmpty ? Daylight.nightHint : Daylight.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(answer.isEmpty ? Daylight.nightControl : Daylight.gold, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(NightPressStyle())
            .disabled(answer.isEmpty)
        }
    }

    private func check(_ correct: Bool) {
        if correct { pass() } else {
            failed = true
            if step.kind != .typing { answer = "" }
        }
    }

    private func tilePrompt(remaining: Int, memory: Bool) -> String {
        if memory {
            return remaining == 1 ? String(localized: "Noch ein Feld antippen") : String(localized: "Noch \(remaining) Felder antippen")
        }
        return remaining == 1 ? String(localized: "Noch ein goldenes Feld antippen") : String(localized: "Noch \(remaining) goldene Felder antippen")
    }

    private var grid: some View {
        let memory = step.kind == .memory
        let goals = Set(cells.prefix(level + 1))
        return VStack(spacing: 12) {
            if memory && showing {
                Text("Merke dir die markierten Felder.")
            } else {
                Text(tilePrompt(remaining: goals.count - marked.count, memory: memory))
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
            if !memory {
                Toggle("Formhilfe", isOn: $shapeAid)
                    .toggleStyle(.switch).tint(Daylight.gold)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
                ForEach(0..<25, id: \.self) { cell in
                    let lit = (showing || !memory) && goals.contains(cell)
                    Button {
                        guard goals.contains(cell) else { marked.removeAll(); failed = true; return }
                        failed = false
                        marked.insert(cell)
                        if marked == goals { pass() }
                    } label: {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(lit || marked.contains(cell) ? Daylight.gold : Color.white.opacity(memory ? 0.15 : 0.08 + Double(level) * 0.09))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if marked.contains(cell) { Image(systemName: "checkmark").foregroundStyle(Daylight.ink) }
                                else if lit && (memory || shapeAid) { Image(systemName: "diamond.fill").foregroundStyle(Daylight.ink) }
                            }
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                    .buttonStyle(NightPressStyle())
                    .accessibilityLabel("Feld \(cell + 1)")
                    .accessibilityValue(marked.contains(cell) ? Text("Ausgewählt") : lit ? Text("Gold") : Text(""))
                    .disabled(memory && showing)
                }
            }
            .frame(maxWidth: 344)
            if failed {
                Label("Auswahl zurückgesetzt. Bitte erneut versuchen.", systemImage: "arrow.counterclockwise")
                    .foregroundStyle(Daylight.gold)
                    .multilineTextAlignment(.center)
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(3))
            showing = false
        }
    }
}
