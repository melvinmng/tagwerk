import GitHubKit
import SwiftUI
import TagwerkCore

/// The "Aufgaben" tab (mockup 2).
struct TaskListView: View {
    @Bindable var model: TaskListModel
    var isActive: Bool = true
    /// Shows a planned day in the "Planen" tab (editor section "Geplant").
    var onShowDay: ((PlanDay) -> Void)?
    /// Opens the effort sheet of a repeating task.
    var onEditRecurring: ((RecurringItem, PlanDay) -> Void)?
    @State private var isCreating = false
    @State private var showsParkedShares = false
    @State private var clipboardMail: ClipboardMail?
    @State private var showsEmptyClipboard = false
    @State private var handledWaitingReveal = 0
    @State private var readingAnchor = ListReadingAnchor<TaskFilter>()
    @State private var reschedulingItem: TaskItem?
    /// The task whose follow-up date is being moved ("Nachfassen" swipe action).
    @State private var movingFollowUp: TaskItem?
    @State private var pickingDateFor: TaskItem?
    @State private var editing: InboxEdit?
    @State private var editingContainers: [TaskContainer] = []
    @State private var openingTaskID: TaskID?
    @State private var gitHubLogin: GitHubLoginModel?
    @State private var showsJiraLogin = false
    @State private var deleting: TaskItem?
    @State private var showsOfflineInfo = false
    @State private var planningDateFor: TaskItem?
    @State private var isSelecting = false
    @State private var selection = Set<TaskID>()
    @State private var bulkDate: BulkDateTarget?
    @State private var confirmsBulkDelete = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var undoClearance: CGFloat = 128
    @Environment(\.openURL) private var openURL
    @Environment(AppEnvironment.self) private var environment

    // Observe only writes from the controls, never restored or synchronized model values.
    private func filterSelection<Value: Equatable>(_ selection: Binding<Value>) -> Binding<Value> {
        Binding(get: { selection.wrappedValue }, set: { value in
            if value != selection.wrappedValue { AppTelemetry.client.record(.tasksFilter) }
            selection.wrappedValue = value
        })
    }

