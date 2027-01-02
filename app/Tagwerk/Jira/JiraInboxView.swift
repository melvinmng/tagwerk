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
    private struct Destination: Hashable {
        let id: String
        let workflow: Bool
    }
    @State private var issue: Destination?
    private enum ClaimPhase { case assigning, refreshing }
    @State private var claimPhase: ClaimPhase?
    @State private var claimFailure: String?
    @State private var actionFailure: String?
    private var inbox: JiraInbox { source.inbox }
    private var offline: Bool { source.offlineSince != nil || inbox.isOffline }

    var body: some View {
        let scopes = JiraInbox.scopes(source)
        List {
            Section {
                Picker("Projekt, Board oder Filter", selection: $filter) {
                    if source.selection == nil {
                        Text("Alle Projekte").tag(String?.none)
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
            if environment.taskList.loadingSources.contains(.jira) && scopes.isEmpty {
                ProgressView("Quellen werden geladen …")
            } else if case .failed(let reason) = environment.taskList.sourceStates[.jira] {
                Text(verbatim: reason)
                retry
            } else if environment.taskList.sourceStates[.jira] == .noAccess {
                Text(verbatim: JiraFailure.access.message)
                retry
            } else if source.selection?.isEmpty == true {
                Text("Keine Jira-Quellen ausgewählt. Ändere die Auswahl in den Einstellungen.")
            } else if inbox.filter == filter {
                if let failure = inbox.failure {
                    Text(verbatim: failure.message)
                    retry
                }
                if claimPhase == .assigning {
                    ProgressView("Vorgang wird übernommen …").frame(maxWidth: .infinity)
                } else if inbox.isLoading || claimPhase == .refreshing {
                    ProgressView("Vorgänge werden aktualisiert …").frame(maxWidth: .infinity)
                } else if inbox.failure == nil && !offline && inbox.rows.isEmpty && !inbox.hasMore {
                    if inbox.fetchedAt != nil {
                        Text("Keine unzugewiesenen Vorgänge")
                            .accessibilityIdentifier("jira.inbox.empty")
                    } else if filter == nil && source.selection == nil && source.catalog.projects.isEmpty {
                        Text("Keine zugänglichen Jira-Projekte")
                        retry
                    }
                }
                let groups = Dictionary(grouping: inbox.rows, by: \.project)
                ForEach(groups.keys.sorted { ($0.title, $0.id) < ($1.title, $1.id) }) { project in
                    Section {
                        ForEach(groups[project] ?? [], id: \.id) { row in
                            Button { issue = Destination(id: row.id, workflow: false) } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(verbatim: row.title).font(.headline)
                                    Text(verbatim: "\(row.key) · \(row.status)").font(.subheadline).foregroundStyle(.secondaryText)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                                .accessibilityElement(children: .combine)
                            }
                            .buttonStyle(.plain)
                            .groupedListRow()
                            .contextMenu {
                                if source.account.site.canWrite && !offline && claimPhase == nil && inbox.contains(row) {
                                    Button("Mir zuweisen", systemImage: "person.badge.plus") { claim(row) }
                                    Button("Zuweisen", systemImage: "person.2") { issue = Destination(id: row.id, workflow: false) }
                                    Button("Status ändern", systemImage: "arrow.triangle.2.circlepath") {
                                        issue = Destination(id: row.id, workflow: true)
                                    }
                                }
                                if let link = TaskIssueLink(source.item(row)) { TaskIssueLinkButtons(link: link) }
                            }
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
        .navigationDestination(item: $issue) { destination in
            if let row = inbox.rows.first(where: { $0.id == destination.id }) {
                JiraInboxDetail(source: source, row: row, offline: offline, workflow: destination.workflow, failure: $actionFailure) {
                    issue = nil
                    await environment.taskList.reload(only: [.jira])
                    await reload()
                }
                .id(row.version)
            } else {
                ContentUnavailableView {
                    Label("Vorgang nicht mehr verfügbar", systemImage: "arrow.clockwise")
                } description: {
                    if let actionFailure { Text(verbatim: actionFailure) }
                    else { Text("Prüfe die aktuelle Zuweisung in Jira.") }
                } actions: {
                    Button("Posteingang aktualisieren") { issue = nil; Task { await reload() } }
                }
            }
        }
        .task(id: Request(filter: filter, selection: source.selection, scopes: scopes)) {
            if let filter, !scopes.contains(where: { $0.id == filter }) { self.filter = nil; return }
            await environment.taskList.refreshForNavigation(only: [.jira])
            guard !Task.isCancelled, environment.activeJiraInboxSource === source else { return }
            await inbox.refreshForNavigation(source, filter: filter)
        }
        .onChange(of: issue) { _, _ in actionFailure = nil }
        .refreshable { await refreshSources() }
        .alert("Zuweisung fehlgeschlagen", isPresented: Binding(get: { claimFailure != nil },
               set: { if !$0 { claimFailure = nil } })) {
            Button("OK") {}
        } message: { Text(verbatim: claimFailure ?? "") }
    }

    private var retry: some View {
        Button("Erneut versuchen") { Task { await refreshSources() } }
    }

    private func refreshSources() async {
        await environment.taskList.refreshForNavigation(only: [.jira], manual: true)
        guard environment.activeJiraInboxSource === source else { return }
        await inbox.refreshForNavigation(source, filter: filter, manual: true)
    }

    private func claim(_ row: JiraRecord) {
        guard claimPhase == nil, !offline, environment.activeJiraInboxSource === source else { return }
        claimPhase = .assigning
        Task {
            defer { claimPhase = nil }
            do {
                try await source.assignFromInbox(row, to: source.account.accountID)
                claimPhase = .refreshing
                // A read started before the claim cannot confirm the write.
                await environment.taskList.reload(only: [.jira])
                await reload()
            } catch {
                claimPhase = .refreshing
                claimFailure = (error as? JiraFailure)?.message ?? TaskListModel.message(for: error, from: .jira)
                await reload()
            }
        }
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
    let workflow: Bool
    @State private var transitions: [JiraTransition] = []
    @State private var selected: String?
    @State private var inputs: [String: String] = [:]
    @Binding var failure: String?
    let finish: @MainActor () async -> Void
    @State private var person: JiraChoice?
    @State private var canAssign = false
    @State private var checking = false
    private enum SavePhase { case claim, assign, transition, refresh }
    @State private var saving: SavePhase?

    var body: some View {
        Form {
            Section {
                Text(verbatim: row.title).font(.headline)
                Link("In Jira öffnen", destination: source.account.site.url.appending(path: "browse/\(row.key)"))
            }
            if let failure { Text(verbatim: failure) }
            if let saving {
                switch saving {
                case .claim: ProgressView("Vorgang wird übernommen …")
                case .assign: ProgressView("Zuweisung wird gespeichert …")
                case .transition: ProgressView("Status wird geändert …")
                case .refresh: ProgressView("Vorgänge werden aktualisiert …")
                }
            } else if checking {
                ProgressView("Vorgang wird geladen …")
            } else if workflow && !offline && failure == nil {
                if transitions.isEmpty {
                    Text(verbatim: JiraFailure.noTransition.message)
                } else {
                    Picker("Status", selection: $selected) {
                        Text(verbatim: row.status).tag(String?.none)
                        ForEach(transitions) { step in
                            Text(verbatim: step.label == row.status ? step.name : step.label).tag(Optional(step.id))
                        }
                    }
                    .accessibilityIdentifier("jira.inbox.workflow")
                    .onChange(of: selected) { _, _ in inputs.removeAll() }
                    if let action = transitions.first(where: { $0.id == selected }) {
                        JiraRequiredControls(fields: action.controls, inputs: $inputs)
                        Button("Status ändern") { transition(action) }
                            .disabled((try? JiraRequiredField.encode(inputs, for: action.controls)) == nil)
                    }
                }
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
                let fresh = try await source.fresh(row.taskID, transitions: workflow, resolvingBlockers: false, requireUnassigned: true)
                guard fresh.version == row.version, !fresh.done else { throw JiraFailure.changed }
                if workflow {
                    guard fresh.permissions?.contains("TRANSITION_ISSUES") == true else { throw JiraFailure.access }
                    transitions = fresh.transitions.filter(\.supportsEditor)
                    if transitions.count < fresh.transitions.count && transitions.isEmpty { throw JiraFailure.transitionForm }
                } else {
                    canAssign = source.item(fresh).editableFields.contains(.assignees)
                }
            } catch {
                failure = (error as? JiraFailure ?? .unavailable).message
            }
        }
    }

    private func transition(_ action: JiraTransition) {
        guard saving == nil, !offline, transitions.contains(action) else { return }
        saving = .transition
        Task {
            defer { saving = nil }
            do {
                try await source.transitionFromInbox(row, action: action, inputs: inputs)
                saving = .refresh
                await finish()
            } catch {
                failure = (error as? JiraFailure)?.message ?? TaskListModel.message(for: error, from: .jira)
            }
        }
    }

    private func assign(_ id: String) {
        guard saving == nil, canAssign, !offline else { return }
        AppTelemetry.client.record(.remoteJira)
        saving = id == source.account.accountID ? .claim : .assign
        Task {
            defer { saving = nil }
            do {
                try await source.assignFromInbox(row, to: id)
                saving = .refresh
                await finish()
            } catch {
                canAssign = false
                failure = (error as? JiraFailure ?? .unavailable).message
            }
        }
    }
}
