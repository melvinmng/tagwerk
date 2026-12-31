import SwiftUI
import TagwerkCore

enum ExperimentDestination: Identifiable {
    case create, report(UUID), history

    var id: String {
        switch self {
        case .create: "create"
        case .report(let id): id.uuidString
        case .history: "history"
        }
    }
}

struct ExperimentReviewSection: View {
    let planning: PlanningModel
    @Binding var route: ExperimentDestination?
    private var store: ExperimentStore { planning.experiments }

    var body: some View {
        Section {
            if store.loadFailed {
                Text("Die Experimente konnten nicht geladen werden.").foregroundStyle(.redText)
                Button("Erneut versuchen") { store.reload() }
            } else if let active = store.active {
                Button { route = .report(active.id) } label: {
                    ExperimentReviewRow(experiment: active, today: store.today)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("experiment.open")
            } else {
                Button { route = .create } label: {
                    Label("Experiment anlegen", systemImage: "flask")
                }
                .accessibilityIdentifier("experiment.create")
            }
            if !history.isEmpty {
                Button { route = .history } label: {
                    Label("Frühere Experimente", systemImage: "clock.arrow.circlepath")
                }
                .accessibilityIdentifier("experiment.history")
            }
        } header: {
            Text("Persönliche Experimente").foregroundStyle(.secondaryText)
        } footer: {
            if store.active == nil && !store.loadFailed {
                Text("Vergleiche zwei Varianten im Alltag. Es läuft immer nur ein Experiment. Alle Angaben sind freiwillig.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    private var history: [PersonalExperiment] { store.experiments.filter { !$0.isActive(on: store.today) } }
}

struct ExperimentSheet: View {
    let planning: PlanningModel
    let destination: ExperimentDestination
    @Environment(\.dismiss) private var dismiss
    private var store: ExperimentStore { planning.experiments }

    var body: some View {
        switch destination {
        case .create:
            ExperimentSetup(planning: planning)
        case .report(let id):
            NavigationStack {
                ExperimentReport(planning: planning, id: id)
                    .toolbar { closeButton }
            }
        case .history:
            NavigationStack {
                List(history) { experiment in
                    NavigationLink {
                        ExperimentReport(planning: planning, id: experiment.id)
                    } label: {
                        ExperimentReviewRow(experiment: experiment, today: store.today)
                    }
                }
                .overlay {
                    if history.isEmpty {
                        ContentUnavailableView("Keine früheren Experimente", systemImage: "flask")
                    }
                }
                .navigationTitle("Frühere Experimente")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { closeButton }
            }
        }
    }

    private var history: [PersonalExperiment] { store.experiments.filter { !$0.isActive(on: store.today) } }

    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
    }
}

private struct ExperimentReviewRow: View {
    let experiment: PersonalExperiment
    let today: PlanDay

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(experiment.status(on: today), systemImage: experiment.plan.kind.symbol)
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondaryText)
            Text(experiment.plan.question).font(.headline).fixedSize(horizontal: false, vertical: true)
            Text(experiment.coverage).font(.subheadline).foregroundStyle(.secondaryText)
            ProgressView(value: Double(experiment.rated), total: Double(experiment.dayCount))
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ExperimentReport: View {
    let planning: PlanningModel
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var omitMarked = false
    @State private var pairOffset = 0
    @State private var stopping = false
    @State private var deleting = false
    @State private var failed = false
    private var store: ExperimentStore { planning.experiments }

    var body: some View {
        List {
            if let experiment = store.experiment(id) {
                let results = ExperimentComparison(days: experiment.days, omittingMarked: omitMarked)
                overview(experiment)
                ExperimentResults(experiment: experiment, results: results, omitMarked: $omitMarked)
                pairs(results, experiment: experiment)
                conclusion(experiment)
                management(experiment)
            }
        }
        .navigationTitle("Experiment")
        .navigationBarTitleDisplayMode(.inline)
        .alert(ExperimentText.saveError, isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    @ViewBuilder
    private func overview(_ experiment: PersonalExperiment) -> some View {
        let setup = experiment.plan
        let date = setup.period(through: experiment.end, calendar: store.calendar)
        DaylightHeader(evening: true, title: setup.question, detail: "\(experiment.status(on: store.today)) · \(date)")
        Section {
            ForEach(ExperimentArm.allCases, id: \.self) { arm in
                HStack(spacing: 10) {
                    ExperimentBadge(arm: arm)
                    Text(setup.label(arm))
                }
                .accessibilityElement(children: .combine)
            }
            if setup.kind == .buffer {
                LabeledContent("Puffer an A-Tagen", value: setup.timeWindow(calendar: store.calendar))
            }
            DisclosureGroup("Frage und Bedingungen") {
                if !setup.prediction.isEmpty {
                    LabeledContent("Meine Vermutung", value: setup.prediction)
                }
                Text(setup.eligibility)
                Text(setup.metric)
                Text(verbatim: "1 · \(setup.low)\n5 · \(setup.high)").foregroundStyle(.secondaryText)
            }
            if let stopped = experiment.details.stoppedOn {
                LabeledContent("Vorzeitig beendet", value: DateText.numericDate(stopped, calendar: store.calendar))
            }
        } header: {
            Text("Gesamter Versuch").foregroundStyle(.secondaryText)
        }
    }

    private func pairs(_ results: ExperimentComparison, experiment: PersonalExperiment) -> some View {
        let pageSize = 14
        let total = experiment.dayCount / 2
        let upper = min(total, pairOffset + pageSize)
        let visible = experiment.pairs(in: pairOffset..<upper, results: results)
        return Section {
            if total > pageSize {
                Text("Paare \(pairOffset + 1) bis \(upper) von \(total)").font(.headline)
                Button("Vorherige Paare") { pairOffset = max(0, pairOffset - pageSize) }
                    .disabled(pairOffset == 0)
                Button("Nächste Paare") { pairOffset = upper }
                    .disabled(upper == total)
            }
            ForEach(visible) { pair in
                DisclosureGroup {
                    ForEach([pair.a, pair.b]) { entry in
                        if experiment.canRecord(on: entry.day, today: store.today) {
                            NavigationLink {
                                ExperimentDayReview(planning: planning, id: id, date: entry.day)
                            } label: {
                                entryLabel(entry, experiment)
                            }
                            .accessibilityIdentifier("experiment.day.\(entry.day.dayKey)")
                        } else {
                            entryLabel(entry, experiment)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        pairLine(pair.a, experiment)
                        pairLine(pair.b, experiment)
                        if omitMarked && pair.complete && pair.marked {
                            Text("Im gefilterten Vergleich ausgeblendet").font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                }
                .accessibilityIdentifier("experiment.pair.\(pair.id.dayKey)")
            }
        } header: {
            Text("Alle Tagespaare").foregroundStyle(.secondaryText)
        } footer: {
            Text("Öffne ein Paar, um den Ablauf zu sehen oder einen Eintrag zu korrigieren. Fehlende Tage werden nicht ersetzt.")
                .foregroundStyle(.secondaryText)
        }
    }

    private func pairLine(_ entry: ExperimentDay, _ experiment: PersonalExperiment) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { pairSummary(entry, experiment) }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 4) { pairSummary(entry, experiment) }
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func pairSummary(_ entry: ExperimentDay, _ experiment: PersonalExperiment) -> some View {
        ExperimentBadge(arm: entry.arm)
        Text(ExperimentText.date(entry.day, calendar: store.calendar)).monospacedDigit()
        if entry.context != nil { Image(systemName: "flag.fill").foregroundStyle(.orangeText).accessibilityLabel("Besonderheit") }
        Text(experiment.dayStatus(entry, today: store.today))
            .monospacedDigit().foregroundStyle(entry.rating == nil ? Color.secondaryText : Color.primary)
    }

    private func entryLabel(_ entry: ExperimentDay, _ experiment: PersonalExperiment) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(ExperimentText.date(entry.day, calendar: store.calendar)).font(.subheadline.bold())
            Text(experiment.plan.label(entry.arm))
            if let actual = entry.actual {
                let choice = experiment.plan.kind.answer(actual, calendar: store.calendar)
                Text(verbatim: "\(experiment.plan.kind.actualQuestion) \(choice)")
            }
            if let context = entry.context { Label(context.title, systemImage: "flag") }
            if entry.released { Label("Puffer freigegeben", systemImage: "pause.circle") }
            if entry.hadConflict == true { Label("Puffer unterbrochen", systemImage: "exclamationmark.triangle") }
        }
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func conclusion(_ experiment: PersonalExperiment) -> some View {
        Section {
            Menu {
                ForEach(ExperimentConclusion.allCases, id: \.self) { choice in
                    Button(choice.title) { saveConclusion(choice) }
                }
                if experiment.details.conclusion != nil {
                    Button("Fazit entfernen") { saveConclusion(nil) }
                }
            } label: {
                Label(experiment.details.conclusion?.title ?? String(localized: "Fazit festhalten"), systemImage: "text.badge.checkmark")
            }
            .accessibilityIdentifier("experiment.conclusion")
        } header: {
            Text("Mein Fazit").foregroundStyle(.secondaryText)
        } footer: {
            Text("Deine Entscheidung bleibt eine Notiz im Experiment. Sie ändert keine Gewohnheiten oder Termine.")
                .foregroundStyle(.secondaryText)
        }
    }

    private func saveConclusion(_ value: ExperimentConclusion?) {
        do { try store.conclude(id, with: value) } catch { failed = true }
    }

    private func management(_ experiment: PersonalExperiment) -> some View {
        Section {
            if experiment.isActive(on: store.today) {
                Button("Vorzeitig beenden") { stopping = true }
                    .accessibilityIdentifier("experiment.stop")
                    .confirmationDialog("Experiment vorzeitig beenden?", isPresented: $stopping, titleVisibility: .visible) {
                        Button("Experiment beenden", role: .destructive) {
                            do { try store.stop(id) } catch { failed = true }
                        }
                        Button("Abbrechen", role: .cancel) {}
                    } message: {
                        Text("Die bisherigen Beobachtungen bleiben sichtbar. Weitere Hinweise und Freihaltungen enden sofort.")
                    }
            }
            Button("Experiment löschen", role: .destructive) { deleting = true }
                .accessibilityIdentifier("experiment.delete")
                .confirmationDialog("Experiment endgültig löschen?", isPresented: $deleting, titleVisibility: .visible) {
                    Button("Endgültig löschen", role: .destructive) {
                        do {
                            try store.delete(id)
                            dismiss()
                        } catch { failed = true }
                    }
                    Button("Abbrechen", role: .cancel) {}
                } message: {
                    Text("Frage, Plan, Antworten und Fazit werden entfernt. Termine, Fokuszeiten und Gewohnheiten bleiben erhalten.")
                }
        } footer: {
            Text(ExperimentText.privacy).foregroundStyle(.secondaryText)
        }
    }
}

private struct ExperimentDayReview: View {
    let planning: PlanningModel
    let id: UUID
    let date: PlanDay

    var body: some View {
        Form {
            if let experiment = planning.experiments.experiment(id), let entry = experiment.entry(on: date) {
                ExperimentEntrySection(planning: planning, experiment: experiment, entry: entry)
                if let first = entry.firstEntry, let last = entry.lastEdit {
                    Section {
                        LabeledContent("Erste Eingabe", value: first.formatted(date: .abbreviated, time: .shortened))
                        if first != last {
                            LabeledContent("Zuletzt geändert", value: last.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                }
            }
        }
        .navigationTitle(DateText.numericDate(date, calendar: planning.calendar))
        .navigationBarTitleDisplayMode(.inline)
    }
}
