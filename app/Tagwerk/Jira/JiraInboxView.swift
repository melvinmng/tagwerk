import SwiftUI
import TagwerkCore

extension AppEnvironment {
    var activeJiraInboxSource: JiraTaskProvider? {
        guard let source = jira.provider, source.api.session.active,
              let registered = taskList.provider(for: .jira) as? JiraTaskProvider, registered === source else { return nil }
        return source
    }
}

struct JiraInboxView: View {
    @Environment(AppEnvironment.self) private var environment
    let source: JiraTaskProvider
    @State private var filter: String?
    @State private var issue: String?
    private var inbox: JiraInbox { source.inbox }
    private var offline: Bool { source.offlineSince != nil || inbox.isOffline }

    var body: some View {
        let scopes = JiraInbox.scopes(source)
        List {
            Section {
                Picker("Projekt, Board oder Filter", selection: $filter) {
                    if source.selection == nil {
                        Text("Quelle wählen").tag(String?.none)
                    } else {
                        Text("Alle ausgewählten Quellen").tag(String?.none)
                    }
                    ForEach(scopes) { scope in
                        Text(verbatim: scope.reference.title).tag(Optional(scope.id))
                    }
                }
                .accessibilityIdentifier("jira.inbox.source")
            } footer: {
                WrappingTextLabel.footnote("Offene Vorgänge ohne Zuweisung bleiben hier, bis du sie übernimmst oder einer Person zuweist.")
            }
            if offline {
                Label("Nur lesbar, Jira offline", systemImage: "icloud.slash")
                if let fetchedAt = inbox.fetchedAt {
                    Text(fetchedAt, style: .relative).foregroundStyle(.secondaryText)
                }
            }
            if scopes.isEmpty || (filter == nil && source.selection == nil) {
                Text("Wähle für den Posteingang ein Jira-Projekt, Board oder einen Filter aus.")
            } else if inbox.filter == filter {
                if let failure = inbox.failure {
                    Text(verbatim: failure.message)
                    Button("Erneut versuchen") { Task { await reload() } }
                }
                if inbox.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if inbox.rows.isEmpty && inbox.failure == nil && !inbox.hasMore && inbox.fetchedAt != nil {
                    Text("Keine unzugewiesenen Vorgänge")
                }
                let groups = Dictionary(grouping: inbox.rows, by: \.project)
                ForEach(groups.keys.sorted { ($0.title, $0.id) < ($1.title, $1.id) }) { project in
                    Section {
                        ForEach(groups[project] ?? [], id: \.id) { row in
                            Button { issue = row.id } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verbatim: row.title).font(.headline)
                                    Text(verbatim: "\(row.key) · \(row.status)").font(.subheadline).foregroundStyle(.secondaryText)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .combine)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("jira.inbox.issue.\(row.id)")
                        }
                    } header: { Text(verbatim: project.title).textCase(nil) }
                }
                if inbox.hasMore && !inbox.isLoading && inbox.failure == nil {
                    Button("Weitere Vorgänge laden") { Task { await inbox.load(source, filter: filter, more: true) } }
                }
            }
        }
        .navigationTitle("Jira-Posteingang")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $issue) { id in
            if let row = inbox.rows.first(where: { $0.id == id }) {
                JiraInboxDetail(source: source, row: row, offline: offline) {
                    issue = nil
                    await environment.taskList.reload(only: [.jira])
                    await reload()
                }
                .id(row.version)
            } else {
                ContentUnavailableView {
                    Label("Vorgang nicht mehr verfügbar", systemImage: "arrow.clockwise")
                } description: {
                    Text("Prüfe die aktuelle Zuweisung in Jira.")
                } actions: {
                    Button("Posteingang aktualisieren") { issue = nil; Task { await reload() } }
                }
            }
        }
        .task(id: Request(filter: filter, selection: source.selection, scopes: scopes)) {
            if let filter, !scopes.contains(where: { $0.id == filter }) { self.filter = nil; return }
            await reload()
        }
        .refreshable { await reload() }
    }

    private struct Request: Equatable {
        let filter: String?
        let selection: Set<String>?
        let scopes: [JiraScope]
    }

    private func reload() async {
        guard environment.activeJiraInboxSource === source else { return }
        await inbox.load(source, filter: filter)
    }
}

private struct JiraInboxDetail: View {
    let source: JiraTaskProvider
    let row: JiraRecord
    let offline: Bool
    let finish: @MainActor () async -> Void
    @State private var person: JiraChoice?
    @State private var canAssign = false
    @State private var checking = false
    @State private var saving = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                Text(verbatim: row.title).font(.headline)
                Link("In Jira öffnen", destination: source.account.site.url.appending(path: "browse/\(row.key)"))
            }
            if let failure { Text(verbatim: failure) }
            if checking || saving {
                ProgressView()
            } else if canAssign && !offline {
                JiraAssigneeRow(source: source, project: row.project, issue: row.key, person: $person, required: true)
                Button("Mir zuweisen") { assign(source.account.accountID) }
                if let person, person.id != source.account.accountID {
                    Button("Zuweisen") { assign(person.id) }
                }
            } else if failure == nil {
                Text("Diese Verbindung ist für die Zuweisung nur lesbar. Öffne den Vorgang in Jira.")
            }
        }
        .navigationTitle(row.key)
        .task(id: offline) {
            guard !offline, source.account.site.canWrite else { canAssign = false; return }
            checking = true
            defer { checking = false }
            do {
                let fresh = try await source.fresh(row.taskID, transitions: false, resolvingBlockers: false, requireUnassigned: true)
                guard fresh.version == row.version, !fresh.done else { throw JiraFailure.changed }
                canAssign = source.item(fresh).editableFields.contains(.assignees)
            } catch {
                failure = (error as? JiraFailure ?? .unavailable).message
            }
        }
    }

    private func assign(_ id: String) {
        guard !saving, canAssign, !offline else { return }
        AppTelemetry.client.record(.remoteJira)
        saving = true
        Task {
            defer { saving = false }
            do {
                try await source.assignFromInbox(row, to: id)
                await finish()
            } catch {
                canAssign = false
                failure = (error as? JiraFailure ?? .unavailable).message
            }
        }
    }
}
