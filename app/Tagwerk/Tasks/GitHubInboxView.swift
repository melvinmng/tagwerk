import GitHubKit
import SwiftUI
import TagwerkCore

@MainActor
protocol InboxDirectory: TaskProvider {
    var login: String? { get }
    func assignableUsers(in repository: String, maxAge: TimeInterval) async -> [String]?
}

extension GitHubTaskProvider: InboxDirectory {}
extension DemoGitHubTaskProvider: InboxDirectory {}

/// Derive both filters from the same live list. A card on several boards remains
/// one issue, also when a board is read-only or another placement is already done.
struct GitHubInbox {
    struct Group: Identifiable {
        let id: String
        let issues: [TaskItem]
    }

    struct IssueActions {
        let canAssign: Bool
        let link: TaskIssueLink?

        init(_ issue: TaskItem, offline: Bool) {
            canAssign = !offline && issue.editableFields.contains(.assignees)
            link = TaskIssueLink(issue)
        }
    }

    let projects: [TaskContainer]
    let repositories: [String]
    let groups: [Group]

    init(issues: [TaskItem], project: TaskContainer? = nil, repository: String? = nil,
         search: GitHubInboxSearch = GitHubInboxSearch("")) {
        let open = issues.filter { $0.isUnassignedGitHubIssue && !$0.isCompleted }
        // Preserve the selected context through the last assignment. The next
        // issue must never silently come from another board or repository.
        var boards = [String: TaskContainer]()
        if let project { boards[project.id] = project }
        for status in open.flatMap(\.statuses) where !GitHubMapping.isDone(status.current) {
            boards[status.subContainerID] = TaskContainer(id: status.subContainerID, name: status.subContainerName, colorHex: nil)
        }
        projects = boards.values.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
        var names = Set(open.map(\.container.id))
        if let repository { names.insert(repository) }
        repositories = names.sorted()
        let shown = open.filter { issue in
            guard repository == nil || repository == issue.container.id else { return false }
            if let project, !issue.statuses.contains(where: { $0.subContainerID == project.id && !GitHubMapping.isDone($0.current) }) {
                return false
            }
            return search.matches(issue)
        }
        groups = Dictionary(grouping: shown, by: \.container.id).map { repository, issues in
            Group(id: repository, issues: issues.sorted { ($0.issueNumber ?? 0) < ($1.issueNumber ?? 0) })
        }.sorted { $0.id < $1.id }
    }
}

/// Each status choice opens a draft. Only the editor's Save action writes to GitHub.
struct GitHubInboxMenu: View {
    let issue: TaskItem
    let readOnly: Bool
    let edit: (InboxEdit) -> Void
    var claim: (() -> Void)?
    var assign: (() -> Void)?
    var plan: (() -> Void)?
    var viewer: String?
    var showsOpen = true

    var body: some View {
        if showsOpen {
            Button("Issue öffnen", systemImage: "doc.text") { edit(InboxEdit(item: issue)) }
        }
        if !readOnly {
            if issue.editableFields.contains(.assignees) {
                if let claim {
                    Button("Mir zuweisen", systemImage: "person.badge.plus", action: claim)
                } else if let viewer, !AssigneeRules.contains(issue.assignees, viewer) {
                    Button("Mir zuweisen", systemImage: "person.badge.plus") {
                        edit(InboxEdit(item: issue, intent: .claim))
                    }
                }
                Button("Zuweisen", systemImage: "person.2") {
                    if let assign { assign() }
                    else { edit(InboxEdit(item: issue, intent: .people)) }
                }
            }
            if let plan { Button("Persönlich planen", systemImage: "calendar.badge.plus", action: plan) }
            ForEach(TaskContextMenu.statusRows(of: issue), id: \.subContainerID) { status in
                Menu(status.subContainerName) {
                    ForEach(status.options, id: \.self) { option in
                        Button {
                            edit(InboxEdit(item: issue, intent: .projectStatus(project: status.subContainerID, option: option)))
                        } label: {
                            if option == status.current { Label(option, systemImage: "checkmark") }
                            else { Text(option) }
                        }
                        .disabled(option == status.current || !issue.allowsGitHubStatus(option, in: status.subContainerID))
                    }
                }
                if !GitHubMapping.isDone(status.current),
                   let option = status.options.first(where: { GitHubMapping.isDone($0) }),
                   issue.allowsGitHubStatus(option, in: status.subContainerID) {
                    Button("Erledigt in \(status.subContainerName)", systemImage: "checkmark") {
                        edit(InboxEdit(item: issue, intent: .projectStatus(project: status.subContainerID, option: option)))
                    }
                }
            }
            if issue.canToggleCompletion && issue.isCompleted {
                Button("Wieder öffnen", systemImage: "arrow.uturn.backward") {
                    edit(InboxEdit(item: issue, intent: .reopen))
                }
            } else if issue.canToggleCompletion {
                Button("Als erledigt schließen", systemImage: "checkmark.circle") {
                    edit(InboxEdit(item: issue, intent: .close(.completed)))
                }
                Button("Als nicht geplant schließen", systemImage: "minus.circle") {
                    edit(InboxEdit(item: issue, intent: .close(.notPlanned)))
                }
            }
        }
        if let link = TaskIssueLink(issue) { TaskIssueLinkButtons(link: link) }
    }
}

