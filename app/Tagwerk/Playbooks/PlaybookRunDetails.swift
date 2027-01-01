import GitHubKit
import RemindersKit
import SwiftUI
import TagwerkCore

struct PlaybookTaskDetails: View {
    let step: ConfirmedTaskBatch.Step
    var destination: String?
    @Environment(\.calendar) private var calendar
    @Environment(AppEnvironment.self) private var environment

    private var targetName: String {
        let source = PlaybookStep.sourceName(step.target.source)
        if let destination, step.target != .local { return source + " · " + destination }
        switch step.target {
        case .local: return source
        case .reminders(let id):
            let list = environment.playbookLists.first { $0.id == id && $0.sourceID == step.sourceAccountID }
            return source + " · " + (list?.title ?? id)
        case .github(let login, let repository, let projects):
            let catalog = environment.playbookAccountMatches(step) ? environment.gitHub.storedCatalog : nil
            let names = projects.map { id in catalog?.projects.first { $0.id == id }?.title ?? id }
            return ([source, "@" + login, repository] + names).joined(separator: " · ")
        case .jira(let account, let project, let type, _, _, _):
            if environment.playbookAccountMatches(step), let jira = environment.activeJiraInboxSource,
               let scope = jira.catalog.projects.first(where: { $0.id == project }) {
                return [source, jira.account.site.url.absoluteString, jira.account.displayName, scope.title, type]
                    .joined(separator: " · ")
            }
            return [source, account, project, type].joined(separator: " · ")
        }
    }

    private var identifiers: [String] {
        switch step.target {
        case .local: []
        case .reminders(let id): [id, step.sourceAccountID].compactMap { $0 }
        case .github(_, _, let ids): [step.sourceAccountID].compactMap { $0 } + ids
        case .jira(let account, let project, let type, _, _, _): [account, project, type]
        }
    }

