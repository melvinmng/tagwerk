import GitHubKit
import RemindersKit
import SwiftUI
import TagwerkCore

struct UndatedInboxView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var editing: InboxEdit?
    @State private var planning: GitHubInboxIssue?
    @State private var justClosed: TaskItem?
    @State private var assignmentWarning: String?
    @State private var accessLost = false
    @State private var deleting: TaskItem?

    private var list: TaskListModel { environment.taskList }
    private var snapshot: TaskInboxSnapshot { TaskInboxSnapshot(environment: environment) }
    private var github: (any InboxDirectory)? { environment.taskList.provider(for: .github) as? any InboxDirectory }
    private var jira: JiraTaskProvider? { environment.activeJiraInboxSource }

    private func writable(_ item: TaskItem, lists: [ListInfo]) -> Bool {
        let source = item.id.source
        guard snapshot.sources.contains(source), list.sourceStates[source] == .loaded, !list.loadingSources.contains(source),
              let provider = list.provider(for: source), provider.offlineSince == nil else { return false }
        switch source {
        case .reminders: return lists.contains { $0.id == item.container.id && $0.isWritable }
        case .github: return github != nil
        case .jira: return jira?.account.site.canWrite == true && jira?.isListed(item) == true
        case .local: return false
        }
    }

    var body: some View {
        let snapshot = self.snapshot
        let sources = snapshot.sources
        let outside = snapshot.outside
        let personalByID = Dictionary(uniqueKeysWithValues: outside.filter(\.needsProject).map { ($0.item.id, $0) })
        let lists = snapshot.reminderLists
        let rows = snapshot.undated(lists: lists, outside: outside)
        let loading = snapshot.loading
        List {
            if loading { ProgressView() }
            if let assignmentWarning {
                Label(assignmentWarning, systemImage: "exclamationmark.triangle")
            }
            if accessLost {
                Label("Kein Zugriff auf diese Quelle.", systemImage: "exclamationmark.triangle")
            }
            if let justClosed, snapshot.live(.github), github != nil {
                Button("Geschlossenes Issue öffnen") { editing = InboxEdit(item: justClosed) }
            }
            if sources.isEmpty {
                Label("Keine Aufgabenquelle verbunden", systemImage: "link.badge.plus")
            } else if rows.isEmpty && !accessLost && !loading && sources.allSatisfy({ snapshot.warning($0) == nil }) {
                Label("Keine offenen Aufgaben ohne Fälligkeitsdatum", systemImage: "tray")
                    .accessibilityIdentifier("undated.empty")
            }
            ForEach(sources, id: \.self) { source in
                let tasks = rows.filter { $0.id.source == source }
                let problem = snapshot.warning(source)
                if !tasks.isEmpty || problem != nil {
                    Section {
                        if let problem {
                            Label(problem, systemImage: "exclamationmark.triangle")
                                .accessibilityIdentifier("undated.warning.\(source.rawValue)")
                        }
                        ForEach(tasks) { item in
                            row(item, personal: personalByID[item.id], editable: writable(item, lists: lists))
                                .groupedListRow()
                        }
                    } header: {
                        Text(verbatim: snapshot.title(source)).textCase(nil)
                    } footer: {
                        if source == .reminders && !tasks.isEmpty {
                            Text("Aus deinen ausgewählten Listen. Bei geteilten Listen kann Tagwerk nicht erkennen, wem eine Erinnerung zugewiesen ist.")
                        }
                    }
                }
            }
        }
        .navigationTitle("Ohne Fälligkeitsdatum")
        .navigationBarTitleDisplayMode(.inline)
        .task { await list.refreshForNavigation(only: Set(sources)) }
        .refreshable {
            assignmentWarning = nil
            accessLost = false
            await list.refreshForNavigation(only: Set(sources), manual: true)
        }
        .onChange(of: jira?.accessRevision) { old, new in
            if let old, let new, new > old { accessLost = true }
        }
        .onChange(of: environment.gitHub.account) { _, _ in
            assignmentWarning = nil
            justClosed = nil
            planning = nil
            if editing?.item.id.source == .github { editing = nil }
        }
        .onChange(of: rows.map(\.id)) { _, ids in
            if let editing, !editing.item.isCompleted, !ids.contains(editing.id) { self.editing = nil }
            if let planning, !ids.contains(planning.item.id) { self.planning = nil }
        }
        .sheet(item: $planning) { issue in
            PersonalDatesSheet(issue: issue, session: environment.gitHub.account)
        }
        .sheet(item: $editing) { request in
            editor(request, lists: lists)
        }
        .confirmationDialog(deleting.map { TaskListView.deleteQuestion(for: $0) } ?? "",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { item in
            Button("Löschen", role: .destructive) {
                guard writable(item, lists: snapshot.reminderLists), rows.contains(item) else { return }
                Task { await list.delete(item.id, version: item.version) }
            }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    private func row(_ item: TaskItem, personal: GitHubInboxIssue?, editable: Bool) -> some View {
        HStack(spacing: 8) {
            Button { editing = InboxEdit(item: item) } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: item.title).font(.headline)
                    Text(verbatim: item.container.name).font(.subheadline).foregroundStyle(.secondaryText)
                    if personal != nil {
                        Text("Persönliche Planung · nur in Tagwerk").font(.caption)
                    } else if editable && !item.editableFields.contains(.due) {
                        Text("Kein beschreibbares Fälligkeitsfeld").font(.caption)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            .accessibilityValue(Text(verbatim: snapshot.title(item.id.source)))
            .accessibilityHint(Text("Gedrückt halten für Aktionen"))
            .accessibilityIdentifier("undated.\(item.id.key)")
            .contextMenu { actions(item, personal: personal, editable: editable) }
            Menu {
                actions(item, personal: personal, editable: editable)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Aktionen")
            .accessibilityValue(Text(verbatim: item.title))
        }
    }

    @ViewBuilder private func actions(_ item: TaskItem, personal: GitHubInboxIssue?, editable: Bool) -> some View {
        if editable, item.editableFields.contains(.due) || personal != nil {
            Button("Fälligkeit festlegen", systemImage: "calendar.badge.plus") {
                if let personal { planning = personal }
                else { editing = InboxEdit(item: item, intent: .dueDate) }
            }
        }
        if item.id.source == .github {
            GitHubInboxMenu(issue: item, readOnly: !editable, edit: { editing = $0 })
        } else {
            Button("Aufgabe öffnen", systemImage: "doc.text") { editing = InboxEdit(item: item) }
            if item.id.source == .reminders && editable {
                if item.canToggleCompletion {
                    Button("Erledigt", systemImage: "checkmark.circle") { Task { await list.complete(item.id) } }
                }
                Button("Löschen …", systemImage: "trash", role: .destructive) { deleting = item }
            }
            if item.id.source == .jira, editable, let record = jira?.record(for: item.id) {
                if item.editableFields.contains(.assignees) {
                    Button("Zuweisen", systemImage: "person.2") { editing = InboxEdit(item: item) }
                }
                if record.permissions?.contains("TRANSITION_ISSUES") != false {
                    ForEach(record.transitions.filter(\.supportsEditor)) { step in
                        Button(step.label) { editing = InboxEdit(item: item, intent: .jiraTransition(step.id)) }
                    }
                }
            }
            if let link = TaskIssueLink(item) { TaskIssueLinkButtons(link: link) }
        }
    }

    @ViewBuilder private func editor(_ request: InboxEdit, lists: [ListInfo]) -> some View {
        let item = request.item
        if let provider = list.provider(for: item.id.source) {
            let containers = lists.filter(\.isWritable).map { TaskContainer(id: $0.id, name: $0.title, colorHex: $0.colorHex) }
            TaskEditorView(item: item, provider: provider, calendar: list.calendar,
                           containers: item.id.source == .reminders ? containers : [],
                           addComment: AppTaskEditorSheet.commentAction(for: provider),
                           isReadOnly: !writable(item, lists: lists), inboxIntent: request.intent) { saved, requested in
                if saved.id.source == .github {
                    justClosed = saved.isCompleted ? saved : nil
                    assignmentWarning = nil
                }
                if list.items.contains(where: { $0.id == saved.id }) || provider.isListed(saved) {
                    list.didSave(saved, requestedAssignees: requested, wasCompleted: item.isCompleted)
                } else if saved.id.source == .github {
                    let missing = AssigneeRules.missing(requested: requested, actual: saved.assignees)
                    if !missing.isEmpty {
                        assignmentWarning = TaskListModel.unassignedMessage(number: saved.issueNumber, created: false, missing: missing)
                    }
                }
            }
        }
    }
}
