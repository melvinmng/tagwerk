import SwiftUI
import TagwerkCore

/// Show the same criteria before confirmation and in the filtered list. Never display raw project identifiers.
struct FocusTaskFilterSummary: View {
    @Environment(AppEnvironment.self) private var environment
    let name: String
    let filter: FocusTaskFilter

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Aufgabenfilter · \(name)")
                .font(.headline)
                .foregroundStyle(.primary)
            if !filter.sources.isEmpty {
                let names = TaskSource.allCases.filter { filter.sources.contains($0) }.map { sourceName($0) }
                Text("Quellen · \(names.formatted(.list(type: .or)))")
            }
            if !filter.labels.isEmpty {
                Text("Labels · \(filter.labels.sorted().formatted(.list(type: .or)))")
            }
            if !filter.projectKeys.isEmpty {
                let names = environment.taskList.focusProjectNames(for: filter.projectKeys)
                Text("Projekte · \(names.formatted(.list(type: .or)))")
            }
            Text("Während des Fokus ersetzt dieser Filter die manuelle Auswahl.")
                .foregroundStyle(.secondaryText)
        }
        .font(.subheadline)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func sourceName(_ source: TaskSource) -> String {
        let title = TaskInboxSnapshot(environment: environment).title(source)
        let list = environment.taskList
        guard list.focusSourceAllowed(source), list.provider(for: source) != nil else {
            return String(localized: "\(title) (nicht verfügbar)")
        }
        return title
    }
}
