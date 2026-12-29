import SwiftUI
import TagwerkCore

/// Directory lookups are explicit. Neither a full project directory nor Jira profiles are stored as contact links.
struct RemoteContactDirectory: View {
    let groups: [RemoteContactAccount.Group]
    @Environment(AppEnvironment.self) private var environment
    @State private var query = ""

    var body: some View {
        List {
            if let source = environment.jira.provider, !source.catalog.projects.isEmpty {
                Section {
                    ForEach(source.catalog.projects.filter { matches($0.title) }) { project in
                        NavigationLink {
                            JiraContactCandidates(source: source, project: project, groups: groups)
                        } label: { Text(verbatim: project.title) }
                    }
                } header: {
                    Text("Jira").foregroundStyle(.secondaryText)
                }
            }
            if let github = environment.taskList.provider(for: .github) as? any GitHubDirectory {
                GitHubContactSection(github: github, target: .repositories, query: query, groups: groups)
            }
        }
        .navigationTitle("Weitere Konten suchen")
        .searchable(text: $query)
    }

    private func matches(_ text: String) -> Bool {
        query.isEmpty || text.localizedStandardContains(query)
    }
}

/// Both endpoints return complete lists. Apply the current search only when reading the result.
@MainActor
@Observable
final class GitHubContactLookup {
    enum Target: Equatable {
        case repositories
        case people(String)
    }

    enum Result: Equatable {
        case loading
        case failed
        case repositories([String])
        case people([RemoteContactAccount])
    }

    struct Request: Equatable {
        let provider: ObjectIdentifier
        let viewer: String?
        let target: Target
        let attempt: Int

        @MainActor
        init(_ github: any GitHubDirectory, target: Target, attempt: Int) {
            provider = ObjectIdentifier(github)
            viewer = github.login
            self.target = target
            self.attempt = attempt
        }
    }

    private var request: Request?
    private var result: Result = .loading

    func load(_ request: Request, from github: any GitHubDirectory) async {
        guard !Task.isCancelled, ObjectIdentifier(github) == request.provider, github.login == request.viewer else { return }
        self.request = request
        result = .loading
        let response: Result
        switch request.target {
        case .repositories:
            let catalog = await github.catalog(maxAge: 3600)
            response = catalog.map { .repositories($0.repositories) } ?? .failed
        case .people(let repository):
            let logins = await github.assignableUsers(in: repository, maxAge: 3600)
            response = logins.map { .people(RemoteContactAccount.candidates($0, viewer: request.viewer)) } ?? .failed
        }
        guard !Task.isCancelled, self.request == request, github.login == request.viewer else { return }
        result = response
    }

    func results(for request: Request, matching query: String) -> Result {
        guard self.request == request else { return .loading }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return result }
        switch result {
        case .repositories(let names): return .repositories(names.filter { $0.localizedStandardContains(text) })
        case .people(let accounts): return .people(accounts.filter { $0.name.localizedStandardContains(text) })
        case .loading, .failed: return result
        }
    }
}

private struct GitHubContactSection: View {
    let github: any GitHubDirectory
    let target: GitHubContactLookup.Target
    let query: String
    let groups: [RemoteContactAccount.Group]
    @State private var lookup = GitHubContactLookup()
    @State private var attempt = 0

    var body: some View {
        let request = GitHubContactLookup.Request(github, target: target, attempt: attempt)
        Section {
            switch lookup.results(for: request, matching: query) {
            case .loading:
                ProgressView()
                    .task(id: request) { await lookup.load(request, from: github) }
            case .failed:
                if target == .repositories {
                    Text("Repositories konnten nicht geladen werden.").foregroundStyle(.secondaryText)
                } else {
                    Text("Zuweisbare Personen konnten nicht geladen werden.").foregroundStyle(.secondaryText)
                }
                Button("Erneut versuchen") { attempt += 1 }
            case .repositories(let repositories):
                if repositories.isEmpty { Text("Keine Repositories gefunden.").foregroundStyle(.secondaryText) }
                ForEach(repositories, id: \.self) { repository in
                    NavigationLink {
                        GitHubContactCandidates(github: github, repository: repository, groups: groups)
                    } label: { Text(verbatim: repository) }
                }
            case .people(let accounts):
                if accounts.isEmpty { Text("Keine zuweisbaren Personen gefunden.") }
                RemoteContactRows(accounts: accounts, groups: groups)
            }
        } header: {
            if target == .repositories { Text("GitHub").foregroundStyle(.secondaryText) }
        }
    }
}

private struct GitHubContactCandidates: View {
    let github: any GitHubDirectory
    let repository: String
    let groups: [RemoteContactAccount.Group]
    @Environment(AppEnvironment.self) private var environment
    @State private var query = ""

    var body: some View {
        List {
            if github === (environment.taskList.provider(for: .github) as? any GitHubDirectory) {
                GitHubContactSection(github: github, target: .people(repository), query: query, groups: groups)
            } else {
                Text("GitHub ist nicht verbunden.").foregroundStyle(.secondaryText)
            }
        }
        .navigationTitle("Kontakt wählen")
        .searchable(text: $query)
    }
}

private struct RemoteContactRows: View {
    let accounts: [RemoteContactAccount]
    let groups: [RemoteContactAccount.Group]
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        ForEach(accounts) { account in
            let person = environment.settings.remoteContactLinks[account.id]?.resolve(in: environment.friendsStore)
            NavigationLink {
                RemoteContactLinkPage(account: account, groups: groups)
            } label: {
                Text(verbatim: RemoteContactAccount.label(account.label, contact: person?.name))
            }
        }
    }
}

private struct JiraContactCandidates: View {
    let source: JiraTaskProvider
    let project: JiraScope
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
            RemoteContactRows(accounts: accounts, groups: groups)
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
            let results = try await source.api.assignable(project: project.key ?? project.number, issue: nil, query: text)
            guard !Task.isCancelled, source === environment.jira.provider else { return }
            accounts = RemoteContactAccount.candidates(results, in: project, viewer: source.account)
            if accounts.count < results.filter({ $0.id != source.account.accountID }).count {
                errorText = String(localized: "Gleichnamige Personen werden hier ausgeblendet. Ordne sie direkt über einen Vorgang zu.")
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorText = TaskListModel.message(for: error)
        }
    }
}
