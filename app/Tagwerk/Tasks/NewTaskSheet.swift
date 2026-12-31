import GitHubKit
import SwiftUI
import TagwerkCore
import TagwerkTelemetry

/// Creates a task in the selected source.
struct NewTaskSheet: View {
    let model: TaskListModel
    // Measurement requires an explicit general-purpose entry point. Shared and private flows keep the default.
    enum UsageSource { case excluded, taskList, projectOrSearch }
    private let usageSource: UsageSource
    private var fromTaskList: Bool { usageSource == .taskList }
    @State private var creation: TelemetryMeasurement?
    /// Called after the task was created (the thoughts note counts it as derived).
    let onCreated: (() -> Void)?
    /// Recheck a prefilled task's source and edited title immediately before the write.
    private let validateCreation: (@MainActor (String) -> String?)?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var target: TaskSource

    /// Offered by shared items: "Verwerfen" removes the item instead of only closing the sheet.
    private let onDiscard: (() -> Void)?

    /// The project the task is created for (#348): the sheet opens with its source and fills what the project determines.
    private let destination: NewTaskDestination?
    /// Keep a reviewed note draft on the exact connection the user opened.
    private let jiraReviewSource: JiraTaskProvider?

    /// `prefilledTitle` only fills the title; source and the other fields stay as in any new task. Shared content and mails
    /// also fill the notes (the link goes on its own last line) and the due date; a date without a time sets no time.
    init(model: TaskListModel, usageSource: UsageSource = .excluded, prefilledTitle: String? = nil, onCreated: (() -> Void)? = nil,
         prefilledNotes: String? = nil, prefilledURL: URL? = nil, prefilledDue: DueDate? = nil, onDiscard: (() -> Void)? = nil,
         destination: NewTaskDestination? = nil, jiraReviewSource: JiraTaskProvider? = nil,
         validateCreation: (@MainActor (String) -> String?)? = nil) {
        self.model = model
        self.usageSource = usageSource
        self.onCreated = onCreated
        self.validateCreation = validateCreation
        self.onDiscard = onDiscard
        self.destination = destination
        self.jiraReviewSource = jiraReviewSource
        _text = State(initialValue: NewTaskText(title: prefilledTitle, notes: prefilledNotes, url: prefilledURL))
        let dueFields = NewTaskPrefill.dueFields(prefilledDue, calendar: model.calendar, fallback: model.now())
        _hasDue = State(initialValue: dueFields.hasDue)
        _dueDate = State(initialValue: dueFields.date)
        _hasTime = State(initialValue: dueFields.hasTime)
        let available = Set(Self.availableTargets(in: model))
        var initialTarget = model.creationTarget(available: available)
        // A project decides the source, also when the source is not among the available ones (a UI test without GitHub account).
        if let destination { initialTarget = destination.source }
        if jiraReviewSource != nil { initialTarget = .jira }
        _target = State(initialValue: initialTarget)
        _priority = State(initialValue: initialTarget == .reminders ? .p4 : nil)
        // The default is always the signed-in user, never a remembered choice.
        let login = (model.provider(for: .github) as? GitHubTaskProvider)?.login
        _assignees = State(initialValue: Set([login].compactMap { $0 }))
    }
    @State private var text: NewTaskText
    private enum ExitAction { case cancel, discardShare }
    @State private var pendingExit: ExitAction?
    @State private var hasDue = false
    @State private var hasTime = false
    @State private var dueDate: Date
    @State private var priority: Priority?
    @State private var jiraForm = JiraCreationModel()
    private var jira: JiraTaskProvider? { model.provider(for: .jira) as? JiraTaskProvider }
    @State private var listID: String?
    @State private var reminderLists: [TaskContainer] = []
    @State private var catalog: GitHubCatalog?
    @State private var editingAssignment = false
    @State private var repository: String?
    @State private var selectedLabels: [String] = []
    @State private var projectIDs: Set<String> = []
    @State private var projectsEdited = false
    /// The repository that came with the project: the projects were filled in with it, so its change must not preselect them again.
    @State private var skipPreselectFor: String?
    @State private var destinationApplied = false
    @State private var startStatus: String?
    @State private var gitHubError: String?
    @State private var isLoadingCatalog = false
    @State private var assignees: Set<String>
    /// The user changed the people; until then the draft keeps the default "Ich" (`nil`).
    @State private var assigneesChosen = false
    @State private var assigneeLoad: AssigneeLoad = .idle
    @State private var recurrence: Recurrence?
    /// The reminders of the new task; created when the sheet appears, because the defaults come from the settings.
    @State private var reminders: NewTaskReminders?
    /// Set when the task was created but its reminders could not be written: the sheet then only offers to close.
    @State private var remindersError: String?
    @State private var saveError: String?
    @State private var jiraCreated = false
    @State private var jiraUnconfirmed = false
    @State private var jiraChecked = false
    @State private var isSaving = false

