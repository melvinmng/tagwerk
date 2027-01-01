import GitHubKit
import RemindersKit
import SwiftUI
import TagwerkCore

extension AppEnvironment {
    var playbookLists: [ListInfo] {
        guard taskList.provider(for: .reminders) === remindersProvider, reminderStore.accessState == .fullAccess else {
            return []
        }
        return reminderStore.lists().filter {
            $0.isWritable && $0.sourceID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                && $0.id != settings.shoppingListID && (settings.selectedReminderListIDs?.contains($0.id) ?? true)
        }
    }

    /// Keep a restored receipt bound to its original account even if the visible labels still match.
    func playbookAccountMatches(_ step: ConfirmedTaskBatch.Step, requireLoaded: Bool = true) -> Bool {
        guard step.hasAccountBinding else { return false }
        let target = step.target
        if requireLoaded && !NewTaskSheet.availableTargets(in: taskList).contains(target.source) { return false }
        switch target {
        case .local: return true
        case .reminders(let id): return playbookLists.contains { $0.id == id && $0.sourceID == step.sourceAccountID }
        case .github(let login, _, _):
            return modules.isEnabled(.remote) && taskList.provider(for: .github) === gitHub && gitHub.login == login
                && gitHub.viewerID == step.sourceAccountID
        case .jira(let account, let project, _, _, _, _):
            guard modules.isEnabled(.remote), let jira = activeJiraInboxSource, jira.account.accountID == account else {
                return false
            }
            return jira.catalog.projects.contains { $0.id == project && $0.cloud == jira.account.site.id }
        }
    }
}

struct PlaybookDestinationPicker: View {
    let row: PlaybookPreviewStep
    let choose: (PlaybookDestination) -> Void
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var source: TaskSource

    init(row: PlaybookPreviewStep, source: TaskSource, choose: @escaping (PlaybookDestination) -> Void) {
        self.row = row
        self.choose = choose
        _source = State(initialValue: source)
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(verbatim: row.step.title).font(.headline)
                FormChoiceRow(title: "Zielquelle", selection: $source, options: [.local, .reminders, .github, .jira]) {
                    PlaybookStep.sourceName($0)
                }
                .accessibilityIdentifier("playbooks.source")
                if !NewTaskSheet.availableTargets(in: environment.taskList).contains(source)
                    || (source.isRemote && !environment.modules.isEnabled(.remote)) {
                    PlaybookUnavailable()
                } else {
                    switch source {
                    case .local:
                        Button("Lokal auswählen") { select(.local, name: PlaybookStep.sourceName(.local)) }
                    case .reminders:
                        let lists = environment.playbookLists
                        if row.step.priority == .p5 {
                            Text("Erinnerungen unterstützt P5 nicht. Ändere die Priorität oder wähle eine andere Quelle.")
                        } else if lists.isEmpty {
                            PlaybookUnavailable()
                        } else {
                            Section("Liste") {
                                ForEach(lists) { list in
                                    let name = lists.filter { $0.title == list.title }.count > 1
                                        ? list.title + " · " + list.id : list.title
                                    Button {
                                        select(.reminders(listID: list.id), name: name, sourceAccountID: list.sourceID)
                                    } label: {
                                        Text(verbatim: name).fixedSize(horizontal: false, vertical: true)
                                    }
                                    .accessibilityIdentifier("playbooks.list")
                                }
                            }
                        }
                    case .github:
                        if let login = environment.gitHub.login, let viewerID = environment.gitHub.viewerID,
                           !viewerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                           environment.taskList.provider(for: .github) === environment.gitHub {
                            PlaybookGitHubPicker(login: login, step: row.step) { target, name in
                                select(target, name: name, sourceAccountID: viewerID)
                            }
                            .id([viewerID, login])
                        } else { PlaybookUnavailable() }
                    case .jira:
                        if let jira = environment.activeJiraInboxSource {
                            PlaybookJiraPicker(jira: jira, row: row) { target, name in
                                select(target, name: name)
                            }
                            .id(jira.account.namespace)
                        } else { PlaybookUnavailable() }
                    }
                }
            }
            .navigationTitle("Aufgabenziel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
        }
    }

    private func select(_ target: ConfirmedTaskBatch.Target, name: String, sourceAccountID: String? = nil) {
        choose(PlaybookDestination(target: target, name: name, sourceAccountID: sourceAccountID))
        dismiss()
    }
}

