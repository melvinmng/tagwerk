import SwiftUI
import TagwerkCore
import Speech
import AVFoundation
import CoreMotion

struct WakeCard: View {
    var body: some View {
        VStack(alignment: .leading) {
            Label("Wecker", systemImage: "alarm").font(.headline)
            if let (plan, fire) = WakeStore.shared.next() {
                Text(fire, style: .time).font(.largeTitle).monospacedDigit()
                Text(fire.formatted(date: .abbreviated, time: .omitted) + " · " + plan.title).font(.subheadline)
            }
        }
        .padding(.vertical, 4)
    }
}

struct WakeList: View {
    @State private var draft: WakePlan?
    private let store = WakeStore.shared
    var body: some View {
        List {
            Section {
                ForEach(store.plans) { plan in
                    Button { draft = plan } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                if plan.weekdays.isEmpty {
                                    Text("Einmalig").font(.caption).foregroundStyle(.secondaryText)
                                } else {
                                    WeekdayStrip(calendar: .tagwerk, selected: plan.weekdays)
                                }
                                Text(WakePlan.at(plan.time, on: plan.date), style: .time)
                                    .font(.largeTitle).monospacedDigit()
                                Text(plan.title)
                                if let next = plan.next(after: .now) {
                                    Text(next.formatted(date: .abbreviated, time: .shortened)).font(.footnote)
                                } else { Text("Aus") }
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button { draft = WakePlan() } label: { Label("Neuer Wecker", systemImage: "plus") }
            }
            TomorrowAlarm(day: Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now)
            NavigationLink("Schlaf & Geräusche") { SleepView() }
            if let error = store.error { Text(error) }
        }
        .navigationTitle("Wecker")
        .sheet(item: $draft) { WakeEditor(plan: $0) }
    }
}

struct TomorrowAlarm: View {
    let day: Date
    @State private var draft: WakePlan?
    var body: some View {
        Section("Wecker für morgen") {
            let next = WakeStore.shared.next(on: day)
            Button {
                draft = next?.0.editingOccurrence(on: day) ?? WakePlan(date: day)
            } label: {
                if let (plan, fire) = next {
                    LabeledContent(plan.title) { Text(fire, style: .time) }
                } else { Label("Wecker hinzufügen", systemImage: "alarm") }
            }
        }
        .sheet(item: $draft) { WakeEditor(plan: $0, once: true) }
    }
}

struct WakeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var plan: WakePlan
    let once: Bool
    @State private var preview: WakeRun?
    @State private var deleting = false
    @State private var checking = false
    @State private var issue: String?
    private let store = WakeStore.shared
    init(plan: WakePlan, once: Bool = false) {
        _plan = State(initialValue: plan)
        self.once = once
    }
    private var time: Binding<Date> {
        Binding(get: { WakePlan.at(plan.time, on: plan.date) }, set: {
            plan.time = Calendar.current.component(.hour, from: $0) * 60 + Calendar.current.component(.minute, from: $0)
        })
    }

    var body: some View {
        NavigationStack {
            Form {
                schedule
                missions
                check
                sound
                if let issue { Text(issue) }
                if !once && store.plans.contains(where: { $0.id == plan.id }) {
                    Button("Wecker löschen", role: .destructive) { deleting = true }
                        .confirmationDialog("Wecker löschen?", isPresented: $deleting) {
                            Button("Löschen", role: .destructive) { Task { if await store.save(plan, delete: true) { dismiss() } } }
                        }
                }
            }
            .navigationTitle(once ? Text("Nur morgen") : Text("Wecker"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern") { Task { await save() } }
                        .disabled(!plan.options.ready || store.busy || checking)
                }
            }
            .fullScreenCover(item: $preview) { WakeMission(run: $0) }
        }
    }