    private var gitHub: GitHubTaskProvider? { model.provider(for: .github) as? GitHubTaskProvider }

    /// A project may preselect a source before the list of writable sources finishes loading.
    /// Keep that selection visible without offering it again after a switch away.
    private var targets: [TaskSource] {
        if jiraReviewSource != nil { return [.jira] }
        let available = Self.availableTargets(in: model)
        return available.contains(target) ? available : available + [target]
    }

    /// People offered for the chosen repository: the signed-in user first, also while loading or after a failed load.
    private var assigneeCandidates: [String] {
        AssigneeSelection.ordered(candidates: assigneeLoad.logins(for: repository), me: gitHub?.login)
    }

    /// The chosen people in menu order.
    private var selectedAssignees: [String] { assigneeCandidates.filter(assignees.contains) }

    /// Sources a task can be created in right now (registered and loaded; Local always).
    static func availableTargets(in model: TaskListModel) -> [TaskSource] {
        [.local, .reminders, .github, .jira].filter { source in
            if source == .jira, let jira = model.provider(for: source) as? JiraTaskProvider, !jira.account.site.canWrite {
                return false
            }
            guard model.provider(for: source) != nil, let state = model.sourceStates[source] else {
                return source == .local
            }
            return state == .loaded
        }
    }

    private var alreadyCreated: Bool { jiraCreated || remindersError != nil }

    private var dismissal: NewTaskText.Dismissal {
        text.dismissal(isSaving: isSaving, alreadyCreated: alreadyCreated)
    }

    private var canUseDueShortcuts: Bool {
        guard Self.availableTargets(in: model).contains(target) else { return false }
        guard target == .jira else { return true }
        return (jiraReviewSource == nil || jira === jiraReviewSource) && jiraForm.fields?.permits("duedate") == true
    }

    private var canSave: Bool {
        let whitespace: CharacterSet = validateCreation == nil ? .whitespaces : .whitespacesAndNewlines
        guard !isSaving, !alreadyCreated, !text.title.trimmingCharacters(in: whitespace).isEmpty else { return false }
        if let jiraReviewSource, jira !== jiraReviewSource || model.sourceStates[.jira] != .loaded { return false }
        if target == .jira {
            guard !jiraUnconfirmed || jiraChecked else { return false }
            return jira?.account.site.canWrite == true && jiraForm.ready && (text.notes.isEmpty || jiraForm.fields?.permits("description") == true)
                && (!hasDue || jiraForm.fields?.permits("duedate") == true)
                && (hasDue || jiraForm.fields?.requiredWithoutDefault.contains("duedate") != true)
                && (!text.notes.isEmpty || jiraForm.fields?.requiredWithoutDefault.contains("description") != true)
        }
        // A GitHub issue needs a repository; a project is optional (#153).
        return target != .github || repository != nil
    }

    /// Projects linked to the chosen repository.
    private var linkedProjectIDs: Set<String> {
        guard let repository, let catalog else { return [] }
        return Set(catalog.projectIDs(linkedTo: repository))
    }

    /// Projects of the catalog that are selected, in catalog order.
    private var selectedProjects: [ProjectInfo] { (catalog?.projects ?? []).filter { projectIDs.contains($0.id) } }

