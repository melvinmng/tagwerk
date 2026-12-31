import SwiftUI
import TagwerkCore
import UIKit

struct ExperimentBadge: View {
    let arm: ExperimentArm
    @ScaledMetric(relativeTo: .subheadline) private var size = 30

    var body: some View {
        Text(verbatim: arm == .a ? "A" : "B")
            .font(.subheadline.bold())
            .frame(width: size, height: size)
            .foregroundStyle(.primary)
            .background {
                if arm == .a {
                    Circle().fill(Color.blue.opacity(0.18))
                } else {
                    RoundedRectangle(cornerRadius: size / 4).fill(Color.purple.opacity(0.18))
                }
            }
    }
}

struct ExperimentSetup: View {
    let planning: PlanningModel
    @Environment(\.dismiss) private var dismiss
    @State private var templateDefaults: [ExperimentKind: ExperimentPlan]
    @State private var draft: ExperimentPlan
    @State private var weekText: String
    @State private var drafts: [ExperimentKind: ExperimentPlan] = [:]
    @State private var confirmsDiscard = false
    @State private var confirmsHold = false
    @State private var failed = false
    private let discardTitle: LocalizedStringResource = "Experimententwurf verwerfen?"

    init(planning: PlanningModel, prefill: ExperimentPlan? = nil) {
        self.planning = planning
        let start = planning.today
        let calendar = planning.calendar
        let initial = ExperimentKind.buffer.draft(start: start, calendar: calendar)
        _draft = State(initialValue: prefill ?? initial)
        _weekText = State(initialValue: String(prefill?.weeks ?? initial.weeks))
        _templateDefaults = State(initialValue: Dictionary(uniqueKeysWithValues: ExperimentKind.allCases.map { kind in
            (kind, kind == .buffer ? initial : kind.draft(start: start, calendar: calendar))
        }))
    }

    private var calendar: Calendar { planning.calendar }
    private var custom: Bool { draft.kind == .custom }
    private var buffer: Bool { draft.kind == .buffer }
    private var hasChanges: Bool {
        if draft != templateDefaults[draft.kind] { return true }
        // The active draft owns the shared schedule. Inactive drafts can hold older copies of it.
        return drafts.values.contains { $0.withSchedule(from: draft) != templateDefaults[$0.kind] }
    }

    private var earliest: PlanDay { planning.experiments.earliestStart(for: draft) }
    private var scheduled: ExperimentPlan {
        var result = draft
        result.start = max(draft.start, earliest)
        return result
    }

    private var preview: ExperimentSchedule? {
        ExperimentDay.schedule(start: scheduled.start, weekdays: draft.weekdays, weeks: draft.weeks,
                               calendar: calendar, seed: 0)
    }

