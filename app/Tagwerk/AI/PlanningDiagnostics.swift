import SwiftUI
import TagwerkCore

/// Numbers of one planning run for tuning the selection rules (proposal 2026-11-18, §6). No titles, no IDs.
struct PlanningRunLog: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var scope: String
    var tasksSent: Int
    var omitted: Int
    var freeMinutes: Int
    var inputCharacters: Int
    var model: String
    var seconds: Double
    var retried: Bool
    var blocks: Int
    var assignments: Int
    var moves: Int
    var dayChanges: Int
    var addedP1: Int
    var violations: [String: Int]
    var overbookedBefore: Int
}

/// Keeps the last 50 runs on this device (UserDefaults; numbers only).
@MainActor
final class PlanningDiagnostics {
    static let shared = PlanningDiagnostics()
    static let key = "tagwerk.aiPlanningRuns"
    static let limit = 50
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var runs: [PlanningRunLog] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([PlanningRunLog].self, from: data)) ?? []
    }

    func append(_ run: PlanningRunLog) {
        let all = Array((runs + [run]).suffix(Self.limit))
        defaults.set(try? JSONEncoder().encode(all), forKey: Self.key)
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}

/// Settings › KI › Diagnose: the logged numbers, newest first.
struct PlanningDiagnosticsView: View {
    var loadRuns: @MainActor () -> [PlanningRunLog] = { PlanningDiagnostics.shared.runs }
    var clearRuns: @MainActor () -> Void = { PlanningDiagnostics.shared.clear() }
    @State private var runs: [PlanningRunLog] = []

    var body: some View {
        List {
            ForEach(runs.reversed()) { run in
                Section { PlanningRunRow(run: run) }
            }
        }
        .overlay {
            if runs.isEmpty {
                ContentUnavailableView("Noch keine Planung protokolliert.", systemImage: "calendar.badge.clock")
            }
        }
        .navigationTitle("Diagnose")
        .toolbar {
            Button("Leeren", role: .destructive) {
                clearRuns()
                runs = []
            }
        }
        .task { runs = loadRuns() }
    }
}

private struct PlanningRunRow: View {
    let run: PlanningRunLog

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveValueRow {
                Label(PlanScope(rawValue: run.scope)?.title ?? run.scope, systemImage: "calendar")
                    .font(.headline)
            } value: {
                Text(run.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline).foregroundStyle(.secondaryText)
            }
            WrappingTextLabel(text: run.model, style: .subheadline, color: UIColor(Color.assistantAccent), bold: true)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(run.tasksSent) Aufgaben gesendet, \(run.omitted) gekürzt · \(run.freeMinutes) min frei · \(run.inputCharacters) Zeichen")
                Text("\(String(format: "%.1f", run.seconds)) s\(run.retried ? " · mit Nachfrage" : "") · Überbuchung vorher \(run.overbookedBefore) min")
            }
            .foregroundStyle(.secondaryText)
            Text("Vorschläge: \(run.blocks) Blöcke, \(run.assignments) Tage, \(run.moves) verschieben, \(run.dayChanges) länger, \(run.addedP1) P1 ergänzt")
            if !run.violations.isEmpty {
                let failures = run.violations.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
                Label("Verstöße: " + failures.joined(separator: ", "), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orangeText)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .padding(.vertical, 4)
    }
}