    /// Start stages that all selected projects have; empty without a project.
    private var startStatusOptions: [String] {
        ProjectSelection.commonStatusOptions(selectedProjects.map(GitHubMapping.statusOptions(in:)))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let remindersError {
                    Section {
                        Label(remindersError, systemImage: "exclamationmark.triangle").foregroundStyle(.redText)
                    } footer: {
                        Text("Die Aufgabe ist angelegt. Die Erinnerungen kannst du im Editor setzen.")
                            .foregroundStyle(.secondaryText)
                    }
                } else if let saveError {
                    Section {
                        Label(saveError, systemImage: "exclamationmark.triangle").foregroundStyle(.redText)
                        if target == .jira && jiraUnconfirmed {
                            Toggle("Ich habe in Jira geprüft, dass der Vorgang noch fehlt.", isOn: $jiraChecked)
                        }
                    }
                }
                if let jiraReviewSource {
                    if jira !== jiraReviewSource || model.sourceStates[.jira] != .loaded {
                        Text("Die Jira-Verbindung hat sich geändert. Öffne den Entwurf erneut.").foregroundStyle(.orangeText)
                    } else {
                        Text(verbatim: "Jira · \(jiraReviewSource.account.site.name)")
                    }
                } else if targets.count > 1 {
                    AdaptiveSegments(title: "Anlegen als", selection: $target, options: targets) {
                        Text(label(for: $0))
                    }
                }

                Section {
                    if text.hasPrefilledTitle {
                        TextField(form: "Titel", text: $text.title, axis: .vertical)
                            .accessibilityLabel("Titel")
                            .accessibilityIdentifier(AccessibilityID.Tasks.sharedTitle)
                            .lineLimit(1...4)
                            .keyboardDoneButton()
                    } else {
                        TextField(form: "Titel", text: $text.title)
                    }
                    if !target.isRemote || (target == .jira && (jiraForm.fields?.permits("description") == true || !text.notes.isEmpty)) {
                        TextField(form: "Notiz", text: $text.notes, axis: .vertical).keyboardDoneButton()
                    }
                }

                if target == .github {
                    Section {
                        if let repository, gitHubError == nil, !editingAssignment {
                            let people = assigneesChosen ? selectedAssignees : [gitHub?.login].compactMap { $0 }
                            let details = selectedProjects.map(\.title) + [startStatus].compactMap { $0 } + people
                            Button { editingAssignment = true } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        WrappingTextLabel(text: repository, style: .headline)
                                        if !details.isEmpty {
                                            WrappingTextLabel(text: details.joined(separator: " · "), style: .subheadline,
                                                              color: UIColor(Color.secondaryText))
                                        }
                                    }
                                    Image(systemName: "pencil")
                                        .foregroundStyle(.tint)
                                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(repository)
                            .accessibilityValue(details.formatted(.list(type: .and)))
                            .accessibilityHint("Zuordnung bearbeiten")
                            .accessibilityIdentifier("task.github.assignment")
                        } else {
                            RepositoryChoiceRow(repositories: catalog?.repositories ?? [], selection: $repository, isLoading: isLoadingCatalog)
                            ProjectChoiceRow(projects: catalog?.projects ?? [],
                                             linkedProjectIDs: linkedProjectIDs, linkedRepository: repository,
                                             selection: $projectIDs, edited: $projectsEdited)
                            if !startStatusOptions.isEmpty {
                                Picker("Status", selection: $startStatus) {
                                    ForEach(startStatusOptions, id: \.self) { Text($0).tag(Optional($0)) }
                                }
                            }
                            AssigneeSelectionRow(candidates: assigneeCandidates, me: gitHub?.login, load: assigneeLoad,
                                                 selection: Binding(get: { assignees },
                                                                    set: { assignees = $0; assigneesChosen = true }),
                                                 isEnabled: repository != nil, showsDefaultMe: !assigneesChosen)
                            if repository != nil && gitHubError == nil {
                                Button("Fertig") { editingAssignment = false }
                            }
                        }
                    } footer: {
                        if let gitHubError {
                            Text(gitHubError).foregroundStyle(.secondaryText)
                        } else {
                            Text(gitHubFooter).foregroundStyle(.secondaryText)
                        }
                    }
                    .task(id: target) { await loadCatalog() }
                    .onChange(of: startStatusOptions, initial: true) { _, options in
                        startStatus = ProjectSelection.startStatus(current: startStatus, options: options)
                    }
                    .task(id: repository) { await loadAssignees() }
                    .onChange(of: repository) { _, repo in
                        selectedLabels = []
                        if let skipped = skipPreselectFor {
                            skipPreselectFor = nil
                            if repo == skipped { return }
                        }
                        // Preselect the projects linked to the chosen repository.
                        guard let repo, let catalog else { return }
                        projectIDs = ProjectSelection.preselect(current: projectIDs, linked: Set(catalog.projectIDs(linkedTo: repo)),
                                                                edited: projectsEdited)
                    }
                }

