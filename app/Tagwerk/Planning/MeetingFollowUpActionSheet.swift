import GitHubKit
import RemindersKit
import SwiftUI
import TagwerkCore

/// A blank editor for one draft. Changing the source cannot carry a waiting
/// mark or local-only inputs into an external task.
struct MeetingFollowUpActionSheet: View {
    let store: MeetingFollowUpStore
    let add: (ConfirmedTaskBatch.Step, MeetingFollowUpPlan.Waiting?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var id = UUID()
    @State private var title = ""
    @State private var notes = ""
    @State private var source = TaskSource.local
    @State private var load: CognitiveLoad?
    @State private var waiting = false
    @State private var person = ""
    @State private var followUp: Date
    @State private var hasDue = false
    @State private var due: Date
    @State private var reminder: ReminderChoice?
    @State private var catalog: GitHubCatalog?
    @State private var viewerID: String?
    @State private var loading = false
    @State private var repository: String?
    @State private var projectIDs = Set<String>()
    @State private var editedProjects = false
    @State private var jira: JiraTaskProvider?
    @State private var form = JiraCreationModel()
    @State private var added = false

    private struct ReminderChoice: Hashable {
        let id: String
        let account: String
    }

    init(store: MeetingFollowUpStore, add: @escaping (ConfirmedTaskBatch.Step, MeetingFollowUpPlan.Waiting?) -> Void) {
        self.store = store
        self.add = add
        let tomorrow = store.model.today.adding(days: 1, calendar: store.model.calendar).startDate(in: store.model.calendar)
        _followUp = State(initialValue: tomorrow)
        _due = State(initialValue: tomorrow)
    }

    private var environment: AppEnvironment { store.environment }

    private var lists: [ListInfo] {
        guard environment.reminderStore.accessState == .fullAccess else { return [] }
        return environment.reminderStore.lists().filter {
            $0.isWritable && $0.sourceID?.isEmpty == false && $0.id != environment.settings.shoppingListID
                && environment.settings.selectedReminderListIDs?.contains($0.id) != false
        }
    }

    private var sources: [TaskSource] {
        NewTaskSheet.availableTargets(in: environment.taskList).filter {
            !$0.isRemote || environment.modules.isEnabled(.remote)
        }
    }

    private var target: ConfirmedTaskBatch.Target? {
        switch source {
        case .local: return .local
        case .reminders:
            guard let reminder else { return nil }
            return .reminders(listID: reminder.id)
        case .github:
            guard let repository, let login = environment.gitHub.login, let viewerID,
                  environment.gitHub.viewerID == viewerID, catalog?.repositories.contains(repository) == true else { return nil }
            return .github(login: login, repository: repository, projectIDs: projectIDs.sorted())
        case .jira:
            guard let jira, environment.activeJiraInboxSource === jira, form.ready,
                  let project = form.project, let type = form.type else { return nil }
            return .jira(accountID: jira.account.accountID, projectID: project.id, issueTypeID: type.id,
                         priorityID: form.priorityID, parentKey: form.parent, fields: form.inputs)
        }
    }

    private var containsAddress: Bool {
        var values = [title, notes]
        if source == .local && waiting { values.append(person) }
        if source == .jira {
            values.append(form.parent ?? "")
            values.append(contentsOf: form.inputs.values)
        }
        return values.contains(where: MeetingFollowUpPlan.hasAddress)
    }

    private var supportsDueDate: Bool {
        source != .github || MeetingFollowUpPlan.supportsGitHubDueDate(projectIDs: Array(projectIDs), in: catalog)
    }

    private var draft: ConfirmedTaskBatch.Step? {
        guard !added, !containsAddress, let target else { return nil }
        let text = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        var step = ConfirmedTaskBatch.Step(id: id, target: target, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                           notes: text.isEmpty ? nil : text, load: load)
        if hasDue {
            guard supportsDueDate else { return nil }
            step.due = DueDate(date: due, includeTime: false, calendar: store.model.calendar)
        }
        if source == .github { step.sourceAccountID = viewerID }
        if source == .reminders { step.sourceAccountID = reminder?.account }
        if source == .jira {
            guard let jira, let project = form.project, let type = form.type, let fields = form.fields else { return nil }
            if fields.permits("timetracking") { step.estimateMinutes = form.estimate }
            guard (try? JiraWrite.create(step.draft, project: project, type: type, meta: fields,
                                         account: jira.account, priorities: jira.catalog.priorities)) != nil else { return nil }
        }
        guard step.isValid(calendar: store.model.calendar), environment.canUseTaskBatchTarget(step) else { return nil }
        return step
    }

    var body: some View {
        NavigationStack {
            Form {
                if phase == .active {
                    Section {
                        FormChoiceRow(title: "Ziel", selection: $source, options: sources) { value in
                            switch value {
                            case .local: String(localized: "Lokal")
                            case .reminders: String(localized: "Erinnerungen")
                            case .github: "GitHub"
                            case .jira: "Jira"
                            }
                        }
                        TextField(form: "Titel", text: $title, axis: .vertical)
                            .frame(minHeight: 44)
                            .keyboardDoneButton()
                            .accessibilityIdentifier(AccessibilityID.Meeting.actionTitle)
                        TextField(form: "Aufgabennotiz", text: $notes, axis: .vertical)
                            .frame(minHeight: 44)
                            .keyboardDoneButton()
                        if containsAddress { Text("Bitte entferne E-Mail-Adressen.").foregroundStyle(.redText) }
                    } footer: {
                        WrappingTextLabel.footnote("Nur die hier eingegebenen Aufgabenfelder werden nach deiner Freigabe an das Ziel gesendet.")
                    }
                    destination
                    Section {
                        if source != .github || !projectIDs.isEmpty || hasDue {
                            Toggle("Fälligkeit", isOn: $hasDue)
                                .disabled(!supportsDueDate && !hasDue)
                            if !supportsDueDate { Text("Kein beschreibbares Fälligkeitsfeld").foregroundStyle(.secondaryText) }
                            if hasDue { dateField("Fällig am", selection: $due, identifier: "meeting.due") }
                        }
                        FormChoiceRow(title: "Anspruch (lokal)", selection: $load, options: TaskLoadText.choices,
                                      name: TaskLoadText.choiceName)
                    }
                }
            }
            .navigationTitle("Aktion hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.add) {
                        guard let draft, phase == .active, store.available else { return }
                        added = true
                        let wait = MeetingFollowUpPlan.Waiting(person: person, day: PlanDay(date: followUp, calendar: store.model.calendar))
                        add(draft, source == .local && waiting ? wait : nil)
                        dismiss()
                    }
                    .disabled(phase != .active || draft == nil)
                    .accessibilityIdentifier(AccessibilityID.Meeting.addDraft)
                }
            }
            .task(id: source) { await selectSource() }
            .onChange(of: repository) { _, _ in projectIDs = [] }
        }
        .formSheetPresentation(requiresFullHeight: true)
    }

    private func dateField(_ label: LocalizedStringResource, selection: Binding<Date>, identifier: String) -> some View {
        VStack(alignment: .leading) {
            Text(label).accessibilityHidden(true)
            DatePicker(selection: selection, displayedComponents: .date) { Text(label) }
                .labelsHidden()
                .accessibilityLabel(Text(label))
                .accessibilityIdentifier(identifier)
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder private var destination: some View {
        switch source {
        case .local:
            Section {
                WrappingToggle("Als wartend markieren", isOn: $waiting)
                    .accessibilityIdentifier(AccessibilityID.Meeting.waiting)
                if waiting {
                    TextField(form: "Warten auf", text: $person, axis: .vertical).frame(minHeight: 44)
                    dateField("Nachfassen am", selection: $followUp, identifier: AccessibilityID.Meeting.followUpDate)
                }
            }
        case .reminders:
            Section {
                let choices = lists.compactMap { list in list.sourceID.map { ReminderChoice(id: list.id, account: $0) } }
                FormChoiceRow(title: "Liste", selection: $reminder, options: [nil] + choices.map(Optional.some)) { choice in
                    guard let choice, let list = lists.first(where: { $0.id == choice.id && $0.sourceID == choice.account })
                    else { return String(localized: "Auswählen") }
                    return list.title + " · " + store.reminderAccount(choice.account)
                }
                if choices.isEmpty { Text("Keine beschreibbare Liste verfügbar.") }
            }
        case .github:
            Section {
                if let login = environment.gitHub.login { Text(verbatim: "GitHub · " + login) }
                RepositoryChoiceRow(repositories: catalog?.repositories ?? [], selection: $repository, isLoading: loading)
                if let repository, let catalog {
                    ProjectChoiceRow(projects: catalog.projects.filter(\.canWrite),
                                     linkedProjectIDs: Set(catalog.projectIDs(linkedTo: repository)),
                                     linkedRepository: repository, selection: $projectIDs, edited: $editedProjects)
                }
                if !loading && catalog == nil { Text("Repositories konnten nicht geladen werden.") }
            }
        case .jira:
            if let jira, environment.activeJiraInboxSource === jira { jiraFields(jira) }
            else { Text("Die Jira-Verbindung hat sich geändert. Öffne den Entwurf erneut.") }
        }
    }

    private func jiraFields(_ jira: JiraTaskProvider) -> some View {
        Section {
            Text(verbatim: jira.account.site.name + " · " + jira.account.displayName)
            FormChoiceRow(title: "Projekt", selection: Binding(
                get: { form.project }, set: { choice in Task { await form.select(choice, in: jira) } }
            ), options: [nil] + jira.catalog.projects.map(Optional.some)) { $0?.title ?? String(localized: "Auswählen") }
            if !form.types.isEmpty {
                FormChoiceRow(title: "Vorgangstyp", selection: Binding(
                    get: { form.type }, set: { choice in if let choice { Task { await form.selectType(choice, in: jira) } } }
                ), options: form.types.map(Optional.some)) { $0?.name ?? String(localized: "Auswählen") }
            }
            if let fields = form.fields {
                if fields.permits("priority") {
                    JiraPriorityRow(choices: fields.choices(defaults: jira.catalog.priorities),
                                    selection: $form.priorityID, empty: String(localized: "Standard"))
                }
                if fields.permits("parent") { JiraParentRow(key: $form.parent) }
                if fields.permits("timetracking") { EstimateField(minutes: $form.estimate) }
                JiraRequiredControls(fields: fields.additional, inputs: $form.inputs)
                if fields.requiredWithoutDefault.contains("labels") {
                    Text("Dieser Vorgang erfordert zusätzliche Angaben in Jira.")
                }
            }
            if form.loading { ProgressView() }
            if let error = form.errorText { Text(error).foregroundStyle(.redText) }
        }
    }

    private func selectSource() async {
        if source == .jira {
            jira = environment.activeJiraInboxSource
            form = JiraCreationModel()
        }
        guard source == .github, environment.modules.isEnabled(.remote),
              environment.taskList.provider(for: .github) === environment.gitHub else { return }
        hasDue = false
        repository = nil
        projectIDs = []
        catalog = nil
        loading = true
        let provider = environment.gitHub
        let viewer = provider.viewerID
        let selection = await provider.catalog(maxAge: AppEnvironment.catalogMaxAge)
        guard !Task.isCancelled else { return }
        loading = false
        guard viewer == provider.viewerID else { return }
        viewerID = viewer
        catalog = selection
    }
}
