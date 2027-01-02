import SwiftData
import SwiftUI
import TagwerkCore

struct StudyGoalsPage: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Query private var records: [StudyGoalRecord]
    @State private var editor: StudyEditorTarget?
    @State private var review: StudyReviewTarget?
    @State private var practice: StudyGoalArchive?
    @State private var sources: StudySourceTarget?

    @State private var schedule: StudySchedule?
    @State private var failure: LocalizedStringResource?
    @State private var retry = 0

    private struct Revision: Equatable {
        let goals: [StudyGoalBackup]
        let changes: Int
        let reload: Int
        let active: Bool
        let retry: Int
    }

    private var revision: Revision {
        Revision(goals: records.map(StudyGoalBackup.init), changes: environment.storeChangesHandled,
                 reload: environment.planning.pendingClearToken, active: scenePhase == .active, retry: retry)
    }

    private var store: StudyGoalStore {
        StudyGoalStore(context: environment.modelContainer.mainContext, settings: environment.settings)
    }

    var body: some View {
        let current = schedule.flatMap { $0.cardsAreCurrent(in: environment.planning) ? $0 : nil }
        LearningList {
            if let values = try? StudyGoalBackup.validate(records.map(StudyGoalBackup.init)) {
                Section("Lernziele") {
                    Button { editor = StudyEditorTarget() } label: {
                        FormActionLabel("Lernziel anlegen", systemImage: "plus")
                    }
                    .accessibilityIdentifier("study.addGoal")
                    if values.isEmpty { StudyExamExample() }
                }
                if !values.isEmpty {
                    if values.contains(where: { $0.goal.hasStudyMaterial }) {
                        if let schedule {
                            StudyScheduleSection(schedule: schedule, archives: values) { retry += 1 }
                        } else if let failure {
                            Text(failure)
                            Button("Erneut versuchen") { retry += 1 }
                        } else {
                            ProgressView("Lernplan wird berechnet …")
                        }
                    }
                    ForEach(values.sorted { ($0.goal.title, $0.id) < ($1.goal.title, $1.id) }) { value in
                        section(value, schedule: current)
                    }
                }
            } else {
                Text("Die Lernziele lassen sich nicht lesen. Die Daten bleiben unverändert.")
            }
        }
        .task(id: revision) { await reload() }
        .refreshable { retry += 1 }
        .sheet(item: $practice, onDismiss: { retry += 1 }) { goal in
            RecallStudyView(minutes: 0, exam: goal)
        }
        .sheet(item: $editor) { StudyEditor(target: $0, store: store) }
        .sheet(item: $sources) { StudySourcePicker(target: $0) }
        .sheet(item: $review) { StudyReview(target: $0, store: store) }
    }

    private func section(_ value: StudyGoalArchive, schedule: StudySchedule?) -> some View {
        let goal = value.goal
        return Section {
            Button { editor = StudyEditorTarget(original: value) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: goal.title).font(.headline)
                    switch goal.exam {
                    case .manual(let day):
                        Text("Frist am \(studyDate(day))")
                    case .event:
                        Text("Verknüpfter Prüfungstermin")
                    }
                    Text("Puffertage: \(goal.bufferDays)")
                    Text("Lernziel bearbeiten").foregroundStyle(.tint)
                }
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            if goal.hasStudyMaterial, let schedule {
                if let load = schedule.plan.goals.first(where: { $0.goalID == goal.id }) {
                    demand(load, goal: goal)
                    if let due = load.cards?.dueNow, due > 0 {
                        Button { practice = value } label: {
                            Label("Für diese Prüfung üben (\(due))", systemImage: "play.fill")
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("study.practiceCards")
                    }
                } else if schedule.excludedGoalIDs.contains(goal.id) {
                    Text("Dieses Ziel fehlt in der Berechnung. Prüfe das Prüfungsdatum oder versuche es später erneut.")
                        .foregroundStyle(.orangeText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityValue(Text(verbatim: goal.title))
                        .accessibilityIdentifier("study.excluded")
                } else if schedule.plan.unresolvedGoalIDs.contains(goal.id) {
                    Text("Prüfungstermin nicht bestätigt. Dieses Ziel fehlt in der Berechnung.")
                        .foregroundStyle(.orangeText)
                }
            }
            ForEach(goal.units) { unit in
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: unit.title).font(.headline)
                    ForEach(unit.sources.indices, id: \.self) { index in
                        StudySourceLabel(source: unit.sources[index]).font(.subheadline)
                    }
                    if let due = unit.schedule?.dueDay {
                        Text("Nächster Abruf am \(studyDate(due))")
                    } else {
                        Text("Noch nicht bewertet")
                    }
                    focusAction(value, unit: unit)
                    Button { review = StudyReviewTarget(goalID: goal.id, unitID: unit.id, original: value) } label: {
                        Text("Abruf bewerten").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Abruf bewerten für \(unit.title)")
                    Button { editor = StudyEditorTarget(original: value, unit: unit, editsUnit: true) } label: {
                        Text("Einheit bearbeiten").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Einheit bearbeiten: \(unit.title)")
                    Button { sources = StudySourceTarget(original: value, unit: unit) } label: {
                        Text("Quellen bearbeiten").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Quellen bearbeiten für \(unit.title)")
                }
                .buttonStyle(.borderless)
                .fixedSize(horizontal: false, vertical: true)
            }
            if !goal.hasStudyMaterial {
                Text("Mit der ersten Lerneinheit kann Tagwerk berechnen, wie viel Zeit du bis zur Prüfung brauchst.")
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("study.firstUnit")
            }
            Button { editor = StudyEditorTarget(original: value, editsUnit: true) } label: {
                FormActionLabel("Einheit hinzufügen", systemImage: "plus")
            }
            .accessibilityIdentifier("study.addUnit")
            .accessibilityLabel("Einheit hinzufügen zu \(goal.title)")
            Button { sources = StudySourceTarget(original: value) } label: {
                FormActionLabel("Einheit aus Quelle", systemImage: "link")
            }
            .accessibilityLabel("Einheit aus Quelle hinzufügen zu \(goal.title)")
        }
    }

    @ViewBuilder private func focusAction(_ value: StudyGoalArchive, unit: StudyUnit) -> some View {
        let focus = environment.focus
        if let session = focus.session,
           session.study?.original == value, session.study?.unit.id == unit.id {
            Button { focus.isPresented = true } label: {
                Text("Fokus-Timer öffnen")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityValue(Text(verbatim: unit.title))
            .accessibilityIdentifier("study.openTimer")
        } else if focus.isRunning || focus.pendingStart != nil {
            Text("Ein anderer Fokus läuft.").foregroundStyle(.secondaryText)
        } else {
            Button {
                Task { await focus.requestStudyFocus(goalID: value.id, unitID: unit.id, original: value) }
            } label: {
                Label("Lernfokus starten", systemImage: "timer")
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Lernfokus starten für \(unit.title)")
            .accessibilityValue(Text(verbatim: value.goal.title))
            .accessibilityIdentifier("study.startFocus")
        }
    }

    private func reload() async {
        guard scenePhase == .active else { return }
        schedule = nil
        failure = nil
        do {
            guard try store.load().contains(where: { $0.goal.hasStudyMaterial }) else { return }
            schedule = try await store.schedule(using: environment.deadlineCapacity)
        } catch {
            if !Task.isCancelled { failure = "Der Lernbedarf lässt sich noch nicht berechnen." }
        }
    }

    private func demand(_ load: StudyPlan.GoalLoad, goal: StudyGoal) -> some View {
        let initial = load.units.reduce(Int128.zero) { $0 + Int128($1.initialMinutes) }
        let minutes = Dictionary(uniqueKeysWithValues: goal.units.map { ($0.id, $0.reviewMinutes) })
        let reviews = load.units.reduce(Int128.zero) { sum, unit in
            sum + Int128(unit.requiredReviews) * Int128(minutes[unit.unitID] ?? 0)
        }
        return VStack(alignment: .leading, spacing: 5) {
            if case .event = goal.exam { Text("Frist am \(studyDate(load.examDay))") }
            if let last = load.lastStudyDay {
                Text("Letzter Lerntag: \(studyDate(last))")
            } else {
                Text("Vor der Frist bleibt kein Lerntag mehr.")
            }
            if let cards = load.cards {
                Text("Lernkarten: \(cards.visibleCount)")
                if let after = cards.nextDueAfterExam, cards.visibleCount > 0, load.examDay >= environment.recallDay {
                    let share = Double(after) / Double(cards.visibleCount)
                    ProgressView(value: share) {
                        Text("Erst nach der Prüfung wieder fällig: \(after) von \(cards.visibleCount)")
                    } currentValueLabel: {
                        Text(share, format: .percent.precision(.fractionLength(0)))
                    }
                }
                Text("Neue Karten: \(cards.initialSeconds) Sek. · Wiederholungen: \(cards.reviewSeconds) Sek.")
            }
            if !goal.units.isEmpty {
                Text("Erstes Lernen: \(Int(clamping: initial)) Min.")
                Text("Wiederholungen: \(Int(clamping: reviews)) Min.")
            }
            Text("Fehlende Lernzeit: \(load.shortfallMinutes) Min.")
                .foregroundStyle(load.shortfallMinutes > 0 ? Color.orangeText : Color.primary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct StudyExamExample: View {
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Was schaffe ich bis zur Prüfung?")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("Vergleiche die Minuten für Lernen und Wiederholen mit der freien Zeit in deinem Kalender.")
                .foregroundStyle(.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        Button { expanded.toggle() } label: {
            FormActionLabel("Beispiel · Statistik am 18. Juni", systemImage: expanded ? "chevron.up" : "chevron.down")
        }
        .accessibilityValue(expanded ? Text("Aufgeklappt") : Text("Eingeklappt"))
        .accessibilityIdentifier("study.example")
        if expanded {
            Text("Für die Einheit „Konfidenzintervalle“ planst du 30 Minuten zum Lernen und 5 Minuten pro Wiederholung ein.")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("study.example.time")
            Text("Wähle die Einheit für heute aus. Erst wenn du den Tagesplan bestätigst, wird die Lernzeit im Kalender gebucht.")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("study.example.booking")
            Text("Kannst du ein Konfidenzintervall aus dem Kopf erklären? Bewerte nach dem Lernen, wie gut das ging. Deine Bewertung bestimmt den Termin für die nächste Wiederholung.")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("study.example.recall")
        }
    }
}

func studyDate(_ day: PlanDay) -> String {
    day.startDate(in: .tagwerk).formatted(date: .abbreviated, time: .omitted)
}

private extension RecallRating {
    var studyGrade: LocalizedStringResource {
        switch self {
        case .easy: "Sitzt"
        case .good: "Gut"
        case .hard: "Wackelt"
        case .again: "Neu"
        }
    }

    var studyLabel: LocalizedStringResource {
        switch self {
        case .easy: "Leicht erinnert"
        case .good: "Gut erinnert"
        case .hard: "Mit Mühe erinnert"
        case .again: "Nicht erinnert"
        }
    }
}

struct StudyReview: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var failed = false
    @State private var nextReview: PlanDay?
    @AccessibilityFocusState private var announcesDate: Bool
    let target: StudyReviewTarget
    let store: StudyGoalStore
    var fromFocus = false

    var body: some View {
        NavigationStack {
            List {
                if scenePhase != .active {
                    ProgressView()
                } else if let nextReview {
                    Text("Nächster Abruf am \(studyDate(nextReview))")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("study.nextReview")
                        .accessibilityFocused($announcesDate)
                        .onAppear { announcesDate = true }
                } else if (try? environment.focus.validateStudy(target)) == nil {
                    Text("Die Lerneinheit hat sich geändert oder ist nicht mehr verfügbar. Es wurde nichts bewertet.")
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    questions
                }
            }
            .navigationTitle("Abruf bewerten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(nextReview == nil ? .cancel : .close) { dismiss() }
                        .accessibilityIdentifier("study.closeReview")
                }
            }
            .alert("Bewertung nicht gespeichert", isPresented: $failed) {
                Button("Schließen") { dismiss() }
            } message: {
                Text("Prüfe den aktuellen Lernstand und versuche es erneut.")
            }
        }
    }

    @ViewBuilder private var questions: some View {
        Section {
            Text(verbatim: target.original.goal.title).foregroundStyle(.secondaryText)
            Text(verbatim: target.unit.title).font(.headline)
            ForEach(target.unit.sources.indices, id: \.self) { index in
                StudySourceLabel(source: target.unit.sources[index])
            }
            if let prompt = target.unit.prompt { Text(verbatim: prompt) }
        }
        .fixedSize(horizontal: false, vertical: true)
        Section("Wie gut konntest du dich erinnern?") {
            ForEach([RecallRating.easy, .hard, .again], id: \.rawValue) { rating in
                Button { rate(rating) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rating.studyGrade).font(.headline)
                        Text(rating.studyLabel).foregroundStyle(.secondaryText)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(rating.studyGrade))
                .accessibilityValue(Text(rating.studyLabel))
                .accessibilityIdentifier("study.rate.\(rating.rawValue)")
            }
        }
        let answers = target.original.answers.reversed().filter { $0.unitID == target.unit.id }
        if !answers.isEmpty {
            Section("Bisherige Abrufe") {
                ForEach(answers) { answer in
                    VStack(alignment: .leading) {
                        Text(verbatim: studyDate(answer.day)).foregroundStyle(.secondaryText)
                        Text(answer.rating.studyLabel)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func rate(_ rating: RecallRating) {
        guard scenePhase == .active, nextReview == nil, !failed else { return }
        do {
            if fromFocus {
                nextReview = try environment.focus.recordStudyReview(target, rating: rating, in: store)
            } else {
                try environment.focus.validateStudy(target)
                let answer = target.answer(rating, on: PlanDay(date: .now, calendar: .tagwerk))
                nextReview = try store.record(answer, in: target.original)
            }
        } catch { failed = true }
    }
}
