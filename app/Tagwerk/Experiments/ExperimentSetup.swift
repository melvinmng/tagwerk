import SwiftUI
import TagwerkCore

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
    @State private var draft: ExperimentPlan
    @State private var drafts: [ExperimentKind: ExperimentPlan] = [:]
    @State private var confirmsHold = false
    @State private var failed = false

    init(planning: PlanningModel) {
        self.planning = planning
        _draft = State(initialValue: ExperimentKind.buffer.draft(start: planning.today, calendar: planning.calendar))
    }

    private var calendar: Calendar { planning.calendar }
    private var custom: Bool { draft.kind == .custom }
    private var buffer: Bool { draft.kind == .buffer }
    private var earliest: PlanDay { planning.experiments.earliestStart(for: draft) }
    private var scheduled: ExperimentPlan {
        var result = draft
        result.start = max(draft.start, earliest)
        return result
    }

    var body: some View {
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
            ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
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
        guard draft.kind != kind else { return }
        drafts[draft.kind] = draft
        var next = drafts[kind] ?? kind.draft(start: draft.start, calendar: calendar)
        next.start = draft.start
        next.weekdays = draft.weekdays
        next.weeks = draft.weeks
        draft = next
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
                        } else {
                            TextField("Variante B", text: $draft.b, axis: .vertical)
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
            Picker("Dauer", selection: $draft.weeks) {
                Text("4 Wochen").tag(4)
                Text("6 Wochen").tag(6)
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 6) {
                Text("Ein oder zwei Wochentage").font(.subheadline.weight(.medium))
                weekdayButtons
                if draft.weekdays.count == 2 {
                    Text("Zum Wechseln zuerst einen Tag abwählen.").font(.footnote).foregroundStyle(.secondaryText)
                }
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
                        .frame(minWidth: 40, minHeight: 44)
                        .background(selected ? Color.accentColor.opacity(0.17) : Color.clear, in: Capsule())
                        .overlay { if selected { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5) } }
                }
                .buttonStyle(.plain)
                .disabled(selected ? draft.weekdays.count == 1 : draft.weekdays.count == 2)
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
            if let days = ExperimentDay.schedule(start: scheduled.start, weekdays: draft.weekdays, weeks: draft.weeks,
                                                  calendar: calendar, aFirst: { true }), let last = days.last {
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(days.count) Tage · \(days.count / 2) Paare").font(.headline)
                    Text(scheduled.period(through: last.day, calendar: calendar)).foregroundStyle(.secondaryText)
                }
            }
            if !draft.isValid {
                Text("Fülle alle Pflichtfelder aus. Die Varianten und die beiden Skalenwerte müssen sich jeweils unterscheiden.")
                    .font(.footnote).foregroundStyle(.orangeText)
            }
            Button {
                if buffer { confirmsHold = true } else { start() }
            } label: {
                Label("Experiment starten", systemImage: "play.circle.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(!draft.isValid)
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