    var body: some View {
        let edited = hasChanges
        NavigationStack { form }
            .interactiveDismissDisabled(edited)
            .background {
                ExperimentDismissalGuard(edited: edited) { confirmsDiscard = true }
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
            .alert(discardTitle, isPresented: $confirmsDiscard) {
                Button("Entwurf verwerfen", role: .destructive) { dismiss() }
                Button("Weiterbearbeiten", role: .cancel) {}
            }
    }

    private var form: some View {
        Form {
            templateSection
            questionSection
            if buffer { reservationSection }
            scheduleSection
            metricSection
            startSection
        }
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Experiment anlegen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Abbrechen") {
                    if hasChanges { confirmsDiscard = true } else { dismiss() }
                }
            }
        }
        .alert("Experiment konnte nicht starten", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Prüfe das Startdatum und ob schon ein Experiment läuft. Deine Eingaben bleiben im Formular.")
        }
    }

    private var templateSection: some View {
        Section {
            ForEach(ExperimentKind.allCases, id: \.self) { kind in
                FormSelectionButton(isSelected: draft.kind == kind, action: { select(kind) }) {
                    Label(kind.title, systemImage: kind.symbol).foregroundStyle(.primary)
                }
                .accessibilityLabel(kind.title)
                .accessibilityIdentifier("experiment.template.\(kind.rawValue)")
            }
        } header: {
            Text("Was möchtest du vergleichen?").foregroundStyle(.secondaryText)
        }
    }

    private func select(_ kind: ExperimentKind) {
        guard draft.kind != kind, let defaults = templateDefaults[kind] else { return }
        drafts[draft.kind] = draft
        let next = drafts.removeValue(forKey: kind) ?? defaults
        draft = next.withSchedule(from: draft)
    }

    private var questionSection: some View {
        Section {
            TextField("Meine Frage", text: $draft.question, axis: .vertical)
                .font(.headline).accessibilityIdentifier("experiment.question")
            TextField("Meine Vermutung (optional)", text: $draft.prediction, axis: .vertical)
            ForEach(ExperimentArm.allCases, id: \.self) { arm in
                HStack(alignment: .top, spacing: 10) {
                    ExperimentBadge(arm: arm)
                    if custom {
                        if arm == .a {
                            TextField("Variante A", text: $draft.a, axis: .vertical)
                                .accessibilityIdentifier("experiment.variant.a")
                        } else {
                            TextField("Variante B", text: $draft.b, axis: .vertical)
                                .accessibilityIdentifier("experiment.variant.b")
                        }
                    } else {
                        Text(draft.label(arm)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } header: {
            Text("Frage und Varianten").foregroundStyle(.secondaryText)
        } footer: {
            if buffer {
                Text("A lässt direkt nach der letzten Vorlesung 30 Minuten ohne Aufgabe, Termin oder Fahrt. Bei B darfst du spontan Pause machen.")
                    .foregroundStyle(.secondaryText)
            } else {
                Text("Du siehst die Variante in der Tagesansicht. Tagwerk startet keinen Timer und reserviert keine Zeit.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    private var reservationSection: some View {
        Section {
            DatePicker("Ende der Vorlesung", selection: lectureEnd, displayedComponents: .hourAndMinute)
                .accessibilityIdentifier("experiment.lectureEnd")
            if draft.lectureEnd > 1410 {
                Text("Wähle eine Uhrzeit bis 23:30 Uhr.").foregroundStyle(.redText)
            } else {
                LabeledContent("Intern frei halten", value: draft.timeWindow(calendar: calendar))
            }
            if planning.settings.bufferMinutes >= 30 {
                Label("Dein üblicher Terminabstand beträgt bereits mindestens 30 Minuten. Bei einer eingetragenen Vorlesung können A und B gleich ausfallen.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orangeText)
            }
        } header: {
            Text("Nur an A-Tagen").foregroundStyle(.secondaryText)
        } footer: {
            Text("„Tag planen“ lässt die Zeit bei neuen Vorschlägen frei. Der normale Abstand zählt mit. Vorhandene Einträge bleiben stehen. Du kannst den Puffer für einzelne Tage freigeben.")
                .foregroundStyle(.secondaryText)
        }
    }

    private var lectureEnd: Binding<Date> {
        Binding {
            // A stable winter date keeps this wall-clock picker independent of changes on the selected day.
            PlanDay(date: Date(timeIntervalSinceReferenceDate: 0), calendar: calendar)
                .date(wallMinutes: draft.lectureEnd, calendar: calendar)
        } set: { value in
            draft.lectureEnd = calendar.component(.hour, from: value) * 60 + calendar.component(.minute, from: value)
        }
    }

    private var scheduleSection: some View {
        Section {
            DatePicker("Beginn", selection: Binding(
                get: { scheduled.start.startDate(in: calendar) },
                set: { draft.start = PlanDay(date: $0, calendar: calendar) }
            ), in: earliest.startDate(in: calendar)..., displayedComponents: .date)
            if draft.start < earliest {
                Text("Für heute ist die erste mögliche Uhrzeit schon vorbei. Der Vergleich beginnt frühestens morgen.")
                    .font(.footnote).foregroundStyle(.secondaryText)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Dauer in Wochen").font(.subheadline.weight(.medium)).accessibilityHidden(true)
                TextField("Dauer in Wochen", text: Binding(get: { weekText }, set: { text in
                    weekText = text
                    draft.weeks = Int(text) ?? 0
                }))
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Dauer in Wochen")
                .accessibilityHint("Gib eine gerade Zahl ab 2 ein.")
                .accessibilityIdentifier("experiment.weeks")
                if draft.weeks < 2 || !draft.weeks.isMultiple(of: 2) {
                    Text("Gib eine gerade Zahl ab 2 ein.").font(.footnote).foregroundStyle(.redText)
                } else if preview == nil {
                    Text("Das Enddatum liegt außerhalb des Kalenders.").font(.footnote).foregroundStyle(.redText)
                } else {
                    Text("Gib eine gerade Zahl ab 2 ein.").font(.footnote).foregroundStyle(.secondaryText)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Ein bis sieben Wochentage").font(.subheadline.weight(.medium))
                weekdayButtons
            }
            TextField("Wann sind die Tage vergleichbar?", text: $draft.eligibility, axis: .vertical)
                .accessibilityIdentifier("experiment.eligibility")
        } header: {
            Text("Vergleichbare Tage").foregroundStyle(.secondaryText)
        } footer: {
            Text("Wähle Tage, an denen beides möglich ist. Tagwerk bildet Paare aus zwei aufeinanderfolgenden gleichen Wochentagen und lost für jedes Paar einmal die Reihenfolge aus.")
                .foregroundStyle(.secondaryText)
        }
    }

    private var weekdayButtons: some View {
        let short = DateText.shortStandaloneWeekdaySymbols(calendar: calendar)
        let full = DateText.fullWeekdaySymbols(calendar: calendar)
        return WrappingRowLayout(spacing: 4) {
            ForEach(0..<7, id: \.self) { offset in
                let weekday = (calendar.firstWeekday - 1 + offset) % 7 + 1
                let selected = draft.weekdays.contains(weekday)
                Button {
                    if selected { draft.weekdays.remove(weekday) } else { draft.weekdays.insert(weekday) }
                } label: {
                    Text(short[offset]).font(.subheadline.weight(.medium))
                        .frame(minWidth: 44, minHeight: 44)
                        .background(selected ? Color.accentColor.opacity(0.17) : Color.clear, in: Capsule())
                        .overlay { if selected { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
                }
                .buttonStyle(.plain)
                .disabled(selected && draft.weekdays.count == 1)
                .accessibilityLabel(full[offset])
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("experiment.weekday.\(weekday)")
            }
        }
    }

    private var metricSection: some View {
        Section {
            TextField("Frage im Tagesabschluss", text: $draft.metric, axis: .vertical)
                .accessibilityIdentifier("experiment.metric")
            HStack {
                Text(verbatim: "1").bold()
                TextField("Unterer Skalenwert", text: $draft.low, axis: .vertical)
            }
            HStack {
                Text(verbatim: "5").bold()
                TextField("Oberer Skalenwert", text: $draft.high, axis: .vertical)
            }
        } header: {
            Text("Abendfrage").foregroundStyle(.secondaryText)
        } footer: {
            Text("Formuliere die Skala so, dass ein höherer Wert für dich besser ist. Frage, Varianten und Skala bleiben ab dem Start fest.")
                .foregroundStyle(.secondaryText)
        }
    }

    private var startSection: some View {
        Section {
            let days = preview
            if let days, let last = days.last {
                VStack(alignment: .leading, spacing: 5) {
                    if days.count == 2 {
                        Text("2 Tage · 1 Paar").font(.headline)
                    } else {
                        Text("\(days.count) Tage · \(days.count / 2) Paare").font(.headline)
                    }
                    Text(scheduled.period(through: last.day, calendar: calendar)).foregroundStyle(.secondaryText)
                }
            }
            if days != nil && !draft.isValid {
                Text("Fülle alle Pflichtfelder aus. Die Varianten und die beiden Skalenwerte müssen sich jeweils unterscheiden.")
                    .font(.footnote).foregroundStyle(.orangeText)
            }
            Button {
                if buffer { confirmsHold = true } else { start() }
            } label: {
                Label("Experiment starten", systemImage: "play.circle.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(days == nil || !draft.isValid)
            .accessibilityIdentifier("experiment.start")
            .confirmationDialog("Puffer intern frei halten?", isPresented: $confirmsHold, titleVisibility: .visible) {
                Button("Intern frei halten und starten") { start() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("An A-Tagen bleibt \(draft.timeWindow(calendar: calendar)) für „Tag planen“ frei. Es entsteht kein Kalendereintrag.")
            }
        } footer: {
            Text(ExperimentText.privacy).foregroundStyle(.secondaryText)
        }
    }

    private func start() {
        do {
            try planning.experiments.start(scheduled)
            dismiss()
        } catch {
            failed = true
        }
    }
}

private extension ExperimentPlan {
    func withSchedule(from other: Self) -> Self {
        var result = self
        result.start = other.start
        result.weekdays = other.weekdays
        result.weeks = other.weeks
        return result
    }
}

/// SwiftUI blocks the swipe, but has no callback for an attempted dismissal.
/// Intercept only this edited sheet and return clean dismissals to its original delegate.
private struct ExperimentDismissalGuard: UIViewControllerRepresentable {
    let edited: Bool
    let onAttempt: () -> Void

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onAttempt = edited ? onAttempt : nil
        controller.updateDelegate()
        // SwiftUI can install its presentation delegate later in the same update.
        Task { @MainActor [weak controller] in controller?.updateDelegate() }
    }

    static func dismantleUIViewController(_ controller: Controller, coordinator: ()) {
        controller.onAttempt = nil
        controller.updateDelegate()
    }

    final class Controller: UIViewController, UIAdaptivePresentationControllerDelegate {
        var onAttempt: (() -> Void)?
        private weak var sheet: UIPresentationController?
        private weak var original: UIAdaptivePresentationControllerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            updateDelegate()
        }

        func updateDelegate() {
            if onAttempt == nil {
                if sheet?.delegate === self { sheet?.delegate = original }
                sheet = nil
                original = nil
                return
            }
            var host: UIViewController = self
            while let container = host.parent { host = container }
            guard host.presentingViewController != nil, let presentation = host.presentationController,
                  presentation.delegate !== self else { return }
            sheet = presentation
            original = presentation.delegate
            presentation.delegate = self
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            onAttempt == nil
        }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            onAttempt?()
        }
    }
}