private struct PlaybookUnavailable: View {
    var body: some View {
        Text("Kein beschreibbares Ziel verfügbar. Prüfe Verbindung, Konto und Zugriffsrechte.")
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct PlaybookGitHubPicker: View {
    let login: String
    let step: PlaybookStep
    let select: (ConfirmedTaskBatch.Target, String) -> Void
    @Environment(AppEnvironment.self) private var environment
    @State private var catalog: GitHubCatalog?
    @State private var loading = true
    @State private var repository: String?

    var body: some View {
        Section {
            Text(verbatim: "GitHub · @" + login)
            if loading {
                ProgressView("Laden …")
            } else if let catalog, !catalog.repositories.isEmpty {
                RepositoryChoiceRow(repositories: catalog.repositories, selection: $repository)
                if let repository {
                    let projects = catalog.projects.filter { project in
                        project.canWrite && project.field(named: GitHubMapping.dueField) != nil
                            && GitHubMapping.estimateFieldName(in: project) != nil
                            && GitHubMapping.priorityOption(step.priority, in: project) != nil
                    }
                    if projects.isEmpty { PlaybookUnavailable() }
                    ForEach(projects) { project in
                        let name = project.title + " #" + String(project.number)
                        Button {
                            let label = ["@" + login, repository, name].joined(separator: " · ")
                            select(.github(login: login, repository: repository, projectIDs: [project.id]), label)
                        } label: {
                            Text(verbatim: name)
                        }
                        .accessibilityIdentifier("playbooks.github.project")
                    }
                }
            } else { PlaybookUnavailable() }
        } footer: {
            Text("Wähle ein beschreibbares Projekt mit Feldern für Fälligkeit, Aufwand und die gewählte Priorität.")
        }
        .task {
            catalog = await environment.gitHub.catalog(maxAge: AppEnvironment.catalogMaxAge)
            loading = false
        }
    }
}

private struct PlaybookJiraPicker: View {
    let jira: JiraTaskProvider
    let row: PlaybookPreviewStep
    let select: (ConfirmedTaskBatch.Target, String) -> Void
    @State private var project: JiraScope?
    @State private var types: [JiraChoice] = []
    @State private var loading = false
    @State private var failed = false
    @State private var selectedType: JiraChoice?

    var body: some View {
        Section("Projekt") {
            Text(verbatim: jira.account.site.url.absoluteString + " · " + jira.account.displayName)
            if jira.catalog.projects.isEmpty { PlaybookUnavailable() }
            ForEach(jira.catalog.projects) { value in
                Button {
                    if project != value {
                        selectedType = nil
                        types = []
                        project = value
                        failed = false
                    }
                } label: {
                    Text(verbatim: value.title)
                }
                .accessibilityIdentifier("playbooks.jira.project")
            }
        }
        if let project {
            Section("Vorgangstyp") {
                Text(verbatim: project.title)
                if loading { ProgressView("Laden …") }
                if failed { Text("Projekt oder Vorgangstyp unterstützt diese Aufgabenfelder nicht. Prüfe die Pflichtfelder in Jira.") }
                ForEach(types) { type in
                    Button { selectedType = type } label: { Text(verbatim: type.name) }
                        .disabled(loading)
                        .accessibilityIdentifier("playbooks.jira.type")
                }
            }
            .task(id: selectedType) {
                guard let selectedType else { return }
                await validate(project, type: selectedType)
            }
            .task(id: project.id) {
                loading = true
                defer { if !Task.isCancelled { loading = false } }
                let choices = try? await jira.api.types(project: project.number)
                guard !Task.isCancelled else { return }
                types = choices?.filter { !$0.isSubtask } ?? []
                failed = types.isEmpty
            }
        }
    }

    private func validate(_ project: JiraScope, type: JiraChoice) async {
        guard !loading else { return }
        loading = true
        let account = jira.account
        let target = ConfirmedTaskBatch.Target.jira(accountID: account.accountID, projectID: project.id, issueTypeID: type.id)
        defer {
            if !Task.isCancelled {
                loading = false
                selectedType = nil
            }
        }
        do {
            let fields = try await jira.api.createFields(project: project.number, type: type.id)
            guard !Task.isCancelled, self.project == project, jira.account == account else { return }
            _ = try JiraWrite.create(row.task(target: target).draft, project: project, type: type, meta: fields,
                                     account: account, priorities: jira.catalog.priorities,
                                     boardFields: jira.catalog.estimateFields)
            select(target, [account.site.url.absoluteString, account.displayName, project.title, type.name].joined(separator: " · "))
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
