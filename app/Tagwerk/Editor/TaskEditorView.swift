import GitHubKit
import SwiftUI
import TagwerkCore

/// Editor sheet with source-specific fields and the conflict banner.
struct TaskEditorView: View {
    @State private var model: TaskEditorModel
    let calendar: Calendar
    let containers: [TaskContainer]
    /// Receives the saved item and the people this save added (for the warning when GitHub dropped one).
    let onSaved: (TaskItem, [String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    /// The reminders of the task (plan P4); created when the editor appears.
    @State private var reminders: TaskReminderModel?

    private var measuresUsage = false

    /// Only reviewed general-purpose entry points may count edits, label actions and reminders.
    func measureTaskUsage(_ enabled: Bool) -> Self {
        var editor = self
        editor.measuresUsage = enabled
        return editor
    }

    let isReadOnly: Bool
    let onDelete: ((String) -> Void)?
    let planning: PlanningModel?
    let onShowDay: ((PlanDay) -> Void)?
    @State private var plannedEdit: PlannedEdit?
    @State private var blockRemovalID: UUID?
    /// A rating of the cognitive load chosen in the row "Anspruch"; written with "Sichern" and dropped with "Abbrechen".
    @State private var pendingLoad: PendingTaskLoad?
    @State private var planningApplied = false
    /// The draft of "Warte auf" (nil while the task cannot wait) and whether the mark is on; both are written only after the save.
    @State private var waitingEntry: WaitingSheetModel?
    @State private var waitingOn = false
    @State private var waitingReadFailed = false
    @State private var savingWaiting = false
    @State private var waitingFailure: WaitingStore.Failure?
    @State private var cachedSuggestedMinutes: Int
    @State private var isRecurringItem: Bool
    @State private var saveQuestion: TaskEditorModel.SaveQuestion?
    @State private var pendingExit: EditorExit?
    @State private var labelText = ""
    @State private var confirmsDelete = false
    /// Source of the assignable people; `nil` for tasks that are no GitHub issues.
    private let gitHub: GitHubTaskProvider?
    private let directory: (any InboxDirectory)?
    @State private var peopleRequest = 0
    private let jira: JiraTaskProvider?
    @State private var assignable: [String]?
    @State private var assigneeLoad: AssigneeLoad = .idle

    init(item: TaskItem, provider: any TaskProvider, calendar: Calendar, containers: [TaskContainer],
         addComment: TaskEditorModel.CommentAction? = nil, isReadOnly: Bool = false,
         inboxIntent: InboxEdit.Intent = .details,
         onDelete: ((String) -> Void)? = nil, planning: PlanningModel? = nil,
         onShowDay: ((PlanDay) -> Void)? = nil, onSaved: @escaping (TaskItem, [String]) -> Void) {
        let gitHub = provider as? GitHubTaskProvider
        self.gitHub = gitHub
        self.directory = provider as? any InboxDirectory
        if case .people = inboxIntent { _peopleRequest = State(initialValue: 1) }
        let jira = provider as? JiraTaskProvider
        self.jira = jira
        self.onDelete = item.id.source.isRemote ? nil : onDelete
        self.planning = planning
        _plannedEdit = State(initialValue: planning?.plannedEdit(for: item))
        _cachedSuggestedMinutes = State(initialValue: planning?.suggestedBlockMinutes(for: item) ?? 30)
        _isRecurringItem = State(initialValue: planning.map { $0.recurringItem(for: item, on: $0.today) != nil } ?? false)
        self.onShowDay = onShowDay
        _model = State(initialValue: TaskEditorModel(item: item, provider: provider,
            addComment: addComment ?? (jira == nil ? nil : AppTaskEditorSheet.commentAction(for: provider)),
            viewerLogin: (provider as? any InboxDirectory)?.login ?? jira?.account.accountID, inboxIntent: inboxIntent))
        self.calendar = calendar
        self.containers = containers
        self.isReadOnly = isReadOnly || (item.id.source.isRemote && provider.offlineSince != nil)
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            Form {
                if model.conflict != nil {
                    ConflictBanner(
                        sourceName: sourceName,
                        changes: model.conflictChanges,
                        onReload: {
                            endBlockRemoval()
                            Task {
                                await model.reloadFromSource()
                                AccessibilityNotification.Announcement(String(localized: "Stand von \(sourceName) geladen")).post()
                            }
                        },
                        onSaveAnyway: { requestExit(.saveAnyway) },
                        hasUnsentComment: model.hasUnsentComment,
                        canSave: canSave
                    )
                    .disabled(isWriting)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                if isReadOnly {
                    if jira != nil {
                        Label("Jira ist offline. Planung und Erinnerungen kannst du auf diesem Gerät ändern.", systemImage: "wifi.slash")
                            .foregroundStyle(.secondaryText)
                    } else {
                        Label("Offline: Änderungen sind gerade nicht möglich.", systemImage: "wifi.slash")
                            .foregroundStyle(.secondaryText)
                    }
                }
                if let message = model.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.redText)
                }

                Section {
                    TextField(form: "Titel", text: $model.draft.title, axis: .vertical)
                        .keyboardDoneButton()
                        .accessibilityIdentifier(AccessibilityID.Tasks.editorTitle)
                        .disabled(jira != nil && (!model.isVisible(.title) || isReadOnly))
                    if let jira {
                        JiraEditorFields(source: jira, model: model, calendar: calendar).disabled(isReadOnly)
                    }
                    if model.original.id.source == .github {
                        LabeledContent("Repo") {
                            Text(verbatim: model.original.container.name).foregroundStyle(.secondaryText)
                        }
                        assigneeRow
                    }
                    if let gitHub, model.original.id.source == .github {
                        GitHubLabelPicker(source: gitHub, repository: model.original.container.id,
                                          selection: model.draft.labels ?? [], creating: false,
                                          readOnly: isReadOnly || !model.isVisible(.labels),
                                          measuresUsage: measuresUsage,
                                          toggle: { try await model.toggleLabel($0, selected: $1, session: $2) },
                                          deleted: { try await model.reloadDeletedLabel($0) })
                    } else if model.isVisible(.labels) {
                        Group {
                            if jira != nil { JiraLabelsRow(text: $labelText) }
                            else { TextField(form: "Labels (kommagetrennt)", text: $labelText).textInputAutocapitalization(.never) }
                        }
                        .disabled(isReadOnly && jira != nil)
                        .onChange(of: labelText) { _, text in
                            guard !isReadOnly || jira == nil else { return }
                            if jira != nil && text == (model.original.labels ?? []).joined(separator: ", ") {
                                model.draft.labels = model.original.labels
                                return
                            }
                            model.draft.labels = text.split(separator: ",")
                                .map { $0.trimmingCharacters(in: .whitespaces) }
                                .filter { !$0.isEmpty }
                        }
                    }
                    if model.isVisible(.container), !containers.isEmpty {
                        FormChoiceRow(title: "Liste", selection: containerID, options: containers.map(\.id)) { id in
                            containers.first { $0.id == id }?.name ?? model.draft.container.name
                        }
                    }
                } header: {
                    if let issueTitle {
                        Text(issueTitle).foregroundStyle(.secondaryText)
                    }
                }

                if model.original.id.source == .github {
                    gitHubIssueState
                    statusSection.disabled(isReadOnly || isWriting)
                }

                Section {
                    if model.original.id.source == .github, model.original.subContainers.count > 1 {
                        Picker("Ändern in", selection: projectTarget) {
                            Text("Alle Projekte").tag(String?.none)
                            ForEach(model.original.subContainers, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                    if model.isVisible(.due) { dueFields.disabled(isReadOnly && jira != nil) }
                    if offersReminders { remindersRow }
                    if model.showsRecurrenceRow { recurrenceRow }
                    if model.removesRecurrenceWithDue {
                        Text("Ohne Fälligkeit entfällt die Wiederholung.")
                            .font(.caption).foregroundStyle(.secondaryText)
                    }
                    if jira == nil, model.isVisible(.priority) { PriorityPicker(priority: $model.draft.priority, choices: model.priorityChoices) }
                    if isRecurring {
                        // One effort for a recurring reminder: the value of this day (design §13.15 R1).
                        EstimateField(minutes: recurringMinutes)
                        Text(recurringEffortHint)
                            .font(.caption).foregroundStyle(.secondaryText)
                    } else if model.isVisible(.estimate) {
                        EstimateField(minutes: $model.draft.estimateMinutes).disabled(isReadOnly && jira != nil)
                    }
                }

                // The rating is kept on this device for every source, so it is offered also while the source is read-only.
                Section {
                    TaskLoadRow(rated: ratedLoad, listName: model.draft.container.name) { pendingLoad = PendingTaskLoad(choice: $0) }
                } footer: {
                    WrappingTextLabel(text: TaskLoadText.footer(for: ratedLoad), style: .footnote,
                                      color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
                }

                if let jira { JiraWorkflowSection(source: jira, model: model).disabled(isReadOnly) }
                else if model.original.id.source != .github { statusSection }

                if model.isVisible(.notes) {
                    Section {
                        TextField(form: "Notiz", text: notes, axis: .vertical).lineLimit(3...10).keyboardDoneButton()
                            .disabled(isReadOnly && jira != nil)
                    } header: {
                        WrappingTextLabel(text: model.original.id.source == .github
                            ? String(localized: "Beschreibung (Markdown)") : String(localized: "Notiz"), style: .headline)
                    }
                }

                if jira == nil && model.original.id.source != .github {
                    Section {
                        Toggle("Erledigt", isOn: $model.draft.isCompleted)
                    }
                }

                if let waitingEntry {
                    WaitingEditorSection(entry: waitingEntry, isOn: $waitingOn)
                } else if waitingReadFailed {
                    Section {
                        Label(WaitingStore.Failure.read.message, systemImage: "exclamationmark.triangle")
                        Button("Erneut versuchen") { prepareWaiting() }
                    }
                }

                if waitingRests {
                    Section {
                        Text("Wartet. Einplanen nach „Zurück in den Ablauf“.").font(.footnote).foregroundStyle(.secondaryText)
                    }
                } else if let planning, plannedEdit != nil {
                    PlannedSection(edit: plannedBinding, removalID: $blockRemovalID, calendar: calendar, today: planning.today,
                                   now: planning.now(), onShowDay: showDayAction,
                                   suggestedMinutes: cachedSuggestedMinutes,
                                   suggestedStart: { day in
                                       suggestedBlockStart(on: day, hours: planning.workHours(on: day),
                                                           minutes: cachedSuggestedMinutes,
                                                           now: planning.now(), calendar: calendar)
                                   })
                }

                if (model.canComment && !isReadOnly) || model.hasUnsentComment {
                    commentSection
                }

                if model.original.id.source == .github {
                    if let link = TaskIssueLink(model.original) {
                        Section { TaskIssueLinkButtons(link: link) }
                    }
                } else if let url = model.original.url {
                    Section {
                        if jira != nil { Link("In Jira öffnen", destination: url) }
                        else { Link("Auf GitHub öffnen", destination: url) }
                    }
                }

                if onDelete != nil, !isReadOnly {
                    Section {
                        Button(TaskListView.deleteTitle(for: model.original), role: .destructive) { confirmsDelete = true }
                            .disabled(isWriting)
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .animation(.default, value: model.conflict == nil)
            .onDisappear {
                // After the user's own comment, the list needs the new version however the sheet closes.
                if let refreshed = model.refreshed { onSaved(refreshed, []) }
                // The task was written although its reminders were not: the list must know the new version.
                if model.reminderFailureAfterSave, let saved = model.saved {
                    onSaved(saved, model.requestedAssignees)
                    applyPendingLoad()
                    // Closing after a reminder failure must not commit a workday change or delete its blocks.
                    if plannedEdit?.hasWorkdayChange == false { applyPendingPlanning() }
                }
            }
            .onChange(of: planning?.days) { _, _ in refreshPlanningState() }
            .task { await loadAssignable() }
            .task { if !isReadOnly { await model.prepareJira() } }
            .task { prepareReminders() }
            .task { prepareWaiting() }
            .onChange(of: model.draft.due) { _, due in
                reminders?.dueChanged(to: due)
                waitingEntry?.updateEditorDue(due)
            }
            .confirmationDialog(TaskListView.deleteQuestion(for: model.original), isPresented: $confirmsDelete,
                                titleVisibility: .visible) {
                Button(model.hasUnsentComment ? String(localized: "Issue schließen und Kommentar verwerfen")
                       : TaskListView.deleteTitle(for: model.original), role: .destructive) {
                    onDelete?(model.original.version)
                    dismiss()
                }
            }
            .onAppear { labelText = (model.draft.labels ?? []).joined(separator: ", ") }
            .onChange(of: model.original.version) { _, _ in
                labelText = (model.draft.labels ?? []).joined(separator: ", ")
                refreshPlanningState()
            }
            .navigationTitle("Aufgabe")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            // One dialog for everything asked before saving (effort reach and blocks off the series).
            .confirmationDialog(saveQuestionTitle, isPresented: askingSaveQuestion, titleVisibility: .visible,
                                presenting: saveQuestion) { question in
                switch question {
                case .effortReach:
                    Button("Nur am \(todayText)") {
                        plannedEdit?.recurringForAll = false
                        reminders?.reach = .onlyThis
                        requestExit(.save)
                    }
                    Button("Für alle ab \(todayText)") {
                        plannedEdit?.recurringForAll = true
                        reminders?.reach = .allFollowing
                        requestExit(.save)
                    }
                case .keepBlocks(let blocks):
                    if blocks.count == 1 {
                        Button("Sichern, Block behalten") { requestExit(.save) }
                    } else {
                        Button("Sichern, Blöcke behalten") { requestExit(.save) }
                    }
                case .handOver:
                    Button(model.hasUnsentComment ? String(localized: "Abgeben und Kommentar verwerfen")
                           : String(localized: "Abgeben"), role: .destructive) {
                        performExit(.save, discardingComment: model.hasUnsentComment)
                    }
                case .remindersReach:
                    Button(ReminderReachText.onlyThis(reachDay, calendar: calendar)) {
                        reminders?.reach = .onlyThis
                        requestExit(.save)
                    }
                    Button(ReminderReachText.fromThis(reachDay, calendar: calendar)) {
                        reminders?.reach = .allFollowing
                        requestExit(.save)
                    }
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { question in
                switch question {
                case .effortReach(let blocks):
                    Text(String(localized: "Diese Aufgabe wiederholt sich. Titel, Fälligkeit und Priorität gelten für alle Tage.")
                         + (blocks.isEmpty ? "" : " " + blocksNotice(blocks)))
                case .keepBlocks(let blocks):
                    Text(blocksNotice(blocks))
                case .handOver(let futureBlocks):
                    Text(TaskEditorModel.handOverMessage(number: model.original.issueNumber, futureBlocks: futureBlocks,
                                                         leavesUnassigned: (model.draft.assignees ?? []).isEmpty))
                case .remindersReach:
                    Text("Diese Aufgabe wiederholt sich. Die Erinnerungen gelten nur für diese Fälligkeit oder für alle folgenden.")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { requestExit(.close) }
                        .disabled(isWriting)
                }
                if model.original.id.source == .github {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            GitHubInboxMenu(issue: model.draft, readOnly: isReadOnly || isWriting, edit: { request in
                                if case .people = request.intent { peopleRequest += 1 }
                                else { model.applyGitHubIntent(request.intent) }
                            }, viewer: model.viewerLogin, showsOpen: false)
                        } label: {
                            Label("GitHub", systemImage: "ellipsis.circle")
                        }
                        .accessibilityIdentifier("github.issue.actions")
                    }
                }
                // Starting the timer closes the editor, so it is offered only while nothing would be lost.
                ToolbarItem(placement: .secondaryAction) {
                    if !model.original.isCompleted && !model.hasChanges && !model.hasUnsentComment && !isWriting {
                        FocusStartButton(task: model.original)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.save) {
                        // The reach question only comes when the effort of a recurring reminder changed (R1);
                        // a changed rule that leaves planned blocks off the series names them in the same step.
                        let effortChanged = isRecurring && plannedEdit.map { $0.recurringMinutes != $0.originalRecurringMinutes } == true
                        let offSeries = model.changedRecurrence.map { recurrence in
                            planning?.blocksOffSeries(for: model.original, recurrence: recurrence) ?? []
                        } ?? []
                        // Removing myself is asked first, with the number of time blocks that will be deleted.
                        let handOverBlocks = model.handsOver ? (planning?.futureBlockCount(for: model.original.id) ?? 0) : nil
                        if let question = TaskEditorModel.saveQuestion(effortChanged: effortChanged, blocksOffSeries: offSeries,
                                                                       handOverFutureBlocks: handOverBlocks,
                                                                       remindersReach: model.asksReminderReach) {
                            saveQuestion = question
                        } else {
                            requestExit(.save)
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
        .disabled(savingWaiting || waitingFailure != nil)
        .safeAreaInset(edge: .top) {
            if let waitingFailure {
                VStack(alignment: .leading, spacing: 12) {
                    Label(waitingFailure.message, systemImage: "exclamationmark.triangle")
                    Text("Die Aufgabe ist gesichert. Änderungen am Wartevermerk und an der Planung sind noch offen.")
                    Button("Erneut versuchen") { Task { await finishWaiting() } }
                    Button("Verwerfen und schließen", role: .destructive) { dismiss() }
                }
                .disabled(savingWaiting)
                .padding()
                .background(.regularMaterial)
            }
        }
        .interactiveDismissDisabled(model.hasUnsentComment || isWriting || waitingFailure != nil)
        .alert("Ungesendeten Kommentar verwerfen?", isPresented: askingAboutComment, presenting: pendingExit) { exit in
            Button(exit.discardTitle, role: .destructive) { performExit(exit, discardingComment: true) }
            Button("Weiter bearbeiten", role: .cancel) {}
        } message: { exit in
            switch exit {
            case .save, .saveAnyway:
                Text("Nur die Änderungen an der Aufgabe werden gesichert.")
            case .close, .showDay:
                Text("Auch ungesicherte Änderungen an der Aufgabe gehen verloren.")
            }
        }
        .undoCapsuleHost(.sheet)
        .onDisappear { endBlockRemoval() }
        .modifier(UITestAppearance())
    }

    private var isWriting: Bool { model.isSaving || model.isPostingComment || savingWaiting }

    private var showDayAction: ((PlanDay) -> Void)? {
        guard onShowDay != nil, !isWriting else { return nil }
        return { day in requestExit(.showDay(day)) }
    }

    private var canSave: Bool {
        !(isReadOnly && (jira == nil || model.hasChanges)) && !isWriting && !waitingReadFailed && model.jiraInputsComplete &&
            !model.draft.title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private enum EditorExit {
        case save, saveAnyway, close, showDay(PlanDay)

        var discardTitle: String {
            switch self {
            case .save, .saveAnyway: String(localized: "Kommentar verwerfen und sichern")
            case .close: String(localized: "Verwerfen und schließen")
            case .showDay: String(localized: "Verwerfen und Tag öffnen")
            }
        }
    }

    private var askingAboutComment: Binding<Bool> {
        Binding(get: { pendingExit != nil }, set: { if !$0 { pendingExit = nil } })
    }

    private func requestExit(_ exit: EditorExit) {
        guard !isWriting else { return }
        if model.hasUnsentComment {
            pendingExit = exit
        } else {
            performExit(exit, discardingComment: false)
        }
    }

    private func performExit(_ exit: EditorExit, discardingComment: Bool) {
        guard !isWriting else { return }
        switch exit {
        case .save:
            guard canSave else { return }
            if measuresUsage { AppTelemetry.client.record(.tasksEdit) }
            Task { await finish(model.save(discardingComment: discardingComment)) }
        case .saveAnyway:
            guard canSave else { return }
            if measuresUsage { AppTelemetry.client.record(.tasksEdit) }
            Task { await finish(model.saveAnyway(discardingComment: discardingComment)) }
        case .close:
            dismiss()
        case .showDay(let day):
            dismiss()
            onShowDay?(day)
        }
    }

    private func endBlockRemoval() {
        guard let id = blockRemovalID else { return }
        environment.undo.dismiss(id)
        blockRemovalID = nil
    }

    @ViewBuilder private var dueFields: some View {
        Toggle("Fällig", isOn: hasDue.animation())
        if let due = model.draft.due {
            if model.supportsDueTime { Toggle("Uhrzeit", isOn: hasTime) }
            FormDateTimePicker(title: "Datum", selection: dueDate, includesTime: due.hasTime)
                .environment(\.calendar, calendar)
                .environment(\.timeZone, calendar.timeZone)
        }
    }

    // MARK: Reminders (plan P4)

    private var offersReminders: Bool {
        model.isVisible(.due) || (jira != nil && model.original.due != nil)
    }

    private func prepareReminders() {
        guard reminders == nil, offersReminders else { return }
        let created = TaskReminderModel(item: model.original, overrides: environment.reminderOverrides,
                                        reminderStore: environment.reminderStore, defaults: environment.settings.reminderDefaults)
        created.dueChanged(to: model.draft.due)
        reminders = created
        model.reminders = created
    }

    /// One row under "Fällig" with the short form of the reminders; the list opens as a page of the navigation stack, so no
    /// sheet hangs on a row. Without a due date the row is grey, because the reminders count from it.
    @ViewBuilder private var remindersRow: some View {
        if let reminders {
            if model.draft.due == nil {
                LabeledContent("Erinnerungen", value: String(localized: "Braucht eine Fälligkeit"))
                    .foregroundStyle(.secondaryText)
                    .accessibilityElement(children: .combine)
            } else {
                NavigationLink {
                    ReminderSelectionPage(model: reminders.list, subject: .task, measuresUsage: measuresUsage, calendar: calendar,
                                          footer: remindersFooter(reminders), quietContext: quietContext(reminders))
                } label: {
                    LabeledContent("Erinnerungen") {
                        Text(verbatim: reminders.list.rowSummary(subject: .task, calendar: calendar))
                            .foregroundStyle(.secondaryText)
                    }
                }
            }
        }
    }

    /// What the hint "kommt 07:00" needs. An own list of a task from the Reminders app becomes alarms there, which quiet hours
    /// do not hold back.
    private func quietContext(_ reminders: TaskReminderModel) -> (anchor: Date, quietHours: QuietHours?)? {
        guard let due = model.draft.due else { return nil }
        if model.original.id.source == .reminders, !reminders.list.isUsingDefault { return nil }
        return (due.startDate(in: calendar), environment.settings.quietHours)
    }

    private func remindersFooter(_ reminders: TaskReminderModel) -> String? {
        guard model.original.id.source == .reminders else { return nil }
        let base = String(localized: "Eigene Erinnerungen werden in der Erinnerungen-App gespeichert. Ruhezeiten gelten dafür nicht.")
        return reminders.appliesToAllRepetitions(recurring: model.draft.recurrence != nil)
            ? base + " " + String(localized: "Gilt für alle Wiederholungen.") : base
    }

    private var sourceName: String {
        switch model.original.id.source {
        case .github: "GitHub"
        case .jira: "Jira"
        case .reminders: String(localized: "Erinnerungen")
        case .local: String(localized: "diesem Gerät")
        }
    }

    private var commentSection: some View {
        Section {
            Text(verbatim: [model.original.container.name, issueTitle].compactMap { $0 }.joined(separator: " · "))
                .font(.headline)
            TextField(form: "Kommentar schreiben", text: $model.comment, axis: .vertical)
                .lineLimit(2...6).keyboardDoneButton().disabled(isWriting)
                .accessibilityIdentifier(AccessibilityID.Tasks.editorComment)
            if isReadOnly || !model.canComment {
                WrappingTextLabel.footnote("Senden ist gerade nicht möglich. Du kannst deinen Kommentar kopieren.")
            } else {
                WrappingTextLabel.footnote("Erst beim Senden wird dein Kommentar veröffentlicht. „Sichern“ gilt nur für die Aufgabe.")
            }
            if let error = model.commentError {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.redText)
            } else if model.commentSent {
                Label("Kommentar gesendet", systemImage: "checkmark.circle").foregroundStyle(.greenText)
            }
            Button { Task { await model.postComment() } } label: {
                if model.isPostingComment { ProgressView() }
                else if jira != nil { Text("Jetzt in Jira senden") }
                else if model.commentError != nil { Text("Erneut auf GitHub senden") }
                else { Text("Jetzt auf GitHub senden") }
            }
            .disabled(isReadOnly || isWriting || !model.canComment || !model.hasUnsentComment)
        } header: {
            Text("Kommentar").foregroundStyle(.secondaryText)
        }
    }

    private var issueTitle: String? {
        if let key = model.original.jiraKey { return "Jira · \(key)" }
        if model.original.id.source == .github, let number = model.original.url?.lastPathComponent, Int(number) != nil {
            return String(localized: "Issue #\(number)")
        }
        return nil
    }

    private func finish(_ success: Bool) async {
        guard success else { return }
        if reminders?.hasChanges == true {
            environment.notifications.scheduleSoon()
            environment.taskList.refreshReminderMarks()
        }
        if let saved = model.saved { onSaved(saved, model.requestedAssignees) }
        applyPendingLoad()
        await finishWaiting()
    }

    /// The mark is on and puts the task to rest: the plan has nothing to say until the task comes back.
    private var waitingRests: Bool {
        guard let waitingEntry, waitingOn, !model.draft.isCompleted else { return false }
        return waitingEntry.rests(withDue: model.draft.due)
    }

    private func prepareWaiting() {
        guard waitingEntry == nil, environment.waiting.canWait(model.original) else { return }
        let existing: WaitingMarkValue?
        do {
            existing = try environment.waitingStore.readMark(for: model.original.id)
            waitingReadFailed = false
        } catch {
            waitingReadFailed = true
            return
        }
        waitingEntry = environment.waiting.makeSheetModel(
            for: WaitingModel.SheetRequest(tasks: [model.original], skippedRecurring: 0, existing: existing))
        waitingEntry?.updateEditorDue(model.draft.due)
        waitingOn = existing != nil || waitingEntry?.isGitHubFollowUp == true
    }

    /// The provider already accepted the task. Retry only the local mark and keep the draft until it commits.
    private func finishWaiting() async {
        guard !savingWaiting else { return }
        savingWaiting = true
        defer { savingWaiting = false }
        if let waitingEntry {
            waitingFailure = await environment.waiting.applyEditorResult(
                waitingEntry, isOn: waitingOn, task: model.saved ?? model.original, isListed: model.savedIsListed)
            guard waitingFailure == nil else { return }
        }
        applyPendingPlanning()
        dismiss()
    }

    /// The rating that counts for the task now, with the change that waits for "Sichern".
    private var ratedLoad: RatedLoad? {
        environment.settings.dayPlannerSettings.rating(
            inContainer: model.draft.container.id,
            stored: environment.taskLoads.stored(for: model.original.id, applying: pendingLoad))
    }

    private func applyPendingLoad() {
        guard let pendingLoad else { return }
        environment.taskLoads.apply(pendingLoad, to: model.original.id)
        self.pendingLoad = nil
    }

    private func applyPendingPlanning() {
        // A handed-over issue leaves the plan; its planning edits must not create a day or block again. A resting task has none.
        guard !planningApplied, !waitingRests, model.savedIsListed, let planning, let plannedEdit,
              plannedEdit != planning.plannedEdit(for: model.original) else { return }
        planningApplied = true
        let task = model.saved ?? model.original
        Task { await planning.applyPlanning(plannedEdit, for: task) }
    }

    private func refreshPlanningState() {
        guard let planning else { return }
        cachedSuggestedMinutes = planning.suggestedBlockMinutes(for: model.original)
        isRecurringItem = planning.recurringItem(for: model.original, on: planning.today) != nil
    }

    private var isRecurring: Bool { isRecurringItem }

    private var recurringMinutes: Binding<Int?> {
        Binding(get: { plannedEdit?.recurringMinutes }, set: { plannedEdit?.recurringMinutes = $0 })
    }

    private var recurringEffortHint: String {
        if let previous = plannedEdit?.originalRecurringMinutes, previous > 0 {
            return String(localized: "Aufwand je Tag der Serie. Bisher \(CapacityText.duration(previous)).")
        }
        return String(localized: "Aufwand je Tag der Serie.")
    }

    private var todayText: String {
        guard let planning else { return String(localized: "heute") }
        return planning.today.startDate(in: calendar).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// The due date the reminder question names: the reminders of a repeating task count from it.
    private var reachDay: PlanDay {
        model.draft.due.map(PlanDay.init) ?? PlanDay(date: .now, calendar: calendar)
    }

    private var askingSaveQuestion: Binding<Bool> {
        Binding(get: { saveQuestion != nil }, set: { if !$0 { saveQuestion = nil } })
    }

    private var saveQuestionTitle: String {
        switch saveQuestion {
        case .keepBlocks: String(localized: "Wiederholung geändert")
        case .remindersReach: ReminderReachText.title(.task)
        case .handOver: String(localized: "Du bist danach nicht mehr zugewiesen.")
        case .effortReach, nil: effortQuestion
        }
    }

    /// "Gilt ab …. Geplante Blöcke … bleiben im Kalender: …" (decision 2026-11-18: blocks stay).
    private func blocksNotice(_ blocks: [CalendarEvent]) -> String {
        let start = model.changedRecurrence?.start ?? model.draft.due.map(PlanDay.init) ?? PlanDay(date: .now, calendar: calendar)
        return String(localized: "Gilt ab \(longDay(start)). Geplante Blöcke an Tagen ohne Termin der Serie bleiben im Kalender: \(BlockListText.text(blocks, calendar: calendar))")
    }

    private func longDay(_ day: PlanDay) -> String {
        day.startDate(in: calendar).formatted(
            Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.wide))
    }

    private var gitHubIssueState: some View {
        Section {
            Picker("Issue-Status", selection: Binding(
                get: { model.draft.isCompleted ? (model.draft.gitHubCloseReason ?? .completed) : nil },
                set: { (reason: GitHubCloseReason?) in
                    model.draft.gitHubCloseReason = reason
                    model.draft.isCompleted = reason != nil
                }
            )) {
                if model.original.isCompleted {
                    Text("Wieder öffnen").tag(GitHubCloseReason?.none)
                } else {
                    Text("Offen").tag(GitHubCloseReason?.none)
                }
                if model.original.isCompleted {
                    Text(closedTitle).tag(Optional(model.original.gitHubCloseReason ?? .completed))
                } else {
                    Text("Als erledigt schließen").tag(Optional(GitHubCloseReason.completed))
                    Text("Als nicht geplant schließen").tag(Optional(GitHubCloseReason.notPlanned))
                }
            }
            .accessibilityIdentifier("github.issue.state")
        } footer: {
            if model.draft.isCompleted != model.original.isCompleted {
                if model.draft.isCompleted {
                    if model.original.statuses.contains(where: { $0.isWritable && $0.options.contains(where: GitHubMapping.isDone) }),
                       model.draft.statuses == model.original.statuses {
                        Text("Beim Sichern wird das Issue auf GitHub geschlossen und in beschreibbaren Projekten auf „Done“ gesetzt.")
                    } else {
                        Text("Beim Sichern wird das Issue auf GitHub geschlossen.")
                    }
                } else {
                    Text("Beim Sichern wird das Issue auf GitHub wieder geöffnet.")
                }
            } else if model.original.isCompleted && model.draft.statuses.contains(where: { row in
                row.isWritable && !GitHubMapping.isDone(row.current) && model.original.statuses.contains {
                    $0.subContainerID == row.subContainerID && $0.current != row.current
                }
            }) {
                Text("Beim Sichern wird das Issue auf GitHub wieder geöffnet.")
            } else if !model.original.isCompleted && model.draft.statuses != model.original.statuses &&
                        model.draft.statuses.filter(\.isWritable).allSatisfy({ GitHubMapping.isDone($0.current) }) {
                Text("Beim Sichern wird das Issue auf GitHub geschlossen.")
            }
        }
        .disabled(isReadOnly || isWriting || !model.original.canToggleCompletion)
    }

    private var closedTitle: LocalizedStringKey {
        switch model.original.gitHubCloseReason {
        case .completed: "Erledigt"
        case .notPlanned: "Nicht geplant"
        case nil: "Geschlossen"
        }
    }

    // MARK: Assignees

    /// "Zugewiesen" for every issue: a menu of the assignable and the assigned people; a fixed value offline.
    @ViewBuilder private var assigneeRow: some View {
        let candidates = model.assigneeCandidates(assignable: assignable)
        if isReadOnly || !model.isVisible(.assignees) {
            LabeledContent("Zugewiesen") {
                Text(verbatim: AssigneeSelection.value(selected: model.draft.assignees ?? [], me: model.viewerLogin))
                    .foregroundStyle(.secondaryText)
            }
        } else {
            AssigneeSelectionRow(candidates: candidates, me: model.viewerLogin, load: assigneeLoad,
                                 selection: Binding(get: { Set(model.draft.assignees ?? []) },
                                                    set: { model.setAssignees($0, candidates: candidates) }),
                                 openOnLoad: peopleRequest > 0)
                .id(peopleRequest)
        }
    }

    /// Loads the assignable people of the issue's repository when the editor opens. Until then and after
    /// a failed load the menu offers only the assigned people (removing works, adding does not).
    private func loadAssignable() async {
        guard let directory, model.original.id.source == .github, model.isVisible(.assignees), !isReadOnly else { return }
        let repository = model.original.container.id
        assigneeLoad = .loading(repository: repository)
        assignable = await directory.assignableUsers(in: repository, maxAge: AppEnvironment.catalogMaxAge)
        assigneeLoad = assigneeLoad.adopting(assignable, for: repository, selected: repository)
    }

    // MARK: Recurrence

    private var draftDueDay: PlanDay? { model.draft.due.map(PlanDay.init) }

    private var recurrenceRow: some View {
        let today = PlanDay(date: .now, calendar: calendar)
        return NavigationLink {
            RecurrenceEditorView(
                original: model.draft.recurrence, previous: model.original.recurrence, start: draftDueDay ?? today,
                dueDay: draftDueDay, calendar: calendar,
                blocksOffSeries: planning.map { planning in
                    { recurrence in planning.blocksOffSeries(for: model.original, recurrence: recurrence) }
                },
                onChange: { model.setRecurrence($0, fallbackDue: draftDueDay ?? today) },
                onMoveDue: moveDue
            )
        } label: {
            LabeledContent {
                Text(model.draft.recurrence.map { RecurrenceText.summary($0, calendar: calendar) } ?? String(localized: "Nie"))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            } label: {
                Label {
                    WrappingTextLabel(text: String(localized: "Wiederholen")).fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "repeat") }
            }
        }
    }

    /// Takes the suggested day as due date and keeps the time.
    private func moveDue(_ day: PlanDay) {
        var due = model.draft.due ?? DueDate(year: day.year, month: day.month, day: day.day)
        due.year = day.year
        due.month = day.month
        due.day = day.day
        model.draft.due = due
        model.draft.recurrence?.start = day
    }

    private var effortQuestion: String {
        let old = plannedEdit?.originalRecurringMinutes.map(CapacityText.duration) ?? String(localized: "kein Aufwand")
        let new = plannedEdit?.recurringMinutes.map(CapacityText.duration) ?? String(localized: "kein Aufwand")
        return String(localized: "Aufwand geändert: \(old) → \(new)")
    }

    private var plannedBinding: Binding<PlannedEdit> {
        Binding(get: { plannedEdit ?? PlannedEdit(day: nil, blocks: [], originalDay: nil, originalRecurringMinutes: nil) },
                set: { plannedEdit = $0 })
    }

    // MARK: Bindings for optional fields

    private var hasDue: Binding<Bool> {
        Binding(
            get: { model.draft.due != nil },
            set: { model.setHasDue($0, today: PlanDay(date: .now, calendar: calendar)) }
        )
    }

    private var hasTime: Binding<Bool> {
        Binding(
            get: { model.draft.due?.hasTime ?? false },
            set: { on in
                guard var due = model.draft.due else { return }
                due.hour = on ? 9 : nil
                due.minute = on ? 0 : nil
                model.draft.due = due
            }
        )
    }

    private var dueDate: Binding<Date> {
        Binding(
            get: { model.draft.due?.startDate(in: calendar) ?? .now },
            set: { date in
                let includeTime = model.draft.due?.hasTime ?? false
                model.draft.due = DueDate(date: date, includeTime: includeTime, calendar: calendar)
                // The series starts at the due date (shown in the summary, e.g. "Jedes Jahr am …").
                model.draft.recurrence?.start = PlanDay(date: date, calendar: calendar)
            }
        )
    }

    private var notes: Binding<String> {
        Binding(
            get: { model.draft.notes ?? "" },
            set: { model.draft.notes = $0.isEmpty ? nil : $0 }
        )
    }

    /// One picker per Project (issue #154); only for issues whose Projects have a Status field.
    @ViewBuilder private var statusSection: some View {
        if model.isVisible(.status), !model.statusRows.isEmpty {
            Section {
                ForEach(model.statusRows, id: \.subContainerID) { row in
                    statusRow(row)
                }
            } header: {
                Text("Status").foregroundStyle(.secondaryText)
            } footer: {
                if model.statusRows.count > 1 {
                    Text("Der Status gilt je Projekt, unabhängig von „Ändern in“.").foregroundStyle(.secondaryText)
                }
            }
        }
    }

    @ViewBuilder private func statusRow(_ row: SubContainerStatus) -> some View {
        if row.isWritable {
            Picker(row.subContainerName, selection: statusBinding(row.subContainerID)) {
                if row.current == nil { Text("–").tag(String?.none) }
                ForEach(row.options, id: \.self) { option in
                    Text(option).tag(Optional(option))
                        .disabled(model.original.id.source == .github && !model.draft.allowsGitHubStatus(option, in: row.subContainerID))
                }
            }
            .accessibilityIdentifier("github.project.status.\(row.subContainerID)")
        } else {
            LabeledContent(row.subContainerName) {
                Text(verbatim: row.current ?? "–").foregroundStyle(.secondaryText)
            }
        }
    }

    private func statusBinding(_ subContainerID: String) -> Binding<String?> {
        Binding(
            get: { model.draft.statuses.first { $0.subContainerID == subContainerID }?.current },
            set: { if let status = $0 { model.setStatus(status, in: subContainerID) } }
        )
    }

    /// `nil` = all projects, otherwise exactly one project.
    private var projectTarget: Binding<String?> {
        Binding(
            get: {
                let all = Set(model.original.subContainers.map(\.id))
                return model.targetProjects == all ? nil : model.targetProjects.first
            },
            set: { id in
                model.targetProjects = id.map { [$0] } ?? Set(model.original.subContainers.map(\.id))
            }
        )
    }

    private var containerID: Binding<String> {
        Binding(
            get: { model.draft.container.id },
            set: { id in
                if let container = containers.first(where: { $0.id == id }) { model.draft.container = container }
            }
        )
    }
}
