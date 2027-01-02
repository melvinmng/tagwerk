import SwiftUI
import TagwerkCore

extension PlaybookHistory {
    static let device: PlaybookHistory = {
        if UITestMode.isActive {
            return PlaybookHistory(directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        }
        return PlaybookHistory(directory: URL.applicationSupportDirectory.appending(path: "PlaybookRuns", directoryHint: .isDirectory))
    }()
}

struct PlaybookHistoryView: View {
    let templates: [PlaybookTemplate]
    @State private var runs: [PlaybookRun]?
    @State private var saved: PlaybookRun?

    var body: some View {
        List {
            if let runs {
                if runs.isEmpty { Text("Noch keine Ausführungen auf diesem Gerät.") }
                ForEach(runs) { run in
                    let title = templates.first { $0.id == run.templateID }?.title
                    PlaybookRunButton(run: run, title: title ?? String(localized: "Vorlage nicht gespeichert")) {
                        saved = run
                    }
                }
            } else {
                Text("Verlauf nicht lesbar. Prüfe die bisherigen Ausführungen vor einer neuen Bestätigung.")
                Button("Erneut versuchen", action: reload)
            }
        }
        .navigationTitle("Bisherige Ausführungen")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reload)
        .sheet(item: $saved) { run in PlaybookRunSheet(run: run) }
    }

    private func reload() { runs = try? PlaybookHistory.device.runs() }
}

struct PlaybookRunButton: View {
    let run: PlaybookRun
    var title: String?
    let open: () -> Void
    @Environment(\.calendar) private var calendar

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 5) {
                if let title { Text(verbatim: title).font(.headline) }
                Text("Zieltermin: \(Text(run.target.startDate(in: calendar), style: .date))")
                Text("Bestätigt: \(run.confirmedAt.formatted(date: .abbreviated, time: .standard))")
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("playbooks.run")
    }
}