    private var schedule: some View {
        Section {
            if !once {
                TextField("Titel", text: $plan.title)
                Toggle("Aktiv", isOn: $plan.enabled)
            }
            DatePicker("Uhrzeit", selection: time, displayedComponents: .hourAndMinute).datePickerStyle(.wheel)
            if !once {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(repeatSummary).font(.subheadline).foregroundStyle(.secondaryText)
                        Spacer()
                        Button {
                            setWeekdays(plan.weekdays.count == 7 ? [] : Set(1...7))
                        } label: {
                            Label("Täglich", systemImage: plan.weekdays.count == 7 ? "checkmark.square.fill" : "square")
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("wake.daily")
                        .accessibilityAddTraits(plan.weekdays.count == 7 ? [.isToggle, .isSelected] : .isToggle)
                    }
                    WeekdayStrip(calendar: .tagwerk, selected: plan.weekdays) { day in
                        setWeekdays(plan.weekdays.symmetricDifference([day]))
                    }
                }
                if plan.weekdays.isEmpty {
                    DatePicker("Tag", selection: $plan.date, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
                }
                if let special = plan.exception {
                    Text(special.date.formatted())
                    Button("Einzeländerung entfernen") { plan.exception = nil }
                }
            }
        } footer: {
            if once { Text("Nur diese Ausführung wird geändert. Die Serie bleibt erhalten.") }
            else if let next = plan.next(after: .now) { Text(next.formatted()) }
        }
    }

    private var repeatSummary: String {
        if plan.weekdays.isEmpty { return String(localized: "Einmalig") }
        if plan.weekdays == Set(2...6) { return String(localized: "Werktags") }
        if plan.weekdays.count == 7 { return String(localized: "Wiederholen") }
        let symbols = DateText.shortStandaloneWeekdaySymbols(calendar: .tagwerk)
        return [2, 3, 4, 5, 6, 7, 1].enumerated().compactMap { index, day in
            plan.weekdays.contains(day) ? symbols[index] : nil
        }.joined(separator: ", ")
    }

    private func setWeekdays(_ days: Set<Int>) {
        plan.weekdays = days
        if let special = plan.exception, !days.contains(Calendar.current.component(.weekday, from: special.date)) {
            plan.exception = nil
        }
        if days.isEmpty && plan.date < Calendar.current.startOfDay(for: .now) {
            plan.date = Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
        }
    }

    private var missions: some View {
        Section("Challenges") {
            if plan.options.steps.isEmpty { Text("Keine Challenge") }
            ForEach($plan.options.steps) { $step in
                NavigationLink { WakeStepEditor(step: $step) } label: {
                    LabeledContent(step.kind.name, value: "× " + String(step.repetitions))
                }
            }.onDelete { plan.options.steps.remove(atOffsets: $0) }
             .onMove { plan.options.steps.move(fromOffsets: $0, toOffset: $1) }
            Menu("Challenge hinzufügen") {
                ForEach(WakeChallenge.allCases) { kind in
                    Button(kind.name) { plan.options.steps.append(WakeStep(kind: kind)) }
                }
            }
            if !plan.options.steps.isEmpty {
                EditButton()
                Button("Keine Challenge") { plan.options.steps = [] }
                if plan.options.steps.count > 1 { Toggle("Eine zufällig auswählen", isOn: $plan.options.random) }
                Button("Ablauf testen") { preview = WakeRun(plan: plan, preview: true) }.disabled(!plan.options.ready)
            }
            if !plan.options.ready { Text("Bitte alle Challenges einrichten.") }
        }
    }

    private var check: some View {
        Section {
            Toggle("Wach-Prüfung", isOn: $plan.options.verify)
            if plan.options.verify {
                ValueStepper("Nach", value: $plan.options.delay, in: 1...30, display: ValueStepper.minutesText)
                    .accessibilityIdentifier("wake.check.delay")
                Picker("Prüfung", selection: Binding<WakeChallenge?>(get: { plan.options.verificationStep?.kind }, set: {
                    plan.options.verificationStep = $0.map { WakeStep(kind: $0) }
                })) {
                    Text("Bestätigen").tag(nil as WakeChallenge?)
                    ForEach(WakeChallenge.allCases) { Text($0.name).tag(Optional($0)) }
                }
                if let step = Binding($plan.options.verificationStep) {
                    NavigationLink { WakeStepEditor(step: step) } label: { Text(step.wrappedValue.kind.name) }
                }
            }
        } footer: { Text("Klingelt einmal nach dem Abschalten oder nach der letzten Challenge.") }
    }

    private var sound: some View {
        Section {
            Picker("Ton", selection: $plan.options.sound) {
                Text("Standard").tag(0)
                Text("Morgenlicht").tag(1)
            }
            ValueStepper("Schlummern", value: $plan.options.limit, in: 0...5, display: { "\($0)×" })
            if plan.options.limit > 0 { ValueStepper("Dauer", value: $plan.options.snooze, in: 1...20, display: ValueStepper.minutesText) }
            Toggle("Lautstärke steigern", isOn: $plan.options.boost)
            Slider(value: $plan.options.volume, in: 0.1...1) { Text("Lautstärke") }
        } footer: { Text("Die Lautstärke gilt für Challenges in der App. Den Systemwecker regelt iOS.") }
    }

