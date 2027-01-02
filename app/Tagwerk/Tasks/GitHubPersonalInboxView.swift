import GitHubKit
import SwiftUI
import TagwerkCore

enum GitHubPersonalInboxPlaceholder: Equatable {
    case none, initialLoading, empty, noPlannedMatches

    init(state: SourceState?, loading: Bool, refreshing: Bool, hasMatches: Bool, hasWarning: Bool, excludesUnplanned: Bool = false) {
        guard !hasMatches, !hasWarning else { self = .none; return }
        // Reload keeps the previous snapshot, including a confirmed empty result.
        switch state {
        case .loaded: self = excludesUnplanned ? .noPlannedMatches : .empty
        case nil where loading && !refreshing: self = .initialLoading
        default: self = .none
        }
    }
}

struct GitHubPersonalInboxView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var planning: GitHubInboxIssue?
    @State private var editing: InboxEdit?
    @State private var justClosed: TaskItem?
    @State private var assignmentWarning: String?
    @State private var refreshing = false
    @State private var plannedOnly = false
    @State private var query = ""

    private var source: GitHubTaskProvider { environment.gitHub }
    private var list: TaskListModel { environment.taskList }
    private var offline: Bool { source.offlineSince != nil || list.sourceStates[.github]?.isOffline == true }

    var body: some View {
        let search = GitHubInboxSearch(query)
        let snapshot = TaskInboxSnapshot(environment: environment)
        let matches = snapshot.outside.filter { search.matches($0.item) }
        let issues = plannedOnly ? matches.filter { $0.personalPlan != nil } : matches
        let groups = Dictionary(grouping: issues, by: { $0.item.container.id })
        let warning = snapshot.warning(.github)
            ?? (offline ? String(localized: "Offline. Die Liste kann unvollständig sein und ist nur lesbar.") : nil)
        let placeholder = GitHubPersonalInboxPlaceholder(
            state: list.sourceStates[.github], loading: list.loadingSources.contains(.github),
            refreshing: refreshing, hasMatches: !issues.isEmpty, hasWarning: warning != nil,
            excludesUnplanned: plannedOnly && !matches.isEmpty
        )
        List {
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle")
            }
            Toggle("Nur persönlich geplant", isOn: $plannedOnly)
            if let justClosed {
                Button("Geschlossenes Issue öffnen") { editing = InboxEdit(item: justClosed) }
            }
            if placeholder == .empty || placeholder == .noPlannedMatches {
                ContentUnavailableView {
                    Label {
                        if placeholder == .noPlannedMatches { Text("Keine persönlich geplanten Treffer") }
                        else { Text("Keine passenden Issues") }
                    } icon: { Image(systemName: search.isEmpty ? "tray" : "magnifyingglass") }
                } actions: {
                    if placeholder == .noPlannedMatches {
                        Button("Auch ungeplante anzeigen") { plannedOnly = false }
                    }
                    if !search.isEmpty {
                        Button("Suche leeren") { query = "" }
                    }
                }
            }
            ForEach(groups.keys.sorted(), id: \.self) { repository in
                Section {
                    ForEach(groups[repository] ?? []) { issue in
                        row(issue)
                            .groupedListRow()
                    }
                } header: {
                    Text(verbatim: repository).textCase(nil)
                }
            }
        }
        .navigationTitle("GitHub · Ohne Projekt")
        .navigationBarTitleDisplayMode(.inline)
        .adaptiveListSearch(text: $query, prompt: Text("Titel, Repository oder #Nummer"))
        .overlay {
            if placeholder == .initialLoading {
                ProgressView("Wird geladen …")
                    .controlSize(.small)
                    .allowsHitTesting(false)
            }
        }
        .task { await list.refreshForNavigation(only: [.github]) }
        .refreshable {
            refreshing = true
            defer { refreshing = false }
            await list.refreshForNavigation(only: [.github], manual: true)
        }
        .alert("Zuweisung fehlgeschlagen", isPresented: Binding(get: { assignmentWarning != nil },
               set: { if !$0 { assignmentWarning = nil } })) {
            Button("OK") {}
        } message: { Text(verbatim: assignmentWarning ?? "") }
        .sheet(item: $planning) { issue in
            PersonalDatesSheet(issue: issue, session: source.account)
        }
        .onChange(of: source.account) { _, _ in editing = nil; justClosed = nil; planning = nil }
        .sheet(item: $editing) { request in
            let item = request.item
            TaskEditorView(item: item, provider: source, calendar: list.calendar, containers: [],
                           addComment: AppTaskEditorSheet.commentAction(for: source), isReadOnly: offline,
                           inboxIntent: request.intent) { saved, requested in
                if list.items.contains(where: { $0.id == saved.id }) || (item.isCompleted && source.cachedTasks.contains(where: { $0.id == saved.id })) {
                    list.didSave(saved, requestedAssignees: requested, wasCompleted: item.isCompleted)
                } else {
                    let missing = AssigneeRules.missing(requested: requested, actual: saved.assignees)
                    if !missing.isEmpty {
                        assignmentWarning = TaskListModel.unassignedMessage(number: saved.issueNumber, created: false, missing: missing)
                    }
                }
                justClosed = saved.isCompleted ? saved : nil
            }
            .measureTaskUsage(true)
        }
    }

    private func row(_ issue: GitHubInboxIssue) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { editing = InboxEdit(item: issue.item) } label: {
                Text(verbatim: issue.item.title).font(.headline).multilineTextAlignment(.leading)
            }
            .accessibilityIdentifier("github.personalInbox.edit")
            if issue.needsProject {
                Text("Kein aktives Projekt sichtbar").font(.subheadline).foregroundStyle(.secondaryText)
            } else {
                Text(verbatim: issue.projects.map(\.name).joined(separator: " · ")).font(.subheadline)
                if !issue.listedInProject {
                    NavigationLink {
                        GitHubProjectsPage(preferredIDs: Set(issue.projects.map(\.id)))
                    } label: {
                        Label("Projekt hinzufügen", systemImage: "folder.badge.plus")
                    }
                }
            }
            if let plan = issue.personalPlan {
                Text("Persönliche Planung · nur in Tagwerk").font(.caption.weight(.medium))
                if let start = plan.start { Text("Start ab \(start.startDate(in: list.calendar), format: .dateTime.day().month().year())") }
                if let due = plan.due { Text("Fällig am \(due.startDate(in: list.calendar), format: .dateTime.day().month().year())") }
                if !issue.needsProject {
                    Text("Für die Aufgabenliste gelten jetzt die Projektdaten. Deine persönlichen Daten bleiben als Notiz erhalten.")
                        .font(.footnote).foregroundStyle(.secondaryText)
                }
            }
            if issue.needsProject || issue.personalPlan != nil {
                Button { planning = issue } label: {
                    if issue.personalPlan == nil { Label("Persönlich planen", systemImage: "calendar.badge.plus") }
                    else { Label("Persönliche Planung", systemImage: "calendar") }
                }
                .disabled(offline || list.loadingSources.contains(.github))
            }
            if let url = issue.item.url { Link("Auf GitHub öffnen", destination: url) }
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .contextMenu {
            GitHubInboxMenu(issue: issue.item, readOnly: offline || list.loadingSources.contains(.github),
                            edit: { editing = $0 }, plan: issue.needsProject || issue.personalPlan != nil ? { planning = issue } : nil)
        }
    }
}

