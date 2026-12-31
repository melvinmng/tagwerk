import SwiftData
import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

struct PatternResults: View {
    let model: WeekReviewModel
    let request: PatternRequest
    @Environment(AppEnvironment.self) private var environment
    @State private var snapshot: Snapshot?
    @State private var failed = false
    @State private var showingDraft = false
    @State private var document: PatternDocument?
    @State private var exporting = false
    @State private var exportFailed = false

    private struct Snapshot {
        let table: SignalTable
        let comparison: SignalComparison
    }

    private var needsTimers: Bool { request.first == .inBedMinutes || request.second == .inBedMinutes }

    private var historyIncomplete: Bool {
        guard needsTimers, environment.modules.isEnabled(.alarm) else { return false }
        let session = environment.sleepSession
        return session.historyError || (try? session.requireCompleteHistory()) == nil
    }

    private var allowed: Bool {
        UIApplication.shared.isProtectedDataAvailable && environment.modules.isEnabled(.capture)
            && (!needsTimers || environment.modules.isEnabled(.alarm)) && !historyIncomplete
    }

    private var canDraft: Bool {
        guard environment.modules.isEnabled(.experiments) else { return false }
        let store = environment.planning.experiments
        return !store.loadFailed && store.active == nil
    }

    var body: some View {
        List {
            if let snapshot, allowed {
                coverage(snapshot.comparison)
                switch snapshot.comparison.statistics {
                case .success(let stats):
                    statistics(stats, comparison: snapshot.comparison)
                    if canDraft {
                        Section {
                            Button("Experiment entwerfen") { showingDraft = true }
                                .accessibilityIdentifier("patterns.draft")
                        } footer: {
                            Text("Prüfe beide Varianten für einzelne Tage. Erst beim Start wird das Experiment gespeichert.")
                        }
                    }
                case .failure(let reason):
                    if reason == .insufficientPairs {
                        Text("Unter sieben vollständigen Paaren bleiben die Kennzahlen verborgen.")
                            .accessibilityIdentifier("patterns.small")
                    } else {
                        Text("Mindestens ein Signal ist konstant. Eine Rangkorrelation ist nicht definiert.")
                    }
                }
                if snapshot.comparison.n > 0 { exportSection(snapshot.table) }
            } else if historyIncomplete {
                WrappingTextLabel.footnote("Der lokale Schlafverlauf ist unvollständig. Prüfe ihn unter Wecker.")
            } else if failed || !allowed {
                Text("Die lokalen Daten sind nicht verfügbar.")
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Vergleich")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: allowed) {
            if !allowed {
                snapshot = nil
                document = nil
                exporting = false
                showingDraft = false
            } else if snapshot == nil {
                load()
            }
        }
        .sheet(isPresented: $showingDraft) {
            if allowed && environment.modules.isEnabled(.experiments) {
                let planning = environment.planning
                ExperimentSetup(planning: planning, prefill: request.draft(start: planning.today, calendar: planning.calendar))
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: document?.type ?? .json,
                      defaultFilename: "Tagwerk") { result in
            document = nil
            if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError { exportFailed = true }
        }
        .onChange(of: exporting) { _, shown in if !shown { document = nil } }
        .alert("Export fehlgeschlagen", isPresented: $exportFailed) { Button("OK", role: .cancel) {} }
    }

    private func load() {
        guard allowed else { return }
        var steps: [PlanDay: Int] = [:]
        if model.showsSteps && (request.first == .steps || request.second == .steps) {
            steps = environment.habits.facts.steps
            for day in model.review?.days ?? [] {
                if let count = day.steps { steps[day.day] = count }
            }
        }
        let reader = PatternSignalReader(context: environment.modelContainer.mainContext, calendar: model.calendar,
                                         sleepSession: environment.modules.isEnabled(.alarm) ? environment.sleepSession : nil,
                                         now: UITestMode.now(),
                                         countsForeignNutrition: environment.settings.countsForeignNutrition, steps: steps) {
            var excluded = try environment.financeStore.cancellationTaskKeysToExclude()
            excluded.insert(environment.settings.financeBalanceTaskKey)
            return excluded
        }
        do {
            let table = try reader.table(window: request.window, selected: [request.first, request.second], period: request.period)
            snapshot = Snapshot(table: table, comparison: try table.compare(request.first, with: request.second,
                                                                           threshold: request.threshold))
        } catch { failed = true }
    }

    private func coverage(_ comparison: SignalComparison) -> some View {
        Section {
            Text("Explorativ. Ein Zusammenhang belegt keine Ursache.").font(.headline)
            metric("Erstes Signal", request.first.patternTitle)
            metric("Zweites Signal", request.second.patternTitle)
            let start = DateText.numericDate(request.window.lowerBound, calendar: model.calendar)
            let end = DateText.numericDate(request.window.upperBound, calendar: model.calendar)
            metric("Zeitraum", "\(start) – \(end)")
            metric(request.period == .day ? "Tagespaare (n)" : "Wochenpaare (n)", String(comparison.n))
                .accessibilityIdentifier("patterns.n")
            if request.period == .week {
                metric("Ausgeschlossene Wochen einschließlich Randwochen", String(comparison.excludedPeriods.count))
            }
            if comparison.missingDays.isEmpty {
                metric("Fehlende Tage", "0")
            } else {
                NavigationLink {
                    List(comparison.missingDays, id: \.self) { day in
                        Text(DateText.numericDate(day, calendar: model.calendar))
                    }.navigationTitle("Fehlende Tage")
                } label: {
                    metric("Fehlende Tage", String(comparison.missingDays.count))
                }
            }
        } footer: {
            Text("Nur vollständige Paare zählen. Fehlt mindestens ein Wert, bleibt der Tag offen. Der heutige Tag kann noch unvollständig sein.")
        }
    }

    @ViewBuilder private func statistics(_ stats: SignalComparison.Statistics, comparison: SignalComparison) -> some View {
        Section {
            distribution(stats.predictor, title: request.first.patternTitle)
            distribution(stats.outcome, title: request.second.patternTitle)
            metric("Spearman-Rangkorrelation", number(stats.spearman))
                .accessibilityIdentifier("patterns.spearman")
        } footer: {
            Text("Der Interquartilsabstand (IQR) beschreibt die Streuung der mittleren Hälfte. Spearman reicht von −1 (gegenläufig) bis +1 (gleichläufig).")
        }
        Section {
            metric("Grenze für das erste Signal", number(request.threshold))
            metric("Bis einschließlich Grenze (n)", String(comparison.atOrBelowCount))
            metric("Über der Grenze (n)", String(comparison.aboveCount))
            switch stats.contrast {
            case .success(let contrast):
                metric("Median bis einschließlich Grenze", number(contrast.atOrBelow.median))
                metric("Median über der Grenze", number(contrast.above.median))
                metric("Mediandifferenz (obere minus untere Gruppe)", number(contrast.medianDifference))
                metric("95-%-Intervall der Differenz", String(localized: "\(number(contrast.interval95.lowerBound)) bis \(number(contrast.interval95.upperBound))"))
                    .accessibilityIdentifier("patterns.interval")
            case .failure:
                Text("Differenz und Intervall erfordern mindestens sieben Paare je Gruppe.")
            }
        } header: {
            Text(request.second.patternTitle)
        } footer: {
            Text("Das konservative 95-%-Intervall setzt eine vorab festgelegte Grenze und unabhängige, innerhalb jeder Gruppe gleich verteilte Beobachtungen voraus. Zeitliche Abhängigkeiten, Trends und selektive Einträge können täuschen. Mehrfachvergleiche sind nicht korrigiert.")
        }
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...6)))
    }

    private func distribution(_ values: SignalComparison.Distribution, title: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Text("Median \(number(values.median))")
            Text("IQR \(number(values.iqr))")
        }
        .accessibilityElement(children: .combine)
    }

    private func metric(_ label: LocalizedStringResource, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(.secondaryText)
            Text(value).monospacedDigit()
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func exportSection(_ table: SignalTable) -> some View {
        Section {
            Button("CSV exportieren") { export(table, type: .commaSeparatedText) }
                .accessibilityIdentifier("patterns.csv")
            Button("JSON exportieren") { export(table, type: .json) }
                .accessibilityIdentifier("patterns.json")
        } footer: {
            Text("Die unverschlüsselte Datei enthält Datumsangaben und nur die beiden gewählten Messreihen mit Lücken. Wähle „Auf meinem iPhone“ für eine lokale Kopie.")
        }
    }

    private func export(_ table: SignalTable, type: UTType) {
        guard allowed else { return }
        do {
            let data = type == .json ? try table.json() : table.csv()
            document = PatternDocument(data: data, type: type)
            exporting = true
        } catch { exportFailed = true }
    }
}

private struct PatternDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText, .json] }
    let data: Data
    let type: UTType

    init(data: Data, type: UTType) {
        self.data = data
        self.type = type
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.init(data: data, type: configuration.contentType)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
