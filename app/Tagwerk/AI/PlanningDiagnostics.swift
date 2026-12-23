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

    /// Older runs store the rule name. Resolve it in the current locale and keep unknown keys readable.
    static func explanation(for key: String) -> String {
        PlanViolation.Reason.allCases.first { String(describing: $0) == key }?.text ?? key
    }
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

    private var duration: String {
        let seconds = run.seconds.formatted(.number.precision(.fractionLength(1)))
        return run.retried ? String(localized: "\(seconds) s · mit Nachfrage") : String(localized: "\(seconds) s")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            AdaptiveValueRow {
                HStack(spacing: 8) {
                    Image(systemName: "calendar").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    WrappingTextLabel(text: PlanScope(rawValue: run.scope)?.title ?? run.scope, style: .headline)
                }
            } value: {
                Text(run.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.subheadline).foregroundStyle(.secondaryText)
            }
            WrappingTextLabel(text: run.model, style: .subheadline, color: UIColor(Color.assistantAccent), bold: true)
            VStack(alignment: .leading, spacing: 5) {
                metric(String(localized: "Gesendet \(run.tasksSent) · Ausgelassen \(run.omitted) · \(run.inputCharacters) Zeichen"))
                metric(String(localized: "\(CapacityText.duration(run.freeMinutes)) frei · zuvor \(CapacityText.duration(run.overbookedBefore)) überbucht"))
                metric(duration)
            }
            VStack(alignment: .leading, spacing: 5) {
                WrappingTextLabel(text: String(localized: "Vorschläge"), style: .subheadline, bold: true)
                if run.scope == PlanScope.day.rawValue || run.blocks > 0 {
                    metric(String(localized: "Zeitblöcke \(run.blocks)"))
                }
                if run.scope != PlanScope.day.rawValue || run.assignments > 0 {
                    metric(String(localized: "Tageszuordnungen \(run.assignments)"))
                }
                metric(String(localized: "Verschiebungen \(run.moves) · Verlängerungen \(run.dayChanges) · P1 ergänzt \(run.addedP1)"))
            }
            if !run.violations.isEmpty {
                ForEach(run.violations.keys.sorted(), id: \.self) { key in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.orangeText).accessibilityHidden(true)
                        WrappingTextLabel(text: PlanningRunLog.explanation(for: key), style: .subheadline)
                        Text("\(run.violations[key, default: 0])×")
                            .fontWeight(.semibold).foregroundStyle(.orangeText).fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .padding(.vertical, 4)
    }

    private func metric(_ text: String) -> some View {
        WrappingTextLabel(text: text, style: .subheadline, color: UIColor(Color.secondaryText))
    }
}