                if target == .github, let gitHub, let repository, !editingAssignment {
                    Section {
                        GitHubLabelPicker(source: gitHub, repository: repository, selection: selectedLabels,
                                          creating: true, readOnly: false, measuresUsage: usageSource != .excluded,
                                          toggle: { label, selected, session in
                            guard session == gitHub.account, self.repository == repository else { throw CancellationError() }
                            selectedLabels.removeAll { $0 == label.name }
                            if selected { selectedLabels.append(label.name) }
                        }, deleted: { _ in })
                        .id(repository)
                        .onChange(of: gitHub.account) { _, _ in selectedLabels = [] }
                    }
                }
                if target == .jira, let jira {
                    JiraCreationFields(source: jira, destination: destination, form: jiraForm)
                    if let meta = jiraForm.fields,
                       (!text.notes.isEmpty && !meta.permits("description")) || (hasDue && !meta.permits("duedate")) {
                        Text("Dieses Projekt erlaubt die Notiz oder Fälligkeit nicht. Entferne den Wert oder wähle ein anderes Projekt.")
                            .foregroundStyle(.secondaryText)
                    }
                }

                if target == .reminders, !reminderLists.isEmpty {
                    FormChoiceRow(title: "Liste", selection: $listID, options: [nil] + reminderLists.map { Optional($0.id) }) { id in
                        reminderLists.first { $0.id == id }?.name ?? String(localized: "Standard")
                    }
                }