    var body: some View {
        let profile = model.activeTaskProfile
        let sections = model.sections
        let followUps = model.followUpItems
        let followUpHints = model.followUpDetached
        let waitingTasks = model.waitingItems
        let waitingHints = model.waitingDetached
        let waitingCount = waitingTasks.count + waitingHints.count
        let waitingExpanded = environment.settings.waitingSectionExpanded
        let waitingRequest = isActive && waitingExpanded && waitingCount > 0 ? environment.waitingRevealRequests : 0
        let visibleIDs = isSelecting ? model.visibleTaskIDs(waitingExpanded: waitingExpanded) : []
        let selected = selection.intersection(visibleIDs)
        let lastRow: AnyHashable? = {
            if waitingCount > 0 {
                guard waitingExpanded else { return Self.waitingAnchor }
                if let mark = waitingHints.last { return mark.taskKey }
                return waitingTasks.last?.id
            }
            if let item = sections.last?.1.last { return item.id }
            if let mark = followUpHints.last { return mark.taskKey }
            return followUps.last?.id
        }()
        NavigationStack(path: Bindable(environment).tasksPath) {
            ScrollViewReader { proxy in
            List(selection: $selection) {
                if let profile {
                    FocusTaskFilterSummary(name: profile.name, filter: profile.filter)
                        .accessibilityIdentifier("tasks.focus.filter")
                } else if model.availableFilters.count > 2 {
                    Section {
                        if typeSize.isAccessibilitySize {
                            FormChoiceRow(title: "Quelle", selection: filterSelection($model.filter), options: model.availableFilters,
                                          name: { $0.title })
                                .accessibilityIdentifier(AccessibilityID.Tasks.sourceFilter)
                        } else {
                            Picker("Filter", selection: filterSelection($model.filter)) {
                                ForEach(model.availableFilters, id: \.self) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier(AccessibilityID.Tasks.sourceFilter)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                        }
                    }
                }

                if profile == nil, model.filter == .remote, model.remoteSources.count > 1 {
                    Picker("Dienst", selection: filterSelection($model.remoteFilter)) {
                        Text("Beide Dienste").tag(TaskSource?.none)
                        Text("GitHub").tag(Optional(TaskSource.github))
                        Text("Jira").tag(Optional(TaskSource.jira))
                    }
                    .accessibilityIdentifier("remote.service")
                    .groupedListRow()
                }
                if model.shownSources.contains(.jira), let jira = model.provider(for: .jira) as? JiraTaskProvider {
                    if let warning = jira.scopeWarning { Text(warning).foregroundStyle(.orangeText) }
                    if case .offline(let since, let reason) = model.sourceStates[.jira] {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("Jira offline", systemImage: "icloud.slash")
                            Text("Stand \(since.formatted(.dateTime.day().month().hour().minute()))")
                            if let reason { Text(reason).foregroundStyle(.secondaryText) }
                            Button("Erneut versuchen") { Task { await model.reload(only: [.jira]) } }
                        }
                    }
                }
                if waitingCount > 0 && !isSelecting {
                    Button {
                        environment.settings.waitingSectionExpanded = true
                        Task { @MainActor in
                            await Task.yield()
                            withAnimation { proxy.scrollTo(Self.waitingAnchor, anchor: .top) }
                        }
                    } label: {
                        Label {
                            WrappingTextLabel(text: String(localized: "Wartend · \(waitingCount)"),
                                              color: UIColor(Color.accentColor), bold: true)
                        } icon: { Image(systemName: "arrow.down.to.line") }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Wartend · \(waitingCount)")
                    .groupedListRow()
                }

                ForEach(problemSources, id: \.self) { source in
                    SourceProblemRow(
                        source: source,
                        state: model.sourceStates[source],
                        canRequest: environment.accessState(for: source) == .notDetermined,
                        requestAccess: { Task { await environment.requestAccess(for: source) } },
                        signIn: {
                            if source == .jira { showsJiraLogin = true }
                            else { gitHubLogin = environment.makeGitHubLoginModel() }
                        },
                        openSettings: {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    )
                    .groupedListRow()
                }

                // Shared items that were offered several times without a decision (#165).
                if !isSelecting, !environment.shareInbox.parked.isEmpty {
                    Section {
                        Button { showsParkedShares = true } label: {
                            HStack {
                                Label("Geteilt (\(environment.shareInbox.parked.count))", systemImage: "square.and.arrow.down")
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                        }
                    }
                }

                // Shopping list and notes: independent of the source filter, hidden while selecting tasks.
                if !isSelecting { TasksEntrySection() }

                // A row instead of an overlay: the entry section above always has rows the overlay would cover.
                if sections.isEmpty && followUps.isEmpty && followUpHints.isEmpty && waitingCount == 0 && problemSources.isEmpty {
                    Group {
                        if !model.loadingSources.isDisjoint(with: model.shownSources) {
                            ProgressView("Aufgaben werden geladen …")
                        } else if profile != nil {
                            Text("Keine offene Aufgabe passt zu diesem Profil.")
                                .foregroundStyle(.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("tasks.focus.empty")
                        } else if model.filter == .remote && model.shownSources.contains(.jira) && model.provider(for: .jira) != nil {
                            ContentUnavailableView("Keine offenen Vorgänge in deiner Auswahl", systemImage: "checkmark.circle")
                        } else if model.filter == .remote {
                            ContentUnavailableView("Keine eigenen oder unzugewiesenen Issues in offenen Projekten", systemImage: "checkmark.circle")
                        } else {
                            ContentUnavailableView {
                                Label("Keine Aufgaben", systemImage: "checkmark.circle.fill")
                            } actions: {
                                Button("Aufgabe anlegen", systemImage: "plus") { isCreating = true }
                                    .buttonStyle(.borderedProminent).controlSize(.large)
                                Button("Mail aus Zwischenablage", systemImage: "envelope") { openClipboardMail() }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                // Due follow-ups: the section at the top (WA2a). Only when something is due.
                if !followUps.isEmpty || !followUpHints.isEmpty {
                    Section {
                        ForEach(followUps) { item in
                            row(item, section: dateSection(of: item), waitingLeads: true)
                        }
                        ForEach(followUpHints, id: \.taskKey) { mark in detachedRow(mark) }
                    } header: {
                        FollowUpSectionHeader(count: followUps.count + followUpHints.count)
                    }
                }

                ForEach(sections, id: \.0) { section, items in
                    Section {
                        ForEach(items) { item in
                            row(item, section: section)
                        }
                    } header: {
                        WrappingTextLabel(text: section.title, style: .subheadline,
                                          color: UIColor(Color.secondaryText), bold: true)
                    }
                }

                // Resting tasks: one folding section at the end of the list. Its state is a setting, so it survives a restart.
                if waitingCount > 0 {
                    Section {
                        if waitingExpanded {
                            ForEach(waitingTasks) { item in
                                row(item, section: dateSection(of: item), waitingLeads: true)
                            }
                            ForEach(waitingHints, id: \.taskKey) { mark in detachedRow(mark) }
                        }
                    } header: {
                        WaitingSectionHeader(count: waitingCount, isExpanded: waitingExpanded) {
                            withAnimation { environment.settings.waitingSectionExpanded.toggle() }
                        }
                        .modifier(ListReadingRow(scope: model.filter, rowID: Self.waitingAnchor, anchor: readingAnchor))
                        .id(Self.waitingAnchor)
                    }
                }
            }
            .modifier(KeepReadingPosition(scope: model.filter, anchor: readingAnchor, proxy: proxy, lastRow: lastRow))
            .contentMargins(.top, 12, for: .scrollContent)
            // Preserve the list's bottom margin unless a floating undo capsule needs extra clearance.
            .contentMargins(.bottom, environment.undo.notice == nil || isSelecting ? nil : undoClearance, for: .scrollContent)
            .environment(\.editMode, .constant(isSelecting ? .active : .inactive))
            .onChange(of: model.shownSources) { _, _ in selection.removeAll() }
            // Discard hidden IDs so expanding the section or reloading a task cannot select it again.
            .onChange(of: visibleIDs, initial: true) { _, ids in selection.formIntersection(ids) }
            // Initial too: after a cold start the list may appear only after the task was marked.
            .onChange(of: model.highlightedTaskID, initial: true) { _, id in
                guard let id else { return }
                model.revealAllSources()
                if model.activeTaskProfile != nil, !model.listItems.contains(where: { $0.id == id }) {
                    model.clearHighlight()
                    return
                }
                // A resting task sits in the closed section: open it first, so the row exists when the list scrolls to it.
                let opensWaiting = !environment.settings.waitingSectionExpanded && model.dormantItems.contains { $0.id == id }
                if opensWaiting { environment.settings.waitingSectionExpanded = true }
                Task { @MainActor in
                    if opensWaiting { await Task.yield() }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                }
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    withAnimation { model.clearHighlight() }
                }
            }
            // "n wartende Aufgaben ruhen" on the day page opens the section and shows its head.
            .task(id: waitingRequest) { @MainActor in
                guard waitingRequest > handledWaitingReveal else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                proxy.scrollTo(Self.waitingAnchor, anchor: .top)
                // During a tab transition List can ignore a section header until it lays out its rows.
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                handledWaitingReveal = waitingRequest
                guard !readingAnchor.isVisible(Self.waitingAnchor, on: model.filter, at: typeSize) else { return }
                if let first = model.waitingItems.first {
                    proxy.scrollTo(first.id, anchor: .center)
                } else if let hint = model.waitingDetached.first {
                    proxy.scrollTo(hint.taskKey, anchor: .center)
                }
            }
            }
            .safeAreaInset(edge: .bottom) {
                if isSelecting { selectionBar(selected).undoCapsuleHost(.aboveFooter) }
            }
            .onChange(of: gitHubOfflineSince == nil) { _, online in if online { showsOfflineInfo = false } }
            .navigationTitle("Aufgaben")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .scrollEdgeEffectStyle(.hard, for: .top)
            .navigationDestination(for: TasksDestination.self) { destination in
                DestinationPage(destination: destination)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isSelecting ? "Fertig" : "Auswählen", systemImage: isSelecting ? "checkmark.circle.fill" : "checkmark.circle") {
                        isSelecting.toggle()
                        selection.removeAll()
                    }
                    .labelStyle(.iconOnly)
                }
                if gitHubOfflineSince != nil {
                    ToolbarItem(placement: .topBarLeading) { offlineIndicator }
                }
                if isSelecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(selected == visibleIDs ? "Keine" : "Alle") {
                            selection = selected == visibleIDs ? [] : visibleIDs
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarLeading) { SearchButton() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    // A tap creates a task as before; a long press offers the mail from the clipboard (#166).
                    Menu {
                        Button { openClipboardMail() } label: { Label("Mail aus Zwischenablage", systemImage: "envelope") }
                    } label: {
                        Label("Neue Aufgabe", systemImage: "plus")
                    } primaryAction: {
                        isCreating = true
                    }
                }
                AssistantToolbarItems { .tasks }
            }
            // The shopping row's counter follows every reload of the tasks.
            .refreshable {
                await model.refreshFromTaskList()
                // Only an explicit pull checks for new unassigned work after a confirmed empty inbox.
                if environment.modules.isEnabled(.remote), let jira = environment.activeJiraInboxSource,
                   model.sourceStates[.jira] == .loaded, !Task.isCancelled {
                    await jira.inbox.refreshForNavigation(jira, manual: true)
                }
                await environment.shopping.reload()
            }
            .task {
                await model.refreshForNavigation()
                await environment.shopping.reload()
            }
            .sheet(isPresented: $isCreating) { NewTaskSheet(model: model, usageSource: .taskList) }
            .sheet(isPresented: $showsParkedShares, onDismiss: { environment.shareInbox.requestRefresh() }) { ParkedShareSheet() }
            .sheet(item: $clipboardMail) { mail in
                MailTaskFlow(model: environment.makeMailTaskModel(text: mail.text), onFinished: {})
            }
            .alert("Die Zwischenablage enthält keinen Text.", isPresented: $showsEmptyClipboard) { Button("OK") {} }
            .sheet(item: $editing) { request in
                let item = request.item
                if let provider = model.provider(for: item.id.source) {
                    TaskEditorView(item: item, provider: provider, calendar: model.calendar,
                                   containers: editingContainers,
                                   addComment: commentAction(for: provider),
                                   isReadOnly: model.sourceStates[item.id.source]?.isOffline == true,
                                   inboxIntent: request.intent,
                                   onDelete: { version in AppTelemetry.client.record(.tasksDelete); Task { await model.delete(item.id, version: version) } },
                                   planning: environment.planning,
                                   onShowDay: onShowDay) { saved, requested in
                        model.didSave(saved, requestedAssignees: requested)
                    }
                    .measureTaskUsage(true)
                }
            }
            .sheet(isPresented: $showsJiraLogin) {
                NavigationStack {
                    Form { JiraSettingsSection() }
                        .navigationTitle("Jira")
                        .toolbar { SheetToolbarButton(.close) { showsJiraLogin = false } }
                }
            }
            .sheet(isPresented: isSigningIn) {
                if let gitHubLogin {
                    NavigationStack {
                        Form { GitHubLoginView(model: gitHubLogin) { self.gitHubLogin = nil } }
                            .navigationTitle("GitHub")
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    SheetToolbarButton(.close) { gitHubLogin.cancel(); self.gitHubLogin = nil }
                                }
                            }
                    }
                }
            }
            .sheet(item: $planningDateFor) { item in
                RescheduleDateSheet(item: item, planning: true, plannedDay: environment.planning.plannedDay(of: item.id),
                                    calendar: model.calendar, now: model.now()) { day in
                    AppTelemetry.client.record(.planningAssign); Task { await environment.planning.assign(item.id, to: PlanDay(day)) }
                }
            }
            .sheet(item: $pickingDateFor) { item in
                RescheduleDateSheet(item: item, calendar: model.calendar, now: model.now()) { day in
                    AppTelemetry.client.record(.tasksPostpone); Task { await model.reschedule(item.id, option: .date(day)) }
                }
            }
            .confirmationDialog("Zeitblöcke mitverschieben?", isPresented: hasPendingBlockDecision, titleVisibility: .visible) {
                // Consume the decision before SwiftUI resets the presentation binding on dismissal.
                Button("Mitverschieben") { Task.immediate { await environment.planning.resolveBlocks(move: true) } }
                Button("Blöcke löschen", role: .destructive) { Task.immediate { await environment.planning.resolveBlocks(move: false) } }
                Button("Abbrechen", role: .cancel) { environment.planning.cancelBlockDecision() }
            } message: {
                Text("Für diese Aufgabe gibt es geplante Zeitblöcke im Kalender.")
            }
            .alert("Hinweis", isPresented: hasError) {
                Button("OK") { model.clearError(); environment.planning.clearError() }
            } message: {
                Text(model.lastError ?? environment.planning.lastError ?? "")
            }
        }
    }

    private static let waitingAnchor = "tasks.waiting.section"

    /// The date section a task would be in without its mark; it only colours the due date of the row.
    private func dateSection(of item: TaskItem) -> TaskSection {
        TagwerkCore.section(for: item, now: model.now(), calendar: model.calendar)
    }

    /// The hint row of a mark whose task is gone.
    private func detachedRow(_ mark: WaitingMarkValue) -> some View {
        DetachedWaitingRow(mark: mark, today: model.waitingToday, calendar: model.calendar,
                           onRemove: { environment.waiting.removeDetached(mark) })
            .groupedListRow()
            .modifier(ListReadingRow(scope: model.filter, rowID: mark.taskKey, anchor: readingAnchor))
            .id(mark.taskKey)
    }

    private func openOrSelect(_ item: TaskItem) {
        guard !isSelecting else {
            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
            return
        }
        openTask(item)
    }

    private func openTask(_ item: TaskItem) {
        openingTaskID = item.id
        Task {
            let containers = item.editableFields.contains(.container)
                ? await model.containers(for: item.id.source) : []
            guard openingTaskID == item.id else { return }
            editingContainers = containers
            editing = InboxEdit(item: item)
        }
    }

    private func row(_ item: TaskItem, section: TaskSection, waitingLeads: Bool = false) -> some View {
        TaskRow(item: item, section: section, now: model.now(), calendar: model.calendar, isReadOnly: !model.isWritable(item),
                isSelecting: isSelecting,
                isRecurring: item.recurrence != nil || environment.planning.recurringTaskIDs.contains(item.id),
                reminderMark: model.reminderMarks[item.id.key], waiting: model.waitingBadge(for: item),
                waitingLeads: waitingLeads, waitingActions: waitingActions(for: item), issueLink: TaskIssueLink(item),
                onOpen: { openOrSelect(item) }) {
            if !model.isWritable(item) && item.id.source == .github {
                showsOfflineInfo = true
            } else if !model.isWritable(item) || !item.canToggleCompletion {
                openTask(item)
            } else {
                AppTelemetry.client.record(.tasksComplete)
                Task { await model.complete(item.id) }
            }
        }
        .groupedListRow()
        .modifier(ListReadingRow(scope: model.filter, rowID: item.id, anchor: readingAnchor))
        .tag(item.id)
        .id(item.id)
        .listRowBackground(model.highlightedTaskID == item.id ? Color.accentColor.opacity(0.25) : nil)
        .contextMenu {
            TaskContextMenu(item: item, actions: menuActions(for: item))
        }
        // Dialogs hang on the row, so iOS shows them next to the affected task (above or below it).
        .confirmationDialog("Verschieben", isPresented: dialogBinding($reschedulingItem, for: item)) {
            Button("Heute") { AppTelemetry.client.record(.tasksPostpone); Task { await model.reschedule(item.id, option: .today) } }
            Button("Morgen") { AppTelemetry.client.record(.tasksPostpone); Task { await model.reschedule(item.id, option: .tomorrow) } }
            Button("Wochenende (Sa)") { AppTelemetry.client.record(.tasksPostpone); Task { await model.reschedule(item.id, option: .weekend) } }
            Button("Nächste Woche (Mo)") { AppTelemetry.client.record(.tasksPostpone); Task { await model.reschedule(item.id, option: .nextMonday) } }
            Button("Datum wählen …") { pickingDateFor = item }
        }
        .confirmationDialog("Nachfassen", isPresented: dialogBinding($movingFollowUp, for: item)) {
            WaitingMoveButtons(item: item)
        }
        .sheet(isPresented: answerBinding(for: item)) {
            WaitingAnswerSheet(task: item)
        }
        .confirmationDialog(Self.deleteQuestion(for: item), isPresented: dialogBinding($deleting, for: item),
                            titleVisibility: .visible) {
            Button(Self.deleteTitle(for: item), role: .destructive) { AppTelemetry.client.record(.tasksDelete); Task { await model.delete(item.id) } }
        }
        .swipeActions(edge: .leading) {
            if model.isWritable(item), item.canToggleCompletion {
                Button { AppTelemetry.client.record(.tasksComplete); Task { await model.complete(item.id) } } label: {
                    Label("Erledigt", systemImage: "checkmark")
                }
                .tint(.green)
            }
            if isWaitingRow(item) {
                // A resting or due follow-up goes back into the flow instead of onto today's plan.
                Button { Task { await environment.waiting.backToFlow(item) } } label: {
                    Label("Zurück", systemImage: "arrow.uturn.backward")
                }
                .tint(.indigo)
            } else {
                Button { AppTelemetry.client.record(.planningAssign); Task { await environment.planning.plan(item.id, option: .today) } } label: {
                    Label("Heute", systemImage: "sun.max")
                }
                .tint(.orange)
            }
        }
        .swipeActions(edge: .trailing) {
            if isWaitingRow(item) {
                Button { movingFollowUp = item } label: {
                    Label("Nachfassen", systemImage: "calendar.badge.clock")
                }
                .tint(.orange)
            } else if model.isWritable(item) {
                if !item.id.source.isRemote || item.editableFields.contains(.due) {
                    Button { reschedulingItem = item } label: {
                        Label("Verschieben", systemImage: "calendar")
                    }
                    .tint(.orange)
                }
                if item.id.source != .jira, item.id.source != .github || item.canToggleCompletion {
                    Button { deleting = item } label: {
                        Label(Self.deleteTitle(for: item), systemImage: "trash")
                    }
                    .tint(.red)
                }
            }
        }
    }

    /// The rows of the sections "Nachfassen" and "Warte auf" (a due follow-up or a resting task) swipe differently.
    private func isWaitingRow(_ item: TaskItem) -> Bool {
        switch model.waitingState(of: item) {
        case .dormant, .followUpDue: true
        case .none, .dueReached: false
        }
    }

    /// Named accessibility actions: the entries of the menu "Warte auf", so they work without the long press.
    private func waitingActions(for item: TaskItem) -> WaitingRowActions? {
        let entries = WaitingMenu.entries(state: model.waitingState(of: item), isRecurring: environment.waiting.isRecurring(item),
                                          isCompleted: item.isCompleted)
        guard !entries.isEmpty else { return nil }
        return WaitingRowActions(entries: entries) { entry in
            switch entry {
            case .waitFor, .edit: environment.waiting.requestSheet(for: item)
            case .answered: environment.waiting.askAnswer(item, surface: .taskList)
            case .moveFollowUp: movingFollowUp = item
            case .backToFlow: Task { await environment.waiting.backToFlow(item) }
            }
        }
    }

    /// Mockup G1: selected effort against the time still free today.
    private func selectionBar(_ selected: Set<TaskID>) -> some View {
        let minutes = environment.planning.plannedMinutes(for: Array(selected))
        let remaining = environment.planning.days.first { $0.day == environment.planning.today }?.capacity.remainingMinutes
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(selected.isEmpty ? "\(selected.count) ausgewählt" : "\(selected.count) ausgewählt · \(CapacityText.duration(minutes))")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier(AccessibilityID.Tasks.selectionSummary)
                if let remaining {
                    Text("heute noch \(CapacityText.duration(max(0, remaining))) frei")
                        .font(.caption).foregroundStyle(minutes > remaining ? Color.redText : Color.secondaryText)
                }
            }
            if !selected.isEmpty {
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    Menu {
                        bulkMenu
                    } label: {
                        Label("Aktionen", systemImage: "ellipsis.circle").labelStyle(.iconOnly).font(.title2).minimumTapTarget()
                    }
                    // Same order as the single-task menu; iOS would otherwise reverse a menu opening upwards.
                    .menuOrder(.fixed)
                    Button("Heute") { runBulk { ids in await environment.planning.planToday(ids) } }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal)
        .padding(.vertical, selected.isEmpty ? 8 : 12)
        .background(Color(.systemGroupedBackground))
        .sheet(item: $bulkDate) { target in
            BulkDateSheet(title: target == .plan ? "Einplanen am" : "Fällig am", calendar: model.calendar) { date in
                switch target {
                case .plan: runBulk { ids in await environment.planning.plan(ids, to: PlanDay(date: date, calendar: model.calendar)) }
                case .due: bulkDue(.date(DueDate(date: date, includeTime: false, calendar: model.calendar)))
                }
            }
        }
        .confirmationDialog("\(selected.count) Aufgaben löschen?", isPresented: $confirmsBulkDelete, titleVisibility: .visible) {
            Button("Löschen", role: .destructive) { runBulk(.completeOrDelete) { ids in await model.delete(ids) } }
        } message: {
            Text("Erinnerungen und lokale Aufgaben werden gelöscht, GitHub-Issues als „nicht geplant“ geschlossen.")
            if selected.contains(where: { $0.source == .jira }) { Text("Jira-Vorgänge bleiben unverändert.") }
        }
    }

    /// Actions for the current task selection.
    @ViewBuilder private var bulkMenu: some View {
        let dueCount = model.dueRescheduleIDs(in: selection).count
        Button("Aufgabentitel kopieren", systemImage: "doc.on.doc") {
            let expanded = environment.settings.waitingSectionExpanded
            guard let titles = model.selectedTaskTitles(in: selection, waitingExpanded: expanded) else { return }
            UIPasteboard.general.string = titles
            selection.removeAll()
            isSelecting = false
        }
        Section("Einplanen · nur in Tagwerk") {
            ControlGroup {
                Button("Heute", systemImage: "sun.max") { runBulk { ids in await environment.planning.planToday(ids) } }
                Button("Morgen", systemImage: "sunrise") { bulkPlan(.tomorrow) }
            }
            ControlGroup {
                Button("Wochenende", systemImage: "sofa") { bulkPlan(.weekend) }
                Button("Nächste Woche", systemImage: "arrow.forward.to.line") { bulkPlan(.nextMonday) }
            }
            Button("Anderer Tag …", systemImage: "calendar") { bulkDate = .plan }
        }
        Section("Warte auf · nur in Tagwerk") {
            Button("Warte auf …", systemImage: "hourglass") { runBulk { ids in environment.waiting.requestSheet(forAll: ids) } }
        }
        Section("Fälligkeit · ändert die Quelle") {
            Menu {
                Button("Heute") { bulkDue(.today) }
                Button("Morgen") { bulkDue(.tomorrow) }
                Button("Wochenende (Sa)") { bulkDue(.weekend) }
                Button("Nächste Woche (Mo)") { bulkDue(.nextMonday) }
                Button("Datum wählen …") { bulkDate = .due }
            } label: {
                Label("Fälligkeit verschieben · \(dueCount) Aufgaben", systemImage: "calendar.badge.clock")
            }
            .disabled(dueCount == 0)
        }
        Section {
            Button("Erledigt", systemImage: "checkmark.circle") { runBulk(.completeOrDelete) { ids in await model.complete(ids) } }
            if selection.contains(where: { $0.source != .jira }) {
                Button("Löschen …", systemImage: "trash", role: .destructive) { confirmsBulkDelete = true }
            }
        }
    }

    private func bulkPlan(_ option: RescheduleOption) {
        let day = environment.planning.planDay(for: option)
        runBulk { ids in await environment.planning.plan(ids, to: day) }
    }

    private func bulkDue(_ option: RescheduleOption) {
        runBulk(.due) { ids in await model.reschedule(ids, option: option) }
    }

    private func runBulk(_ target: TaskListModel.BulkTarget = .planOrWait, _ action: @escaping ([TaskID]) async -> Void) {
        let ids = model.bulkTaskIDs(in: selection, waitingExpanded: environment.settings.waitingSectionExpanded, for: target)
        guard !ids.isEmpty else { return }
        AppTelemetry.client.record(.tasksBulk)
        selection.removeAll()
        isSelecting = false
        Task { await action(ids) }
    }

    /// Time of the cached GitHub data while GitHub is offline.
    private var gitHubOfflineSince: Date? {
        guard model.shownSources.contains(.github) || (model.activeTaskProfile == nil && model.filter != .remote) else { return nil }
        if case .offline(let since, _) = model.sourceStates[.github] { return since }
        return nil
    }

    /// Reason when the cache is shown because of an error rather than a missing connection.
    private var gitHubOfflineReason: String? {
        if case .offline(_, let reason) = model.sourceStates[.github] { return reason }
        return nil
    }

    /// Mockup 4A: a quiet toolbar symbol; tapping it (or a read-only row) shows the details.
    @ViewBuilder private var offlineIndicator: some View {
        if let since = gitHubOfflineSince {
            Button { showsOfflineInfo = true } label: {
                Image(systemName: "icloud.slash")
                    .symbolEffect(.bounce, options: .nonRepeating, isActive: true)
            }
            .tint(.secondary)
            .accessibilityLabel("GitHub offline")
            .accessibilityValue("Stand \(since.formatted(.dateTime.day().month(.wide).hour().minute()))")
            .accessibilityHint("Zeigt Details")
            .popover(isPresented: $showsOfflineInfo) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(gitHubOfflineReason == nil ? "GitHub offline" : "GitHub nicht erreichbar",
                              systemImage: "icloud.slash").font(.headline)
                        Text("Stand \(since.formatted(.dateTime.day().month().hour().minute()))")
                        if let reason = gitHubOfflineReason {
                            Text(reason).font(.subheadline)
                        }
                        Text("GitHub-Aufgaben sind nur lesbar, bis GitHub wieder antwortet.")
                            .font(.subheadline).foregroundStyle(.secondaryText)
                        Text("Warte-Vermerke lassen sich weiter ändern.")
                            .font(.subheadline).foregroundStyle(.secondaryText)
                        Button("Erneut versuchen") {
                            showsOfflineInfo = false
                            Task { await model.reload(only: [.github]) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    // Popovers size to their first line; let every text wrap instead of truncating.
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                    .frame(maxWidth: 340, alignment: .leading)
                }
                .frame(idealWidth: 340, idealHeight: 360)
                .presentationCompactAdaptation(.sheet)
                .formSheetPresentation()
            }
        }
    }

    private func menuActions(for item: TaskItem) -> TaskMenuActions {
        TaskMenuActions(
            plan: { option in AppTelemetry.client.record(.planningAssign); Task { await environment.planning.plan(item.id, option: option) } },
            planOnDate: { planningDateFor = item },
            moveDue: { option in AppTelemetry.client.record(.tasksPostpone); Task { await model.reschedule(item.id, option: option) } },
            moveDueOnDate: { pickingDateFor = item },
            complete: { AppTelemetry.client.record(.tasksComplete); Task { await model.complete(item.id) } },
            delete: { deleting = item },
            editEffort: onEditRecurring.flatMap { open in
                let today = environment.planning.today
                return environment.planning.recurringItem(for: item, on: today).map { recurring in { open(recurring, today) } }
            },
            isWritable: model.isWritable(item),
            editGitHub: { request in
                openingTaskID = nil
                editingContainers = []
                editing = request
            },
            plannedText: environment.planning.plannedText(for: item.id),
            setStatus: { projectID, status in Task { await model.setStatus(item.id, subContainerID: projectID, to: status) } },
            waitingAnswer: { environment.waiting.askAnswer(item, surface: .taskList) }
        )
    }

    private func commentAction(for provider: any TaskProvider) -> TaskEditorModel.CommentAction? {
        AppTaskEditorSheet.commentAction(for: provider)
    }

    /// Text copied from a mail, read from the clipboard only now: iOS asks once, nothing is read in the background.
    private struct ClipboardMail: Identifiable {
        let id = UUID()
        let text: String
    }

    private func openClipboardMail() {
        let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if text.isEmpty {
            showsEmptyClipboard = true
        } else {
            clipboardMail = ClipboardMail(text: text)
        }
    }

    /// Sources in the current filter that could not be loaded.
    private var problemSources: [TaskSource] {
        TaskSource.allCases.filter { source in
            guard model.shownSources.contains(source), let state = model.sourceStates[source] else { return false }
            // Offline is a quiet state shown in the toolbar, not a row (mockup 4A).
            return state != .loaded && !state.isOffline
        }
    }

    /// True while `selection` holds `item`; closing the dialog clears the selection.
    private func dialogBinding(_ selection: Binding<TaskItem?>, for item: TaskItem) -> Binding<Bool> {
        Binding(get: { selection.wrappedValue?.id == item.id },
                set: { if !$0, selection.wrappedValue?.id == item.id { selection.wrappedValue = nil } })
    }

    /// True while the question after "Antwort erhalten" hangs on this row.
    private func answerBinding(for item: TaskItem) -> Binding<Bool> {
        Binding(get: { environment.waiting.answerPrompt.map { $0.task.id == item.id && $0.surface == .taskList } ?? false },
                set: { if !$0, environment.waiting.answerPrompt?.task.id == item.id { environment.waiting.answerPrompt = nil } })
    }

    private var isSigningIn: Binding<Bool> {
        Binding(get: { gitHubLogin != nil }, set: { if !$0 { gitHubLogin = nil } })
    }

    static func deleteTitle(for item: TaskItem) -> String {
        item.id.source == .github ? String(localized: "Als nicht geplant schließen") : String(localized: "Löschen")
    }

    static func deleteQuestion(for item: TaskItem) -> String {
        item.id.source == .github
            ? String(localized: "„\(item.title)“ auf GitHub als nicht geplant schließen?")
            : String(localized: "„\(item.title)“ endgültig löschen?")
    }

    private var hasPendingBlockDecision: Binding<Bool> {
        Binding(get: { isActive && !environment.isSearchPresented && environment.planning.pendingBlockDecision != nil },
                set: { if !$0 { environment.planning.cancelBlockDecision() } })
    }

    private var hasError: Binding<Bool> {
        Binding(get: { isActive && !environment.isSearchPresented && (model.lastError != nil || environment.planning.lastError != nil) },
                set: { if !$0 { model.clearError(); environment.planning.clearError() } })
    }
}

/// Hint for a source without access or with a load error.
private struct SourceProblemRow: View {
    let source: TaskSource
    let state: SourceState?
    let canRequest: Bool
    let requestAccess: () -> Void
    let signIn: () -> Void
    let openSettings: () -> Void

    var body: some View {
        switch state {
        case .noAccess:
            VStack(alignment: .leading, spacing: 8) {
                Text("Kein Zugriff auf \(name)").font(.headline)
                if canRequest {
                    Text("Erlaube den Zugriff, damit Tagwerk sie anzeigen kann.")
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                    Button("Zugriff erlauben", action: requestAccess)
                } else {
                    Text("Erlaube den Vollzugriff in den Einstellungen, damit Tagwerk sie anzeigen kann.")
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                    Button("Einstellungen öffnen", action: openSettings)
                }
            }
        case .failed(let message):
            Label("\(name): \(message)", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orangeText)
        case .signedOut:
            VStack(alignment: .leading, spacing: 8) {
                Text("\(name): Anmeldung abgelaufen").font(.headline)
                Group {
                    if source == .jira { Text("Melde dich neu an, damit Tagwerk deine Jira-Vorgänge wieder anzeigt.") }
                    else { Text("Melde dich neu an, damit Tagwerk deine Issues wieder anzeigt.") }
                }
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
                if source == .jira { Button("Mit Jira anmelden", action: signIn) }
                else { Button("Mit GitHub anmelden", action: signIn) }
            }
        case .offline, .loaded, nil:
            EmptyView()
        }
    }

    private var name: String {
        switch source {
        case .reminders: String(localized: "Erinnerungen")
        case .jira: "Jira"
        case .github: "GitHub"
        case .local: String(localized: "lokale Aufgaben")
        }
    }
}

enum BulkDateTarget: Identifiable {
    case plan, due
    var id: Self { self }
}

/// Picks one date for a selection of tasks (planned day or due date).
struct BulkDateSheet: View {
    let title: LocalizedStringKey
    let calendar: Calendar
    let onPick: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date.now

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker(title, selection: $date, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .environment(\.calendar, calendar)
                    .padding()
            }
            .scrollBounceBehavior(.basedOnSize)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.apply) {
                        onPick(date)
                        dismiss()
                    }
                }
            }
        }
        .formSheetPresentation()
    }
}