struct PersonalDatesSheet: View {
    let issue: GitHubInboxIssue
    let session: UUID
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var start: PlanDay?
    @State private var due: PlanDay?
    @State private var failure: String?
    @State private var removal: Removal?

    init(issue: GitHubInboxIssue, session: UUID) {
        self.issue = issue
        self.session = session
        _start = State(initialValue: issue.personalPlan?.start)
        _due = State(initialValue: issue.personalPlan?.due)
    }

    var body: some View {
        NavigationStack {
            Form {
                Text(verbatim: issue.item.title).font(.headline)
                if issue.needsProject {
                    Section {
                        day("Startdatum", value: $start)
                        day("Fälligkeit", value: $due)
                        if let start, let due, start > due {
                            Text("Das Startdatum muss vor oder auf der Fälligkeit liegen.")
                        }
                    } footer: {
                        Text("Die Daten bleiben auf diesem Gerät. Das Startdatum begrenzt die Planung und erstellt keinen Kalendertermin.")
                    }
                    Button("In Aufgaben übernehmen") {
                        if let plan = PersonalIssuePlan(start: start, due: due) { save(plan) }
                    }.disabled(PersonalIssuePlan(start: start, due: due) == nil)
                }
                if issue.personalPlan != nil {
                    Button("Persönliche Planung entfernen", role: .destructive, action: requestRemoval)
                }
                if let failure { Text(verbatim: failure) }
            }
            .navigationTitle("Persönliche Planung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
            .alert("Persönliche Planung entfernen?", isPresented: isConfirmingRemoval, presenting: removal) { confirmed in
                Button("Abbrechen", role: .cancel) {}
                Button("Entfernen", role: .destructive) { confirmRemoval(confirmed) }
            } message: { confirmed in
                Text(verbatim: confirmed.message(calendar: environment.taskList.calendar, locale: locale))
            }
        }
    }

    private var isConfirmingRemoval: Binding<Bool> {
        Binding(get: { removal != nil }, set: { if !$0 { removal = nil } })
    }

    private var currentRemoval: Removal? {
        guard environment.gitHub.account == session,
              let current = environment.gitHub.outsideProjects.first(where: { $0.id == issue.id }),
              current.item.version == issue.item.version,
              let plan = current.personalPlan else { return nil }
        let day = environment.planning.planStore.assignment(for: issue.item.id)
        return Removal(plan: plan, needsProject: current.needsProject, assignedDay: day)
    }

    private func requestRemoval() {
        guard let current = currentRemoval else {
            failure = String(localized: "Die persönliche Planung hat sich geändert. Öffne sie erneut.")
            return
        }
        failure = nil
        removal = current
    }

    private func confirmRemoval(_ confirmed: Removal) {
        guard currentRemoval == confirmed else {
            failure = String(localized: "Die persönliche Planung hat sich geändert. Öffne sie erneut.")
            return
        }
        save(nil, unassignDay: confirmed.dayToRemove != nil)
    }

    struct Removal: Equatable {
        let plan: PersonalIssuePlan
        let needsProject: Bool
        let dayToRemove: PlanDay?

        init(plan: PersonalIssuePlan, needsProject: Bool, assignedDay: PlanDay?) {
            self.plan = plan
            self.needsProject = needsProject
            dayToRemove = needsProject ? assignedDay : nil
        }

        func message(calendar: Calendar, locale: Locale) -> String {
            func date(_ day: PlanDay) -> String {
                DateText.numericDate(day, calendar: calendar, locale: locale)
            }
            var lines = [String(localized: "Deine persönliche Planung wird in Tagwerk entfernt.", locale: locale)]
            if let start = plan.start {
                lines.append(String(localized: "Persönlicher Start ab \(date(start))", locale: locale))
            }
            if let due = plan.due {
                lines.append(String(localized: "Persönlich fällig am \(date(due))", locale: locale))
            }
            if let dayToRemove {
                lines.append(String(localized: "Die Einplanung am \(date(dayToRemove)) wird ebenfalls entfernt.", locale: locale))
            }
            if needsProject {
                lines.append(String(localized: "Das Issue verschwindet aus deinen Aufgaben.", locale: locale))
            }
            lines.append(String(localized: "Das Issue und seine Daten bleiben auf GitHub unverändert.", locale: locale))
            return lines.joined(separator: "\n")
        }
    }

    private func day(_ title: LocalizedStringKey, value: Binding<PlanDay?>) -> some View {
        let calendar = environment.taskList.calendar
        let today = PlanDay(date: Date(), calendar: calendar)
        return Group {
            Toggle(title, isOn: Binding(get: { value.wrappedValue != nil },
                                       set: { value.wrappedValue = $0 ? today : nil }))
            if value.wrappedValue != nil {
                DatePicker(title, selection: Binding(get: { (value.wrappedValue ?? today).startDate(in: calendar) },
                                                    set: { value.wrappedValue = PlanDay(date: $0, calendar: calendar) }),
                           displayedComponents: .date)
                .environment(\.calendar, calendar)
                .environment(\.timeZone, calendar.timeZone)
            }
        }
    }

    private func save(_ plan: PersonalIssuePlan?, unassignDay: Bool = false) {
        AppTelemetry.client.record(.remotePersonal)
        do {
            try environment.taskList.setPersonalPlan(plan, issue: issue, session: session)
            let planning = environment.planning
            if unassignDay { planning.planStore.unassign(issue.item.id) }
            Task { await planning.reload() }
            dismiss()
        } catch {
            failure = TaskListModel.message(for: error)
        }
    }
}