                Section {
                    if target != .jira || jiraForm.fields?.permits("duedate") == true || hasDue {
                        Toggle("Fällig", isOn: $hasDue.animation())
                    }
                    if canUseDueShortcuts { dueShortcuts }
                    if hasDue {
                        if !target.isRemote { Toggle("Uhrzeit", isOn: $hasTime) }
                        FormDateTimePicker(title: "Datum", selection: $dueDate, includesTime: hasTime && !target.isRemote)
                            .environment(\.calendar, model.calendar)
                            .environment(\.timeZone, model.calendar.timeZone)
                    }
                    if hasDue, let reminders { remindersRow(reminders) }
                    recurrenceRow
                    if target != .jira { PriorityPicker(priority: $priority, choices: TaskEditorModel.priorityChoices(for: target)) }
                } footer: {
                    if target == .reminders, recurrence != nil {
                        Text("Wird als Regel in Erinnerungen gespeichert und ist dort ebenfalls sichtbar.")
                            .foregroundStyle(.secondaryText)
                    } else if target == .local, recurrence != nil {
                        Text("Nur in Tagwerk. Beim Abhaken rückt die Aufgabe auf den nächsten Termin.")
                    }
                }
                .onChange(of: hasDue) { _, isOn in
                    // A repeating task needs a due date (plan §6, rule 3).
                    if !isOn { recurrence = nil }
                }
                if target == .github {
                    Section {
                        TextField(form: "Notiz", text: $text.notes, axis: .vertical).keyboardDoneButton()
                    }
                }
            }
            .disabled(isSaving || alreadyCreated)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Neue Aufgabe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !alreadyCreated {
                    ToolbarItem(placement: .cancellationAction) {
                        SheetToolbarButton(.cancel) { requestExit(.cancel) }
                            .disabled(isSaving)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if alreadyCreated {
                        SheetToolbarButton(.done) { dismiss() }
                    } else {
                        SheetToolbarButton(.add) { Task { await save() } }
                            .disabled(!canSave)
                    }
                }
                if onDiscard != nil, !alreadyCreated {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Verwerfen", role: .destructive) { requestExit(.discardShare) }
                            .disabled(isSaving)
                    }
                }
            }
            .task {
                reminderLists = await model.containers(for: .reminders)
                if listID == nil, let id = destination?.reminderListID(among: reminderLists) { listID = id }
            }
            .task {
                if reminders == nil {
                    reminders = NewTaskReminders(defaults: environment.settings.reminderDefaults, source: target, hasTime: hasTime && !target.isRemote)
                }
            }
            .onChange(of: hasTime) { _, _ in configureReminders() }
            .onChange(of: target) { _, newTarget in
                configureReminders(source: newTarget)
                // Keep the picker selection valid for the target's priority levels.
                if !TaskEditorModel.priorityChoices(for: newTarget).contains(priority) {
                    priority = newTarget == .reminders ? .p4 : nil
                }
                // A rule chosen before switching to a source that cannot repeat is not taken over (mockup RK3).
                if RecurrenceAvailability.forNewTask(newTarget) != .available { recurrence = nil }
            }
        }
        .interactiveDismissDisabled(dismissal != .immediate)
        .alert("Änderungen verwerfen?", isPresented: Binding(
            get: { pendingExit != nil }, set: { if !$0 { pendingExit = nil } }
        ), presenting: pendingExit) { action in
            Button("Verwerfen", role: .destructive) { exitSheet(action) }
            Button("Weiterbearbeiten", role: .cancel) {}
        } message: { action in
            if action == .discardShare {
                Text("Der geteilte Inhalt wird ebenfalls aus dem Eingang entfernt.")
            } else if onDiscard != nil {
                Text("Der geteilte Inhalt bleibt im Eingang.")
            }
        }
        .onAppear {
            if fromTaskList, creation == nil { creation = AppTelemetry.client.begin() }
        }
        .onDisappear {
            if !isSaving { creation?.finish(.taskCancelled) }
        }
    }

    private var dueShortcuts: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(WrappingRowLayout())
        return layout {
            dueShortcut("Heute", option: .today)
                .accessibilityIdentifier(AccessibilityID.Tasks.dueToday)
            dueShortcut("Morgen", option: .tomorrow)
                .accessibilityIdentifier(AccessibilityID.Tasks.dueTomorrow)
            dueShortcut("Nächster Montag", option: .nextMonday)
                .accessibilityIdentifier(AccessibilityID.Tasks.dueNextMonday)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fälligkeit festlegen")
    }

    private func dueShortcut(_ title: LocalizedStringResource, option: RescheduleOption) -> some View {
        Button {
            guard canUseDueShortcuts else { return }
            let calendar = model.calendar
            // Keep the picker's time when changing the day, even while the time switch is off.
            let current = DueDate(date: dueDate, includeTime: true, calendar: calendar)
            dueDate = rescheduled(current, option: option, now: model.now(), calendar: calendar).startDate(in: calendar)
            withAnimation { hasDue = true }
        } label: {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 44, maxWidth: typeSize.isAccessibilitySize ? .infinity : nil, minHeight: 44)
                .contentShape(Rectangle())
        }
        .secondaryFormAction()
    }

    private func requestExit(_ action: ExitAction) {
        switch dismissal {
        case .blocked: return
        case .confirm: pendingExit = action
        case .immediate: exitSheet(action)
        }
    }

    private func exitSheet(_ action: ExitAction) {
        guard !isSaving else { return }
        if action == .discardShare, !alreadyCreated { onDiscard?() }
        dismiss()
    }

    private func save() async {
        guard canSave else { return }
        if let problem = validateCreation?(text.title) {
            saveError = problem
            return
        }
        isSaving = true
        saveError = nil
        var draft = TaskDraft(
            title: text.title.trimmingCharacters(in: .whitespaces),
            notes: text.notes.isEmpty ? nil : text.notes,
            due: hasDue ? DueDate(date: dueDate, includeTime: hasTime && !target.isRemote, calendar: model.calendar) : nil,
            priority: priority,
            containerID: target == .reminders ? listID : target == .github ? repository : nil,
            subContainerIDs: target == .github ? selectedProjects.map(\.id) : [],
            recurrence: RecurrenceAvailability.draftRecurrence(
                recurrence, target: target,
                due: hasDue ? DueDate(date: dueDate, includeTime: false, calendar: model.calendar) : nil),
            assignees: target == .github ? AssigneeSelection.draftAssignees(selected: selectedAssignees, chosen: assigneesChosen) : nil,
            startStatus: target == .github && !projectIDs.isEmpty ? startStatus : nil
        )
        if target == .github { draft.labels = selectedLabels }
        if target == .jira { jiraForm.configure(&draft) }
        if usageSource == .projectOrSearch { AppTelemetry.client.record(.remoteCreate) }
        let destination = target
        let attempt = fromTaskList ? AppTelemetry.client.begin() : nil
        creation = nil
        let created = await model.create(draft, in: destination, onFailure: { error in
            guard destination == .jira else { return }
            if case JiraFailure.created = error { jiraCreated = true }
            if case JiraFailure.unknownWrite = error {
                jiraUnconfirmed = true
                jiraChecked = false
            }
        })
        guard let created else {
            attempt?.finish(jiraCreated ? .taskSaved : .taskFailed)
            isSaving = false
            saveError = model.lastError
            if jiraCreated { onCreated?() }
            if destination == .jira, jiraCreated || jiraUnconfirmed { await model.reload(only: [.jira]) }
            return
        }
        attempt?.finish(.taskSaved)
        onCreated?()
        let reminderSave = fromTaskList ? AppTelemetry.client.begin() : nil
        do {
            try reminders?.save(for: created, overrides: environment.reminderOverrides, reminderStore: environment.reminderStore)
            if reminders?.ownList != nil && created.due != nil {
                environment.notifications.scheduleSoon()
                environment.taskList.refreshReminderMarks()
            }
            isSaving = false
            dismiss()
        } catch {
            isSaving = false
            reminderSave?.finish(.taskReminderFailed)
            remindersError = TaskListModel.message(for: error)
        }
    }

    /// The reminders follow the source and the time of day of the new task.
    private func configureReminders(source: TaskSource? = nil) {
        let source = source ?? target
        reminders?.configure(source: source, hasTime: hasTime && !source.isRemote)
    }

    /// What the hint "kommt 07:00" needs. An own list for the Reminders app becomes alarms there, which quiet hours do not hold back.
    private func quietContext(_ reminders: NewTaskReminders) -> (anchor: Date, quietHours: QuietHours?)? {
        if target == .reminders, !reminders.list.isUsingDefault { return nil }
        let due = DueDate(date: dueDate, includeTime: hasTime && !target.isRemote, calendar: model.calendar)
        return (due.startDate(in: model.calendar), environment.settings.quietHours)
    }

    /// "Erinnerungen" in the section of the due date, shown once a due date is set: "Standard" until the user picks an own list.
    private func remindersRow(_ reminders: NewTaskReminders) -> some View {
        NavigationLink {
            // The same form also opens from notes, journal entries and shared content.
            ReminderSelectionPage(model: reminders.list, subject: .task,
                                  measuresUsage: usageSource != .excluded,
                                  calendar: model.calendar,
                                  footer: target == .reminders
                                      ? String(localized: "Eigene Erinnerungen werden in der Erinnerungen-App gespeichert. Ruhezeiten gelten dafür nicht.") : nil,
                                  quietContext: quietContext(reminders))
        } label: {
            LabeledContent("Erinnerungen") {
                Text(verbatim: reminders.list.rowSummary(subject: .task, calendar: model.calendar))
                    .foregroundStyle(.secondaryText)
            }
        }
        .accessibilityIdentifier(AccessibilityID.Tasks.newReminders)
    }
}

