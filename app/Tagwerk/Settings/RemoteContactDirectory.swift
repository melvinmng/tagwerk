import SwiftUI
import TagwerkCore

/// Directory lookups are explicit. Neither a full project directory nor Jira profiles are stored as contact links.
struct RemoteContactDirectory: View {
    let groups: [RemoteContactAccount.Group]
    @Environment(AppEnvironment.self) private var environment
    @State private var repositories: [String] = []
    @State private var loading = false
    @State private var query = ""

    private var github: (any GitHubDirectory)? {
        environment.taskList.provider(for: .github) as? any GitHubDirectory
    }

    var body: some View {
        List {
            if let source = environment.jira.provider, !source.catalog.projects.isEmpty {
                Section {
                    ForEach(source.catalog.projects.filter { matches($0.title) }) { project in
                        NavigationLink {
                            RemoteContactCandidates(directory: .jira(source, project), groups: groups)
                        } label: { Text(verbatim: project.title) }
                    }
                } header: {
                    Text("Jira").foregroundStyle(.secondaryText)
                }
            }
            if let github {
                Section {
                    if loading { ProgressView() }
                    else if repositories.isEmpty { Text("Keine Einträge").foregroundStyle(.secondaryText) }
                    ForEach(repositories.filter(matches), id: \.self) { repository in
                        NavigationLink {
                            RemoteContactCandidates(directory: .github(github, repository), groups: groups)
                        } label: { Text(verbatim: repository) }
                    }
                } header: {
                    Text("GitHub").foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("Weitere Konten suchen")
        .searchable(text: $query)
        .task {
            guard let github else { return }
            loading = true
            let catalog = await github.catalog(maxAge: 3600)
            guard !Task.isCancelled else { return }
            repositories = catalog?.repositories ?? []
            loading = false
        }
    }

    private func matches(_ text: String) -> Bool {
        query.isEmpty || text.localizedStandardContains(query)
    }
}

private struct RemoteContactCandidates: View {
    enum Directory {
        case github(any GitHubDirectory, String)
        case jira(JiraTaskProvider, JiraScope)
    }

    let directory: Directory
    let groups: [RemoteContactAccount.Group]
    @Environment(AppEnvironment.self) private var environment
    @State private var query = ""
    @State private var accounts: [RemoteContactAccount] = []
    @State private var errorText: String?
    @State private var loading = false

    var body: some View {
        List {
            if loading { ProgressView() }
            if let errorText { Text(errorText).foregroundStyle(.secondaryText) }
            if !loading, errorText == nil, accounts.isEmpty { Text("Keine zuweisbaren Personen gefunden.") }
            ForEach(accounts) { account in
                let person = environment.settings.remoteContactLinks[account.id]?.resolve(in: environment.friendsStore)
                NavigationLink {
                    RemoteContactLinkPage(account: account, groups: groups)
                } label: {
                    Text(verbatim: RemoteContactAccount.label(account.label, contact: person?.name))
                }
            }
        }
        .navigationTitle("Kontakt wählen")
        .searchable(text: $query)
        .task(id: query) { await lookup(query.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func lookup(_ text: String) async {
        loading = true
        accounts = []
        errorText = nil
        defer { if !Task.isCancelled { loading = false } }
        do {
            if !text.isEmpty { try await Task.sleep(for: .milliseconds(350)) }
            switch directory {
            case .github(let github, let repository):
                let logins = await github.assignableUsers(in: repository, maxAge: 3600)
                guard !Task.isCancelled, environment.isGitHubActive else { return }
                accounts = RemoteContactAccount.candidates(logins ?? [], viewer: github.login)
                    .filter { text.isEmpty || $0.name.localizedStandardContains(text) }
            case .jira(let source, let project):
                let results = try await source.api.assignable(project: project.key ?? project.number, issue: nil, query: text)
                guard !Task.isCancelled, source === environment.jira.provider else { return }
                accounts = RemoteContactAccount.candidates(results, in: project, viewer: source.account)
                if accounts.count < results.filter({ $0.id != source.account.accountID }).count {
                    errorText = String(localized: "Gleichnamige Personen werden hier ausgeblendet. Ordne sie direkt über einen Vorgang zu.")
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorText = TaskListModel.message(for: error)
        }
    }
}
