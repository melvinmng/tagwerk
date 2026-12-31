import SwiftData
import SwiftUI
import TagwerkCore

struct StudyGoalsPage: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @Query private var records: [StudyGoalRecord]
    @State private var editor: StudyEditorTarget?
    @State private var review: StudyReviewTarget?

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
        List {
            if let values = try? StudyGoalBackup.validate(records.map(StudyGoalBackup.init)) {
                Button { editor = StudyEditorTarget() } label: {
                    Label("Lernziel anlegen", systemImage: "plus")
                }
                .accessibilityIdentifier("study.addGoal")
                if values.isEmpty {
                    Text("Lege zuerst eine Prüfung mit Frist an. Teile den Stoff danach in Lerneinheiten auf.")
                } else {
                    if values.contains(where: { !$0.goal.units.isEmpty }) {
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
                        section(value)
                    }
                }
            } else {
                Text("Die Lernziele lassen sich nicht lesen. Die Daten bleiben unverändert.")
            }
        }
        .task(id: revision) { await reload() }
        .refreshable { retry += 1 }
        .navigationTitle("Lernziele")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .sheet(item: $editor) { StudyEditor(target: $0, store: store) }
        .sheet(item: $review) { StudyReview(target: $0, store: store) }
    }

    private func section(_ value: StudyGoalArchive) -> some View {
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
            if !goal.units.isEmpty, let schedule {
                if let load = schedule.plan.goals.first(where: { $0.goalID == goal.id }) {
                    demand(load, goal: goal)
                } else if schedule.excludedGoalIDs.contains(goal.id) {
                    Text("Der Kalenderzeitraum umfasst vier Jahre. Spätere Fristen fehlen in der Berechnung.")
                        .foregroundStyle(.orangeText)
                } else if schedule.plan.unresolvedGoalIDs.contains(goal.id) {
                    Text("Prüfungstermin nicht bestätigt. Dieses Ziel fehlt in der Berechnung.")
                        .foregroundStyle(.orangeText)
                }
            }
            ForEach(goal.units) { unit in
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: unit.title).font(.headline)
                    if let due = unit.schedule?.dueDay {
                        Text("Nächster Abruf am \(studyDate(due))")
                    } else {
                        Text("Noch nicht bewertet")
                    }
                    Button { review = StudyReviewTarget(original: value, unit: unit) } label: {
                        Text("Abruf bewerten").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Abruf bewerten für \(unit.title)")
                    Button { editor = StudyEditorTarget(original: value, unit: unit, editsUnit: true) } label: {
                        Text("Einheit bearbeiten").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Einheit bearbeiten: \(unit.title)")
                }
                .buttonStyle(.borderless)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button { editor = StudyEditorTarget(original: value, editsUnit: true) } label: {
                Label("Einheit hinzufügen", systemImage: "plus")
            }
            .accessibilityLabel("Einheit hinzufügen zu \(goal.title)")
        }
    }

    private func reload() async {
        guard scenePhase == .active else { return }
        schedule = nil
        failure = nil
        do {
            guard try store.load().contains(where: { !$0.goal.units.isEmpty }) else { return }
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
            Text("Erstes Lernen: \(Int(clamping: initial)) Min.")
            Text("Wiederholungen: \(Int(clamping: reviews)) Min.")
            Text("Fehlende Lernzeit: \(load.shortfallMinutes) Min.")
                .foregroundStyle(load.shortfallMinutes > 0 ? Color.orangeText : Color.primary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

func studyDate(_ day: PlanDay) -> String {
    day.startDate(in: .tagwerk).formatted(date: .abbreviated, time: .omitted)
}

private struct StudyReviewTarget: Identifiable {
    let id = UUID()
    let original: StudyGoalArchive
    let unit: StudyUnit
}

private extension RecallRating {
    var studyLabel: LocalizedStringResource {
        switch self {
        case .easy: "Leicht erinnert"
        case .hard: "Mit Mühe erinnert"
        case .again: "Nicht erinnert"
        }
    }
}

private struct StudyReview: View {
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    let target: StudyReviewTarget
    let store: StudyGoalStore

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: target.unit.title).font(.headline)
                    if let prompt = target.unit.prompt { Text(verbatim: prompt) }
                }
                Section("Wie gut konntest du dich erinnern?") {
                    ForEach(RecallRating.allCases, id: \.rawValue) { rating in
                        Button { rate(rating) } label: {
                            Text(rating.studyLabel).fixedSize(horizontal: false, vertical: true)
                        }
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
            .navigationTitle("Abruf bewerten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
            }
            .alert("Bewertung nicht gespeichert", isPresented: $failed) {
                Button("Schließen") { dismiss() }
            } message: {
                Text("Prüfe den aktuellen Lernstand und versuche es erneut.")
            }
        }
    }

    private func rate(_ rating: RecallRating) {
        do {
            try store.record(.init(id: target.id, unitID: target.unit.id, day: PlanDay(date: .now, calendar: .tagwerk),
                                   rating: rating), in: target.original)
            dismiss()
        } catch { failed = true }
    }
}