    private func save() async {
        checking = true
        defer { checking = false }
        let original = store.plans.first { $0.id == plan.id }
        let result = once ? original?.changingOccurrence(to: plan) ?? plan : plan
        if plan.enabled && (plan.weekdays.isEmpty || once) && time.wrappedValue <= .now {
            issue = String(localized: "Bitte eine zukünftige Uhrzeit wählen.")
            return
        }
        var steps = result.options.steps + (result.exception?.options.steps ?? [])
        if let step = plan.options.verificationStep, plan.options.verify { steps.append(step) }
        if plan.enabled, let problem = await WakeRequirements.problem(for: steps) {
            issue = problem
            return
        }
        if await store.save(result) { dismiss() } else { issue = store.error }
    }
}

enum WakeRequirements {
    @MainActor static func problem(for steps: [WakeStep]) async -> String? {
        let kinds = Set(steps.map(\.kind))
        if !kinds.isDisjoint(with: [.hunt,.photo,.code]) {
            guard UIImagePickerController.isSourceTypeAvailable(.camera), await AVCaptureDevice.requestAccess(for: .video)
            else { return String(localized: "Kamera nicht verfügbar.") }
        }
        if steps.contains(where: { $0.kind == .hunt && !$0.targets.isSubset(of: WakeVision.available) }) {
            return String(localized: "Objekterkennung nicht verfügbar.")
        }
        if kinds.contains(.beat) {
            guard let module = await AppleSpeechRecognizer.module(.dictation, language: .german),
                  await AssetInventory.status(forModules: [module]) == .installed,
                  await AVAudioApplication.requestRecordPermission() else {
                return String(localized: "Deutsche Offline-Spracherkennung und Mikrofonzugriff erforderlich.")
            }
        }
        if kinds.contains(.steps) {
            guard CMPedometer.isStepCountingAvailable() else { return String(localized: "Schrittzähler nicht verfügbar.") }
            if CMPedometer.authorizationStatus() == .notDetermined {
                let meter = CMPedometer()
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    meter.queryPedometerData(from: .now.addingTimeInterval(-1), to: .now) { _, _ in
                        continuation.resume()
                    }
                }
            }
            guard CMPedometer.authorizationStatus() == .authorized else { return String(localized: "Schrittzähler nicht verfügbar.") }
        }
        if !kinds.isDisjoint(with: [.shake,.squat]) && !CMMotionManager().isDeviceMotionAvailable {
            return String(localized: "Bewegungssensor nicht verfügbar.")
        }
        return nil
    }
}

struct WakeStepEditor: View {
    @Binding var step: WakeStep
    @State private var preview: WakeRun?
    var body: some View {
        Form {
            ValueStepper("Schwierigkeit", value: $step.difficulty, in: 1...5, display: { String($0) })
            ValueStepper("Wiederholungen", value: $step.repetitions, in: 1...20, display: { String($0) })
            switch step.kind {
            case .hunt:
                Section("Bei mir verfügbar") {
                    if WakeVision.available.isEmpty { Text("Objekterkennung nicht verfügbar.") }
                    ForEach(WakeVision.available) { target in
                        Toggle(target.name, isOn: Binding(get: { step.targets.contains(target) }, set: {
                            if $0 { step.targets.insert(target) } else { step.targets.remove(target) }
                        }))
                    }
                }
            case .photo:
                WakeCaptureButton(title: String(localized: "Vergleichsfoto aufnehmen")) { bytes in
                    step.reference = bytes
                    return true
                }
                if let bytes = step.reference, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180)
                }
            case .code:
                WakeCaptureButton(title: String(localized: "Code erfassen")) { bytes in
                    guard let code = await Task.detached(operation: { try? WakeVision.barcode(bytes) }).value else { return false }
                    step.barcode = code
                    return true
                }
                if !step.barcode.isEmpty { Text("Code gespeichert") }
            default: EmptyView()
            }
            Button("Challenge testen") {
                var plan = WakePlan()
                plan.options.steps = [step]
                preview = WakeRun(plan: plan, preview: true)
            }.disabled(!step.ready)
        }
        .navigationTitle(step.kind.name)
        .fullScreenCover(item: $preview) { WakeMission(run: $0) }
    }
}