    var body: some View {
        let draft = step.draft
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: draft.title).font(.headline)
            Text(verbatim: targetName)
            if let due = draft.due {
                Text("Fällig: \(Text(due.startDate(in: calendar), style: .date))")
            }
            if let minutes = draft.estimateMinutes, let priority = draft.priority {
                Text(verbatim: ValueStepper.minutesText(minutes) + " · " + priority.label)
            }
            if let load = step.load {
                Text("Anspruch: \(TaskLoadText.choiceName(load))")
            }
            if let notes = draft.notes { Text(verbatim: notes) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("playbooks.task")
        if !identifiers.isEmpty {
            DisclosureGroup("Zielkennungen") {
                Text(verbatim: identifiers.joined(separator: "\n")).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct PlaybookOutcome: View {
    let result: TaskBatchRecord.Outcome

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch result {
            case .pending: Text("Noch nicht gesendet")
            case .undone: Text("Lokal zurückgenommen")
            case .created(let id, _, let warnings):
                Label("Angelegt", systemImage: "checkmark.circle")
                if id.source != .local { Text(verbatim: id.rawValue) }
                if warnings.contains(.fieldsNotConfirmed) {
                    Text("Felder oder Projektzuordnung in der Quelle prüfen.")
                }
                if warnings.contains(.loadNotSaved) { Text("Lokalen Anspruch prüfen.") }
            case .jiraCreated(let key):
                Text("Von Jira angenommen: \(key). Vorgang abgleichen.")
            case .unconfirmed:
                Text("Ergebnis unklar. Prüfe die Quelle. Dieser Schritt wird nicht erneut gesendet.")
            case .notCreated(let reason):
                switch reason {
                case .localSave: Text("Lokale Gruppe nicht gespeichert.")
                case .rejected: Text("Von der Quelle abgelehnt.")
                case .unavailable: Text("Ziel nicht verfügbar. Nichts gesendet.")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("playbooks.outcome")
    }
}

struct PlaybookUndoSheet: View {
    let preview: TaskBatchUndoPreview
    let confirm: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Text("Nur die aufgeführten unveränderten lokalen Aufgaben werden entfernt. Alle anderen und alle externen Aufgaben bleiben bestehen.")
                if preview.steps.isEmpty {
                    Text("Keine lokalen Aufgaben können zurückgenommen werden.")
                } else {
                    ForEach(preview.steps) { step in PlaybookTaskDetails(step: step) }
                    Text("Danach können keine weiteren Schritte dieser Ausführung angelegt werden.")
                    Button(role: .destructive, action: confirm) {
                        FormActionLabel("Lokale Aufgaben entfernen", systemImage: "trash", destructive: true)
                    }
                    .accessibilityIdentifier("playbooks.undo.confirm")
                }
            }
            .navigationTitle("Lokale Rücknahme")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
        }
    }
}

struct PlaybookMatchSheet: View {
    let record: TaskBatchRecord
    let step: ConfirmedTaskBatch.Step
    let confirm: (TaskBatchRecord) -> Void
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State private var matches: [TaskItem] = []
    @State private var loading = false
    @State private var checked = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                Section("Bestätigte Aufgabe") {
                    PlaybookTaskDetails(step: step)
                    if let outcome = record.outcomes[step.id] { PlaybookOutcome(result: outcome) }
                }
                Section {
                    Text("Prüfe Konto, Ziel, Inhalt und Erstellzeit in der Quelle. Nur einen eindeutigen Treffer zuordnen. Die Aufgabe bleibt unverändert.")
                    Button("Quelle aktualisieren", action: refresh)
                        .disabled(loading)
                        .accessibilityIdentifier("playbooks.refresh")
                    if loading { ProgressView("Laden …") }
                    if failed {
                        Text("Ziel oder Treffer nicht mehr verfügbar. Prüfe das ursprüngliche Konto.")
                    } else if checked && matches.count != 1 {
                        Text("Kein eindeutiger Treffer. Das Ergebnis bleibt offen.")
                    }
                }
                ForEach(matches) { item in
                    Section("Treffer") {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: item.title).font(.headline)
                            Text(verbatim: item.container.name)
                            Text(verbatim: item.url?.absoluteString ?? item.id.rawValue)
                            ForEach(item.subContainers, id: \.id) { project in Text(verbatim: project.name) }
                            if item.notes != step.draft.notes || item.due != step.due || item.priority != step.priority
                                || item.estimateMinutes != step.estimateMinutes
                                || !Set(step.draft.subContainerIDs).isSubset(of: Set(item.subContainers.map(\.id))) {
                                Text("Felder oder Projektzuordnung in der Quelle prüfen.")
                            }
                            if let due = item.due {
                                Text("Fällig: \(Text(due.startDate(in: calendar), style: .date))")
                            }
                            if let minutes = item.estimateMinutes { Text(verbatim: ValueStepper.minutesText(minutes)) }
                            if let priority = item.priority { Text(verbatim: priority.label) }
                            if let notes = item.notes { Text(verbatim: notes) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                        if matches.count == 1 {
                            Button { match(item) } label: {
                                FormActionLabel("Treffer als angelegt bestätigen", systemImage: "checkmark.circle")
                            }
                            .accessibilityIdentifier("playbooks.match.confirm")
                        }
                    }
                }
            }
            .navigationTitle("Mit Quelle abgleichen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Schließen") { dismiss() } }
            }
        }
    }

    private func refresh() {
        guard !loading else { return }
        matches = []
        checked = false
        failed = false
        guard environment.playbookAccountMatches(step, requireLoaded: false) else { failed = true; return }
        loading = true
        Task {
            defer { loading = false }
            await environment.taskList.reload(only: [step.target.source])
            guard environment.playbookAccountMatches(step) else { failed = true; return }
            matches = record.playbookMatches(for: step, among: environment.taskList.items)
            checked = true
        }
    }

    private func match(_ item: TaskItem) {
        do {
            let current = try environment.restoreTaskBatch(record.batch.id)
            guard environment.playbookAccountMatches(step),
                  current.playbookMatches(for: step, among: environment.taskList.items) == [item] else {
                throw TaskBatchError.invalidMatch
            }
            confirm(try environment.confirmTaskBatchMatch(item, stepID: step.id, in: record.batch.id))
        } catch {
            matches = []
            failed = true
        }
    }
}
