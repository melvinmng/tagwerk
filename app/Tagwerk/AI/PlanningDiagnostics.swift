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

/// A local, user-requested inspection is independent of either upload permission.
/// Previous versions stored a history. Keep it readable and deletable, but never append to it.
@MainActor @Observable
final class PlanningDiagnostics {
    static let shared = PlanningDiagnostics()
    static let key = "tagwerk.aiPlanningRuns"
    private let defaults: UserDefaults
    private(set) var requested = false
    private var revision = 0
    private var latest: PlanningRunLog?
    private var clearedHistory = false

    struct Capture {
        fileprivate let revision: Int
        let started: Date
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var runs: [PlanningRunLog] {
        let current = [latest].compactMap { $0 }
        guard !clearedHistory, let data = defaults.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode([PlanningRunLog].self, from: data) else { return current }
        return saved + current
    }

    func requestNext() {
        revision += 1
        requested = true
    }

    func begin() -> Capture? {
        guard requested else { return nil }
        requested = false
        return Capture(revision: revision, started: .now)
    }

    func finish(_ capture: Capture, run: PlanningRunLog) {
        guard capture.revision == revision else { return }
        revision += 1
        latest = run
    }

    func endSession() {
        revision += 1
        requested = false
        latest = nil
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
        clearedHistory = true
        endSession()
    }
}

/// Settings › KI › Diagnose: a single, local inspection and any legacy records, newest first.
struct PlanningDiagnosticsView: View {
    var loadRuns: @MainActor () -> [PlanningRunLog] = { PlanningDiagnostics.shared.runs }
    var clearRuns: @MainActor () -> Void = { PlanningDiagnostics.shared.clear() }
    private let diagnostics = PlanningDiagnostics.shared

    var body: some View {
        let runs = loadRuns()
        List {
            Section {
                if diagnostics.requested {
                    WrappingActionButton(title: String(localized: "Lokale Prüfung abbrechen")) {
                        diagnostics.endSession()
                    }
                } else {
                    WrappingActionButton(title: String(localized: "Nächste KI-Planung lokal prüfen")) {
                        diagnostics.requestNext()
                    }
                }
                WrappingTextLabel(text: String(localized: "Für einen Lauf werden Zeitpunkt, Modell, Dauer und Zähler nur hier angezeigt. Die Prüfung endet beim Wechsel in den Hintergrund. Ältere Einträge kannst du mit „Leeren“ löschen."),
                                  style: .subheadline, color: UIColor(Color.secondaryText))
            }
            if runs.isEmpty {
                ContentUnavailableView("Noch keine Planung protokolliert.", systemImage: "calendar.badge.clock")
            }
            ForEach(runs.reversed()) { run in
                Section { PlanningRunRow(run: run) }
            }
        }
        .navigationTitle("Diagnose")
        .toolbar {
            Button("Leeren", role: .destructive) { clearRuns() }
        }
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
                WrappingTextLabel(text: run.date.formatted(date: .abbreviated, time: .shortened),
                                  style: .subheadline, color: UIColor(Color.secondaryText),
                                  identifier: "diagnostics.timestamp", compact: true, digitWeight: .regular)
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