struct GitHubInboxView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var project: TaskContainer?
    @State private var repository: String?
    @State private var selected: TaskItem?
    @State private var editing: InboxEdit?
    @State private var claiming = false
    @State private var failure: String?
    @State private var query = ""
    private var list: TaskListModel { environment.taskList }

    var body: some View {
        let search = GitHubInboxSearch(query)
        let inbox = GitHubInbox(issues: list.unassignedIssues, project: project, repository: repository, search: search)
        let offline = list.sourceStates[.github]?.isOffline == true
        List {
            if offline {
                Label("Nur lesbar, GitHub offline", systemImage: "icloud.slash")
                    .foregroundStyle(.secondaryText)
            }
            if !inbox.repositories.isEmpty || project != nil || repository != nil {
                Section {
                    let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        Picker("Projekt", selection: Binding(
                            get: { project?.id },
                            set: { id in project = inbox.projects.first { $0.id == id } }
                        )) {
                            Text("Alle Projekte").tag(String?.none)
                            ForEach(inbox.projects, id: \.id) { Text(verbatim: $0.name).tag(Optional($0.id)) }
                        }
                        .accessibilityIdentifier("github.inbox.project")
                        Picker("Repository", selection: $repository) {
                            Text("Alle Repos").tag(String?.none)
                            ForEach(inbox.repositories, id: \.self) { Text(verbatim: $0).tag(Optional($0)) }
                        }
                        .accessibilityIdentifier("github.inbox.repository")
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .buttonStyle(.borderless)
                } footer: {
                    WrappingTextLabel.footnote("Mit dem Linksymbol öffnest oder kopierst du den Issue-Link. Tippe zum Zuweisen auf ein Issue mit Personensymbol.")
                }
            }
            if inbox.groups.isEmpty {
                if list.loadingSources.contains(.github) {
                    ProgressView().frame(maxWidth: .infinity)
                } else if case .failed(let reason) = list.sourceStates[.github] {
                    Text(verbatim: reason)
                } else if list.sourceStates[.github] == .noAccess {
                    Text("Kein Zugriff auf diese Quelle.")
                } else if !offline && !list.pendingCompletions.contains(where: { $0.source == .github }) {
                    ContentUnavailableView {
                        Label {
                            if search.isEmpty { Text("Keine unzugewiesenen Issues") }
                            else { Text("Keine passenden Issues") }
                        } icon: {
                            Image(systemName: search.isEmpty ? "tray" : "magnifyingglass")
                        }
                        .accessibilityIdentifier("github.inbox.empty")
                    } actions: {
                        if !search.isEmpty {
                            Button("Suche leeren") { query = "" }
                        }
                        if project != nil || repository != nil {
                            Button("Filter zurücksetzen") { project = nil; repository = nil }
                                .accessibilityIdentifier("github.inbox.reset")
                        }
                    }
                }
            }
            ForEach(inbox.groups) { group in
                Section {
                    ForEach(group.issues) { issue in
                        InboxIssueRow(
                            issue: issue, offline: offline, assign: { selected = issue },
                            open: { editing = InboxEdit(item: issue) },
                            actionsMenu: GitHubInboxMenu(
                                issue: issue, readOnly: offline || claiming || list.loadingSources.contains(.github),
                                edit: { editing = $0 }, claim: { claim(issue) }, assign: { selected = issue }
                            )
                        )
                        .groupedListRow()
                    }
                } header: {
                    Text(verbatim: group.id).textCase(nil).foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("GitHub-Posteingang")
        .navigationBarTitleDisplayMode(.inline)
        .adaptiveListSearch(text: $query, prompt: Text("Titel, Repository oder #Nummer"))
        .navigationDestination(item: $selected) { issue in
            GitHubInboxAssignmentView(issue: issue)
        }
        .sheet(item: $editing) { request in
            AppTaskEditorSheet(item: request.item, measuresUsage: true, allowsComments: true, respectsOffline: true, inboxIntent: request.intent)
        }
        .alert("Zuweisung fehlgeschlagen", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: { Text(verbatim: failure ?? "") }
        .task { await list.refreshForNavigation(only: [.github]) }
        .refreshable { await list.refreshForNavigation(only: [.github], manual: true) }
    }

    private func claim(_ issue: TaskItem) {
        guard !claiming, let login = (list.provider(for: .github) as? any InboxDirectory)?.login else { return }
        claiming = true
        Task {
            defer { claiming = false }
            do {
                let updated = try await list.assignFromInbox(issue, to: login)
                let model = list
                var notice = UndoCenter.Notice(title: AssigneeSelection.capsuleTitle(number: updated.issueNumber,
                                                                                    assignees: updated.assignees ?? [])) {
                    Task { await model.undoInboxAssignment(updated, login: login) }
                }
                notice.caption = "Übernommen"
                notice.symbol = "person.crop.circle.badge.checkmark"
                notice.actionHint = "Nimmt die Zuweisung auf GitHub zurück"
                environment.undo.show(notice)
            } catch { failure = TaskListModel.message(for: error) }
        }
    }
}

private struct InboxIssueRow: View {
    let issue: TaskItem
    let offline: Bool
    let assign: () -> Void
    let open: () -> Void
    let actionsMenu: GitHubInboxMenu
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let actions = GitHubInbox.IssueActions(issue, offline: offline)
        let stacked = typeSize >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        layout {
            Button(action: actions.canAssign ? assign : open) {
                HStack {
                    InboxIssueLabel(issue: issue)
                    if actions.canAssign {
                        Spacer(minLength: 4)
                        Image(systemName: "person.badge.plus")
                            .foregroundStyle(.tint)
                            .padding(9)
                            .background(Color.accentColor.opacity(0.10), in: Circle())
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(actions.canAssign ? Text("Zuweisen") : Text("Issue öffnen"))
            .accessibilityIdentifier(actions.canAssign ? "github.inbox.issue.\(issue.id.rawValue)" : "github.inbox.details.\(issue.id.rawValue)")
            .contextMenu { actionsMenu }
            if let link = actions.link {
                Menu {
                    TaskIssueLinkButtons(link: link)
                } label: {
                    Group {
                        if stacked {
                            HStack(spacing: 8) {
                                Image(systemName: "link").accessibilityHidden(true)
                                WrappingTextLabel(text: String(localized: "Issue-Link"), compact: true)
                                    .layoutPriority(1)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Image(systemName: "link")
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .tint(.primary)
                .accessibilityLabel("Issue-Link für \(issue.title)")
                .accessibilityIdentifier("github.inbox.link.\(issue.id.rawValue)")
            }
        }
    }
}

private struct InboxIssueLabel: View {
    let issue: TaskItem
    var showsRepository = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: issue.title).font(.headline)
            let titles = issue.statuses.filter { !GitHubMapping.isDone($0.current) }.map(\.subContainerName)
            let context = showsRepository || titles.isEmpty ? issue.container.name : titles.joined(separator: " · ")
            let number = issue.issueNumber.map { " #\($0)" } ?? ""
            HStack(spacing: 5) {
                Circle().fill(Color.accentColor).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(verbatim: context + number).font(.caption).foregroundStyle(.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct GitHubInboxAssignmentView: View {
    let issue: TaskItem
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [String]?
    @State private var loading = true
    @State private var writing = false
    @State private var editingIssue = false
    @State private var pendingHandover: String?
    @State private var failure: String?
    @State private var search = ""

    private var list: TaskListModel { environment.taskList }
    private var directory: (any InboxDirectory)? { list.provider(for: .github) as? any InboxDirectory }
    private var blocks: Int { environment.planning.futureBlockCount(for: issue.id) }
    private var offline: Bool { list.sourceStates[.github]?.isOffline == true }

    var body: some View {
        let people = AssigneeSelection.ordered(candidates: candidates ?? [], me: directory?.login)
        List {
            Section {
                InboxIssueLabel(issue: issue, showsRepository: true)
                Button("Issue öffnen") { editingIssue = true }.disabled(writing)
            }
            if offline {
                Label("Nur lesbar, GitHub offline", systemImage: "icloud.slash").foregroundStyle(.secondaryText)
            } else {
                Section {
                    if people.count > 8 {
                        TextField("Person suchen", text: $search)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    ForEach(people.filter { matchesSearch($0) }, id: \.self) { login in
                        let me = AssigneeSelection.isMe(login, me: directory?.login)
                        Button {
                            if !me && blocks > 0 { pendingHandover = login }
                            else { assign(login, isMe: me) }
                        } label: {
                            HStack(spacing: 12) {
                                Group {
                                    if me {
                                        Image(systemName: "person.badge.plus").imageScale(.small)
                                    } else {
                                        Text(verbatim: login.prefix(2).uppercased())
                                            .font(.caption.weight(.semibold))
                                    }
                                }
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .foregroundStyle(.tint)
                                .frame(width: 34, height: 34)
                                .background(Color.accentColor.opacity(0.10), in: Circle())
                                .accessibilityHidden(true)
                                Text(verbatim: me ? String(localized: "Selbst übernehmen") : list.gitHubAssigneeLabel(login, showAtSign: true))
                                    .foregroundStyle(me ? Color.accentColor : Color.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minHeight: 36)
                        }
                        .accessibilityIdentifier(me ? "github.inbox.claim" : "github.inbox.assign.\(login)")
                    }
                    if loading || writing { ProgressView() }
                    if !loading && candidates == nil {
                        Button("Personen erneut laden") { Task { await load() } }
                    }
                } header: {
                    Text("Person aus \(issue.container.name)").textCase(nil).foregroundStyle(.secondaryText)
                } footer: {
                    WrappingTextLabel.footnote("Bei eigener Übernahme bleibt das Issue in deinen Aufgaben. Bei Übergabe an eine andere Person verschwindet es aus deiner Liste.")
                }
                .disabled(writing)
            }
        }
        .sheet(isPresented: $editingIssue, onDismiss: {
            if !list.unassignedIssues.contains(where: { $0.id == issue.id && $0.version == issue.version }) { dismiss() }
        }) {
            AppTaskEditorSheet(item: issue, measuresUsage: true, allowsComments: true, respectsOffline: true)
        }
        .navigationTitle("Zuweisen")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(writing)
        .task(id: offline) { await load() }
        .confirmationDialog("Issue abgeben?", isPresented: Binding(get: { pendingHandover != nil },
                            set: { if !$0 { pendingHandover = nil } }), titleVisibility: .visible,
                            presenting: pendingHandover) { login in
            Button("Abgeben", role: .destructive) { assign(login, isMe: false) }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text(verbatim: TaskEditorModel.handOverMessage(number: issue.issueNumber, futureBlocks: blocks))
        }
        .alert("Zuweisung fehlgeschlagen", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {
                if !list.unassignedIssues.contains(where: { $0.id == issue.id && $0.version == issue.version }) { dismiss() }
            }
        } message: { Text(verbatim: failure ?? "") }
    }

    private func matchesSearch(_ login: String) -> Bool {
        if search.isEmpty || login.localizedCaseInsensitiveContains(search) { return true }
        return list.gitHubAssigneeLabel(login, showAtSign: true).localizedCaseInsensitiveContains(search)
    }

    private func load() async {
        guard !offline, let directory else {
            candidates = nil
            loading = false
            return
        }
        loading = true
        let logins = await directory.assignableUsers(in: issue.container.id, maxAge: 300)
        guard !Task.isCancelled, !offline else { return }
        candidates = logins
        loading = false
    }

    private func assign(_ login: String, isMe: Bool) {
        guard !writing else { return }
        AppTelemetry.client.record(.remoteAssign)
        writing = true
        let removesBlocks = !isMe && blocks > 0
        Task {
            defer { writing = false }
            do {
                let updated = try await list.assignFromInbox(issue, to: login)
                let model = list
                var notice = UndoCenter.Notice(title: AssigneeSelection.capsuleTitle(number: updated.issueNumber,
                                                                                     assignees: updated.assignees ?? [])) {
                    Task { await model.undoInboxAssignment(updated, login: login) }
                }
                notice.caption = isMe ? "Übernommen" : "Zugewiesen"
                notice.symbol = "person.crop.circle.badge.checkmark"
                notice.actionHint = "Nimmt die Zuweisung auf GitHub zurück"
                notice.showsAction = !removesBlocks
                environment.undo.show(notice)
                dismiss()
            } catch {
                failure = TaskListModel.message(for: error)
            }
        }
    }
}