extension NewTaskSheet {
    /// "Wiederholen": the recurrence page for reminders and local tasks; GitHub issues show why not.
    @ViewBuilder private var recurrenceRow: some View {
        let dueDay = PlanDay(date: dueDate, calendar: model.calendar)
        switch RecurrenceAvailability.forNewTask(target) {
        case .available:
            NavigationLink {
                RecurrenceEditorView(
                    original: recurrence, start: dueDay, dueDay: hasDue ? dueDay : nil, calendar: model.calendar,
                    onChange: { newRecurrence in
                        recurrence = newRecurrence
                        if newRecurrence != nil, !hasDue { hasDue = true }
                    },
                    onMoveDue: { day in
                        let time = model.calendar.dateComponents([.hour, .minute], from: dueDate)
                        dueDate = model.calendar.date(byAdding: time, to: day.startDate(in: model.calendar)) ?? dueDate
                    }
                )
            } label: {
                let due = DueDate(year: dueDay.year, month: dueDay.month, day: dueDay.day)
                let summary = RecurrenceAvailability.draftRecurrence(recurrence, target: target, due: due)
                    .map { RecurrenceText.summary($0, calendar: model.calendar) } ?? String(localized: "Nie")
                recurrenceLabel(value: summary, available: true)
            }
        case .unavailable(let reason):
            recurrenceLabel(value: reason, available: false)
        }
    }

