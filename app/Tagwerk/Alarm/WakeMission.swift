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
    @State private var player: AVAudioPlayer?
    @State private var issue: String?
    init(run: WakeRun) {
        self.run = run
        _steps = State(initialValue: run.plan.options.sequence())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    Text(run.plan.title).font(.title2)
                    if index < steps.count {
                        let step = steps[index]
                        ProgressView(value: Double(index), total: Double(steps.count))
                        Text(step.kind.name).font(.title.bold())
                        WakePuzzle(step: step) {
                            guard !finishing else { return }
                            if index + 1 == steps.count { finish() } else { index += 1 }
                        }.id(index)
                        if step.kind != .math {
                            Button("Ersatzaufgabe") { steps[index] = WakeStep(kind: .math) }
                        }
                    } else { Button("Ich bin wach") { finish() }.buttonStyle(.borderedProminent) }
                    if let issue { Text(issue) }
                    if !run.preview && run.plan.options.limit > 0 {
                        Button("Schlummern") { finish(snooze: true) }
                    }
                    Button("Notausstieg", role: .destructive) { exiting = true }
                        .confirmationDialog("Wecker ohne weitere Prüfung beenden?", isPresented: $exiting) {
                            Button("Beenden", role: .destructive) { finish(emergency: true) }
                        }
                }
                .padding()
                .disabled(finishing)
            }
            .navigationTitle(run.preview ? Text("Vorschau") : Text("Wecker"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
        .task(id: steps.indices.contains(index) ? steps[index].id : nil) {
            player?.stop()
            guard !run.preview, !steps.isEmpty, steps[index].kind != .beat,
                  let url = Bundle.main.url(forResource: "Dawn", withExtension: "wav"),
                  let tone = try? AVAudioPlayer(contentsOf: url) else { return }
            player = tone
            tone.numberOfLoops = -1
            tone.volume = Float(run.plan.options.volume)
            tone.play()
            if run.plan.options.boost { tone.setVolume(1, fadeDuration: 30) }
        }
        .onDisappear { player?.stop() }
    }

    private func finish(snooze: Bool = false, emergency: Bool = false) {
        guard !finishing else { return }
        finishing = true
        Task {
            if await WakeStore.shared.finish(run, snooze: snooze, emergency: emergency) {
                player?.stop()
                dismiss()
            } else {
                issue = WakeStore.shared.error
                finishing = false
            }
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
    private var level: Int { step.difficulty }
    private var first: Int { left + (level - 1) * 13 }
    private var second: Int { right * level }
    private var phrase: String {
        ["Guten Morgen", "Heute starte ich wach", "Der Tag beginnt mit Licht", "Ich nehme mir heute Zeit für mich",
         "Mit einem klaren Kopf beginne ich diesen neuen Tag"][level-1]
    }

    var body: some View {
        Group {
            switch step.kind {
            case .colors, .memory: grid
            case .typing: input(phrase, solution: phrase)
            case .math:
                if level < 4 { input("\(first) + \(second)", solution: String(first + second)) }
                else { input("\(first) × \(right)", solution: String(first * right)) }
            case .symbol:
                let plus = seed.isMultiple(of: 2)
                Text("\(first)  ?  \(second) = \(plus ? first + second : first - second)").font(.title)
                HStack {
                    ForEach(["+", "−", "×", "÷"], id: \.self) { sign in
                        Button(sign) { check(sign == (plus ? "+" : "−")) }.buttonStyle(.bordered)
                    }
                }
            case .steps, .squat, .shake: WakeMotion(step: step, pass: pass)
            case .beat: BeatChallenge(level: level, pass: pass)
            case .photo, .code, .hunt:
                if let target { Text(target.name).font(.title2) }
                if let bytes = step.reference, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 160)
                }
                WakeCaptureButton(title: String(localized: "Kamera öffnen")) { bytes in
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
                        if repetitions >= (level + 1) / 2 { pass() }
                    }
                    return valid
                }
                Text("\(repetitions) von \((level + 1) / 2)")
            }
        }
        if failed { Text("Bitte erneut versuchen.") }
    }

    private func input(_ prompt: String, solution: String) -> some View {
        VStack(spacing: 18) {
            Text(prompt).font(.title2).textSelection(.disabled)
            TextField("Antwort", text: $answer)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .keyboardType(step.kind == .math ? .numberPad : .default)
                .onSubmit { check(answer == solution) }
            Button("Prüfen") { check(answer == solution) }.buttonStyle(.borderedProminent)
        }
    }

    private func check(_ correct: Bool) {
        if correct { pass() } else { failed = true; answer = "" }
    }

    private var grid: some View {
        let memory = step.kind == .memory
        let goals = Set(cells.prefix(level + 1))
        return VStack {
            if memory { Text("Merke dir die markierten Felder.") } else { Text("Finde alle helleren Felder.") }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5)) {
                ForEach(0..<25, id: \.self) { cell in
                    let lit = (showing || !memory) && goals.contains(cell)
                    Button {
                        guard goals.contains(cell) else { marked.removeAll(); failed = true; return }
                        marked.insert(cell)
                        if marked == goals { pass() }
                    } label: {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(Color.accentColor.opacity(lit ? 1 : memory ? 0.25 : 0.25 + Double(level) * 0.1))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay { if marked.contains(cell) { Image(systemName: "checkmark") } }
                    }
                    .accessibilityLabel("Feld \(cell + 1)")
                    .disabled(memory && showing)
                }
            }
        }
        .task {
            try? await Task.sleep(for: .seconds(3))
            showing = false
        }
    }
}