    private func recurrenceLabel(value: String, available: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "repeat")
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(available ? Color.accentColor : Color.secondaryText)
                .accessibilityHidden(true)
            AdaptiveValueRow {
                WrappingTextLabel(text: String(localized: "Wiederholen"),
                                  color: available ? .label : UIColor(Color.secondaryText))
            } value: {
                WrappingTextLabel(text: value, color: UIColor(Color.secondaryText), compact: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wiederholen")
        .accessibilityValue(value)
    }

    private func label(for source: TaskSource) -> String {
        switch source {
        case .local: String(localized: "Lokal")
        case .reminders: String(localized: "Erinnerung")
        case .github: targets.count > 3 ? "GitHub" : String(localized: "GitHub-Issue")
        case .jira: targets.count > 3 ? "Jira" : String(localized: "Jira-Vorgang")
        }
    }

    /// Stands for the signed-in user in the footer while nothing was chosen (the login may not be known yet).
    private static let defaultAssigneeMarker = "me"

    /// Says before saving who gets the issue; before that it says what the project choice means (no project, no shared stage).
    private var gitHubFooter: String {
        let assignment = assigneesChosen ? AssigneeSelection.footer(selected: selectedAssignees, me: gitHub?.login)
            : AssigneeSelection.footer(selected: [Self.defaultAssigneeMarker], me: Self.defaultAssigneeMarker)
        return ProjectSelection.footer(repositoryChosen: repository != nil, hasProject: !projectIDs.isEmpty,
                                       optionLists: selectedProjects.map(GitHubMapping.statusOptions(in:)), assignment: assignment)
    }

    /// Loads the assignable people of the chosen repository. Every repository change resets the choice to
    /// the signed-in user, also after an own choice, so an issue never goes to the people of another repository.
    private func loadAssignees() async {
        assignees = Set([gitHub?.login].compactMap { $0 })
        assigneesChosen = false
        guard let repository, let gitHub else {
            assigneeLoad = .idle
            return
        }
        assigneeLoad = .loading(repository: repository)
        let logins = await gitHub.assignableUsers(in: repository, maxAge: AppEnvironment.catalogMaxAge)
        assigneeLoad = assigneeLoad.adopting(logins, for: repository, selected: self.repository)
    }

    private func loadCatalog() async {
        // UI tests have no GitHub account: `-TagwerkUITestGitHubCatalog` stands in for the catalog.
        if gitHub == nil, let invented = UITestMode.githubCatalog {
            catalog = invented
            applyDestination()
            return
        }
        guard let gitHub else { return }
        isLoadingCatalog = true
        defer { isLoadingCatalog = false }
        catalog = await gitHub.catalog(maxAge: AppEnvironment.catalogMaxAge)
        if catalog == nil { gitHubError = String(localized: "Repositories konnten nicht geladen werden.") }
        applyDestination()
    }

    /// Fills the repository and the projects of the project the sheet was opened for, once and only while the user has not chosen a
    /// repository.
    private func applyDestination() {
        guard !destinationApplied, let catalog, let fields = destination?.issueFields(in: catalog) else { return }
        destinationApplied = true
        guard repository == nil else { return }
        skipPreselectFor = fields.repository
        projectIDs = fields.projectIDs
        projectsEdited = fields.protectsProjects
        repository = fields.repository
    }
}

/// Priority choice among the levels a source supports.
struct PriorityPicker: View {
    @Binding var priority: Priority?
    var choices: [Priority?] = [nil] + Priority.allCases.map { $0 }

    var body: some View {
        FormChoiceRow(title: "Priorität", selection: $priority, options: choices) { priority in
            priority?.label ?? String(localized: "Keine")
        }
    }
}
