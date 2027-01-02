import GitHubKit
import SwiftUI
import TagwerkCore
import UIKit

/// The search sheet: a field, the kind marks and the sections of the hits (spec §6).
struct SearchSheet: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Bindable var model: SearchModel
    /// Shows a day in "Planen"; the sheet closes first.
    let onShowDay: (PlanDay) -> Void
    /// Shows a task in "Aufgaben"; the sheet closes first.
    let onShowTask: (TaskID) -> Void
    /// Shows the folder list of a note in "Aufgaben" (`nil`: "Alle Notizen"); the sheet closes first.
    let onShowNoteFolder: (NotesScope) -> Void
    /// A hit for a day that only has gratitude: closes the search and shows the page of that day.
    let onShowMorningDay: (PlanDay) -> Void
    /// A hit in the settings: closes the search and shows the page (the ID is that of the entry in `SettingsSearchIndex`).
    let onShowSetting: (String) -> Void
    /// A hit among the repositories and projects of GitHub: closes the search and shows the progress of that repository or project.
    let onShowGitHubTarget: (GitHubTargetSearchItem) -> Void
    /// A hit among the friends: closes the search and shows the page of the person.
    let onShowFriend: (FriendSearchItem) -> Void

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @FocusState private var fieldFocused: Bool
    @State private var openTask: TaskItem?
    @State private var openContainers: [TaskContainer] = []
    @State private var openingTaskID: TaskID?
    @State private var openEvent: CalendarEvent?
    @State private var openBook: BookSearchItem?
    @State private var openNote: NoteTarget?
    @State private var showsShopping = false
    /// The task whose planned day is picked in a date sheet ("Anderer Tag …").
    @State private var planningDateFor: TaskItem?
    /// The repository or project whose "Neue Aufgabe" sheet is open: the entry "Issue anlegen" of a hit (#348).
    @State private var newIssueFor: NewTaskDestination?
    /// Short hint, e.g. "Der Termin wurde geändert."; shown as an alert together with errors of the task list.
    @State private var notice: String?

    init(model: SearchModel, onShowDay: @escaping (PlanDay) -> Void, onShowTask: @escaping (TaskID) -> Void,
         onShowNoteFolder: @escaping (NotesScope) -> Void = { _ in },
         onShowMorningDay: @escaping (PlanDay) -> Void = { _ in },
         onShowSetting: @escaping (String) -> Void = { _ in },
         onShowGitHubTarget: @escaping (GitHubTargetSearchItem) -> Void = { _ in },
         onShowFriend: @escaping (FriendSearchItem) -> Void = { _ in }) {
        self.model = model
        self.onShowDay = onShowDay
        self.onShowTask = onShowTask
        self.onShowNoteFolder = onShowNoteFolder
        self.onShowMorningDay = onShowMorningDay
        self.onShowSetting = onShowSetting
        self.onShowGitHubTarget = onShowGitHubTarget
        self.onShowFriend = onShowFriend
    }

    private var calendar: Calendar { environment.planning.calendar }
    private var now: Date { environment.taskList.now() }

    /// A note to open in its own sheet (`UUID` is not `Identifiable`).
    private struct NoteTarget: Identifiable { let id: UUID }

    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
                resultsList(reader)
            }
        }
        .onAppear {
            fieldFocused = true
            AppTelemetry.client.record(.searchOpen)
        }
        .onChange(of: phase) { _, phase in
            if phase == .active { model.refreshAccess() }
        }
        .onChange(of: environment.modules.isEnabled(.books) ? environment.books.books : []) { _, books in
            if let item = openBook, !books.contains(where: { $0.id == item.bookID && $0.searchItems.contains(item) }) {
                openBook = nil
            }
            model.protectionChanged()
        }
        .sheet(item: $openBook, onDismiss: refreshAfterSheet) { item in
            if environment.modules.isEnabled(.books), let book = environment.books.book(item.bookID),
               book.searchItems.contains(item) {
                SearchBookDetail(book: book, item: item)
            }
        }
        .sheet(item: $openTask, onDismiss: refreshAfterSheet) { task in
            AppTaskEditorSheet(item: task, measuresUsage: true, containers: openContainers, allowsComments: true, respectsOffline: true,
                            onShowDay: onShowDay)
        }
        .sheet(item: $openEvent, onDismiss: refreshAfterSheet) { event in
            EventEntrySheet(event: event, onShowTask: onShowTask)
        }
        // Notes and the shopping list open as sheets with their own stack: the search hangs at the tab bar and
        // is reached from "Planen" as well, where the stack of "Aufgaben" shows nothing.
        .sheet(item: $openNote, onDismiss: refreshAfterSheet) { target in
            NoteEditorSheet(noteID: target.id)
        }
        .sheet(isPresented: $showsShopping, onDismiss: refreshAfterSheet) {
            ShoppingListSheet()
        }
        .sheet(item: $newIssueFor, onDismiss: refreshAfterSheet) { destination in
            NewTaskSheet(model: environment.taskList, usageSource: .projectOrSearch, destination: destination)
        }
        .sheet(item: $planningDateFor) { item in
            RescheduleDateSheet(item: item, planning: true, plannedDay: environment.planning.plannedDay(of: item.id),
                                calendar: calendar, now: now) { day in
                plan(item) { await environment.planning.assign(item.id, to: PlanDay(day)) }
            }
        }
        // A task with future time blocks asks before it moves; the dialog of "Planen" lies beneath this sheet.
        .confirmationDialog("Zeitblöcke mitverschieben?", isPresented: hasPendingBlockDecision, titleVisibility: .visible) {
            Button("Mitverschieben") { resolveBlocks(move: true) }
            Button("Blöcke löschen", role: .destructive) { resolveBlocks(move: false) }
            Button("Abbrechen", role: .cancel) { environment.planning.cancelBlockDecision() }
        } message: {
            Text("Für diese Aufgabe gibt es geplante Zeitblöcke im Kalender.")
        }
        .alert("Einkaufsliste", isPresented: hasShoppingFailure,
               presenting: model.failedShoppingItem) { item in
            Button("Erneut versuchen") { checkOff(item) }
            Button("Abbrechen", role: .cancel) {}
        } message: { item in
            Text("„\(item.name)“ konnte nicht abgehakt werden.")
        }
        .alert("Hinweis", isPresented: hasAlert) {
            Button("OK") { clearAlert() }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private var hasShoppingFailure: Binding<Bool> {
        Binding(get: { model.failedShoppingItem != nil }, set: { if !$0 { model.dismissShoppingFailure() } })
    }

    private func checkOff(_ item: ShoppingSearchItem) {
        Task { await model.checkOff(item) }
    }

    private var alertMessage: String? {
        notice ?? environment.planning.lastError ?? environment.taskList.lastError
    }

    private func clearAlert() {
        notice = nil
        environment.planning.clearError()
        environment.taskList.clearError()
    }

    private var hasAlert: Binding<Bool> {
        Binding(get: { alertMessage != nil }, set: { if !$0 { clearAlert() } })
    }

    private var hasPendingBlockDecision: Binding<Bool> {
        Binding(get: { environment.planning.pendingBlockDecision != nil },
                set: { if !$0 { environment.planning.cancelBlockDecision() } })
    }

    private func resultsList(_ reader: ScrollViewProxy) -> some View {
        List {
            if model.query == nil {
                introduction
            } else {
                if model.filter == .all && hasConcealedNotes {
                    Text("Gesperrte Notizen werden nur über den Titel gefunden.")
                        .font(.footnote).foregroundStyle(.secondaryText)
                }
                if model.isMatching {
                    if model.eventState != .loading || model.filter == .tasks {
                        ProgressView().accessibilityLabel(Text("Suchen"))
                    }
                } else if model.results.isEmpty, model.jiraTargets.isEmpty, model.jiraHits.isEmpty,
                          model.eventState != .loading, !model.isLoadingGitHubTargets {
                    noResults
                }
                if !model.jiraTargets.isEmpty {
                    JiraTargetResults(model: model, create: { newIssueFor = $0 })
                }
                if model.eventState == .loading, model.filter != .tasks {
                    Section { SearchLoadingRow() } header: {
                        Text(SearchTexts.header(.upcomingEvents, count: nil)).foregroundStyle(.secondaryText)
                    }
                }
                ForEach(displayedKinds, id: \.self) { kind in
                    sectionView(kind).id(kind)
                    if kind == .openTasks, model.showsJiraSearch, model.jiraState == .loaded {
                        JiraIssueResults(model: model, open: { open($0) })
                    }
                }
                footerRow
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) { header(reader) }
        .undoCapsuleHost(.sheet)
        .animation(.spring(duration: 0.35), value: environment.taskList.undoOffer)
        .toolbar(.hidden, for: .navigationBar)
    }

    /// After a sheet over the search closed, the hits may have changed (title, completion, date).
    private func refreshAfterSheet() {
        Task { await model.refresh() }
    }

    // MARK: Actions

    /// Tap on an event: opens the sheet for the event as "Planen" knows it; a changed event ends in a hint.
    private func open(_ event: CalendarEvent) {
        if let resolved = environment.planning.resolveEvent(matching: event) {
            AppTelemetry.client.record(.searchEvent)
            openEvent = resolved
        } else {
            notice = String(localized: "Der Termin wurde geändert.")
            Task { await model.refresh() }
        }
    }

    private func open(_ task: TaskItem) {
        AppTelemetry.client.record(.searchTask)
        openingTaskID = task.id
        Task {
            let containers = task.editableFields.contains(.container) ? await environment.taskList.containers(for: task.id.source) : []
            guard openingTaskID == task.id else { return }
            openContainers = containers
            openTask = task
        }
    }

    /// Searches GitHub; an ended sign-in goes the way every other source takes (reload ends in the sign-in banner).
    private func searchOnline() async {
        AppTelemetry.client.record(.searchOnline)
        await model.searchOnline()
        if model.onlineState == .failed(.signedOut) { await environment.taskList.reload(only: [.github]) }
    }

    /// "Im Plan zeigen" for a planned task, otherwise "In Aufgaben zeigen".
    private func showTask(_ item: TaskItem) {
        if let day = environment.planning.plannedDay(of: item.id) { onShowDay(day) } else { onShowTask(item.id) }
    }

    private func showInPlan(_ event: CalendarEvent) {
        onShowDay(PlanDay(date: event.start, calendar: calendar))
    }

    private func complete(_ task: TaskItem) {
        guard environment.taskList.sourceStates[task.id.source]?.isOffline != true else {
            notice = TaskListModel.message(for: TaskWriteError.offline, from: task.id.source)
            return
        }
        AppTelemetry.client.record(.tasksComplete)
        Task {
            await environment.taskList.complete(task.id)
            await model.refresh()
        }
    }

    /// Sets the planned day from a hit; the sheet stays open and VoiceOver says what happened.
    private func plan(_ item: TaskItem, _ assign: @escaping () async -> Void) {
        AppTelemetry.client.record(.planningAssign)
        Task {
            await assign()
            // A task with future time blocks waits for the answer of the dialog; it announces afterwards.
            guard environment.planning.pendingBlockDecision == nil, environment.planning.lastError == nil else { return }
            announcePlanned(item.id)
            await model.refresh()
        }
    }

    private func resolveBlocks(move: Bool) {
        // Read the pending decision before dismissal clears the dialog binding.
        Task.immediate {
            if let id = await environment.planning.resolveBlocks(move: move) {
                announcePlanned(id)
            }
            await model.refresh()
        }
    }

    private func announcePlanned(_ id: TaskID) {
        let planning = environment.planning
        guard let day = planning.plannedDay(of: id) else { return }
        AccessibilityNotification.Announcement(
            SearchTaskMenu.plannedAnnouncement(day: day, today: planning.today, calendar: calendar)).post()
    }

    /// "Fokus starten" from a VoiceOver action: closes the sheet, then asks for the start like the menu button does
    /// (start sheet, or an immediate start when "Dauer beim Start fragen" is off).
    private func startFocus(_ item: TaskItem) {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            await environment.focus.requestStart(task: item, block: nil)
        }
    }

    /// "Warte auf …" and "Vermerk bearbeiten …": closes the sheet, then the sheet of the mark follows.
    private func requestWaiting(_ item: TaskItem) {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            environment.waiting.requestSheet(for: item)
        }
    }

    /// "Im Ordner zeigen": the list of the note in "Aufgaben"; a note without a folder lies in "Notizen".
    private func showNoteFolder(_ note: NoteSearchItem) {
        // A day that only has gratitude lies in "Tagesstart".
        if note.routineDay != nil, let folder = environment.notes.folder(role: .morningRoutine) {
            onShowNoteFolder(.folder(folder.id))
            return
        }
        onShowNoteFolder(environment.notesScope(ofNote: note.id))
    }

    /// A note opens in its own sheet; a day that only has gratitude has no note, its page opens in "Aufgaben".
    private func open(_ note: NoteSearchItem) {
        if let day = note.routineDay { onShowMorningDay(day) } else { openNote = NoteTarget(id: note.id) }
    }

    private func reopen(_ task: TaskItem) {
        Task {
            await environment.taskList.reopen(task)
            await model.refresh()
        }
    }

    private func setDeadline(_ event: CalendarEvent, marked: Bool) {
        guard let resolved = environment.planning.resolveEvent(matching: event) else {
            notice = String(localized: "Der Termin wurde geändert.")
            return
        }
        Task {
            if marked {
                await environment.planning.unmarkDeadline(resolved, undo: environment.undo) { [weak model] in
                    await model?.refresh()
                }
            } else {
                await environment.planning.markDeadline(resolved, series: false)
            }
            await model.refresh()
        }
    }

    // MARK: Header

    private func header(_ reader: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondaryText).accessibilityHidden(true)
                    }
                    TextField(form: "Suchen", text: $model.text)
                        .focused($fieldFocused)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.search)
                        .onSubmit { fieldFocused = false }
                    if !model.text.isEmpty {
                        Button { model.text = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondaryText)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Eingabe löschen")
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                if typeSize.isAccessibilitySize {
                    Button { dismiss() } label: {
                        Label("Abbrechen", systemImage: "chevron.down.circle")
                            .labelStyle(.iconOnly)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .minimumTapTarget()
                    }
                    .accessibilityShowsLargeContentViewer()
                } else {
                    Button("Abbrechen") { dismiss() }.fixedSize()
                }
            }
            filterMarks(reader)
        }
        .padding(.horizontal)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Color(.systemBackground))
        .keepsKeyboardOnTap()
    }

    /// A horizontal scroll view in a safe area inset can otherwise claim the entire results area.
    private var filterHeight: CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let font = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits)
        return max(44, ceil(font.lineHeight) + 12)
    }

    private func filterMarks(_ reader: ScrollViewProxy) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    marks(compact: false)
                    marks(compact: true)
                    ScrollView(.horizontal, showsIndicators: false) { marks(compact: true) }
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                }
                .frame(maxWidth: .infinity, minHeight: filterHeight, maxHeight: filterHeight, alignment: .leading)
                if model.results.sections.count > 1 { jumpMenu(reader) }
            }
            if model.filter != .events {
                Toggle("Erledigte einbeziehen", isOn: $model.includeCompleted)
                    .font(.subheadline)
            }
        }
    }

    private func jumpMenu(_ reader: ScrollViewProxy) -> some View {
        Menu {
            ForEach(model.results.sections, id: \.kind) { section in
                Button(SearchTexts.header(section.kind, count: section.rows.count)) {
                    fieldFocused = false
                    withAnimation { reader.scrollTo(section.kind, anchor: .top) }
                }
            }
        } label: {
            Label("Zu Treffern springen", systemImage: "list.bullet.indent")
                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
        }
    }

    private func marks(compact: Bool) -> some View {
        HStack(spacing: compact ? 4 : 8) {
            ForEach(SearchFilter.allCases, id: \.self) { filter in
                markButton(filter, compact: compact)
            }
        }
        .fixedSize()
    }

    private func markButton(_ filter: SearchFilter, compact: Bool) -> some View {
        let title = Self.title(of: filter)
        let isSelected = model.filter == filter
        return Button { model.filter = filter } label: {
            WrappingTextLabel(text: title, style: compact ? .caption1 : .subheadline, compact: true, bold: isSelected)
                .fixedSize()
                .padding(.horizontal, compact ? 7 : 14)
                .frame(minWidth: 44, minHeight: filterHeight)
                .background(isSelected ? Color.accentColor.opacity(0.16) : Color(.secondarySystemBackground), in: Capsule())
                .overlay {
                    if isSelected { Capsule().strokeBorder(Color.accentColor, lineWidth: 1.5) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer { Text(title) }
    }

    static func title(of filter: SearchFilter) -> String {
        switch filter {
        case .all: String(localized: "Alle")
        case .events: String(localized: "Termine")
        case .tasks: String(localized: "Aufgaben")
        }
    }

    // MARK: States

    private var introduction: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Durchsucht Termine, Aufgaben, Notizen und die Einkaufsliste.")
                DisclosureGroup("Weitere Quellen") {
                    if environment.modules.isEnabled(.books) {
                        Text("Buch- und Kapiteltitel werden auf diesem Gerät durchsucht. PDF-Inhalte bleiben außen vor.")
                    }
                    if model.hasJira {
                        Text("Die Suche nach Jira-Projekten, Boards und Filtern bleibt auf dem Gerät. Eine Online-Suche startest du für jeden Dienst einzeln.")
                    } else {
                        Text("Freunde, Einstellungen, Repositories und Projekte. GitHub wird nur auf Wunsch online durchsucht.")
                    }
                }
                Text(SearchTexts.footer(windowStart: model.windowStart, isExtended: false, calendar: calendar))
                    .font(.footnote).foregroundStyle(.secondaryText)
                if environment.gateway.calendarAccessState != .fullAccess {
                    Text("Kein Zugriff auf Kalender – Termine werden nicht durchsucht.")
                        .font(.footnote).foregroundStyle(.secondaryText)
                }
            }
            .listRowBackground(Color.clear)
        }
    }

    private var noResults: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                if model.filter == .events && model.eventState == .noAccess {
                    Text("Kalenderzugriff fehlt").font(.title2.bold())
                    Text("Termine konnten nicht durchsucht werden.")
                    Button("Zugriff prüfen") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }.buttonStyle(.borderedProminent)
                    Button("In allen Bereichen suchen") { model.filter = .all }.buttonStyle(.borderless)
                } else {
                    Text("Keine Treffer für „\(model.query?.text ?? "")“.").font(.title2.bold())
                    if model.filter == .all && model.eventState == .noAccess {
                        Label("Kein Zugriff auf Kalender – Termine werden nicht durchsucht.", systemImage: "calendar.badge.exclamationmark")
                            .font(.footnote).foregroundStyle(.secondaryText)
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
    }

    private var footerRow: some View {
        Section {
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if model.eventState != .noAccess, model.filter != .tasks {
                    Text(SearchTexts.footer(windowStart: model.windowStart,
                                            isExtended: model.windowStart != SearchWindow.initial(now: now, calendar: calendar).start,
                                            calendar: calendar))
                }
            }
            .foregroundStyle(.secondaryText)
        }
    }

    // MARK: Sections

    /// Kinds with hits, plus "Vergangene Termine" when only the row "Ältere Termine durchsuchen" is left to show.
    private var displayedKinds: [SearchSectionKind] {
        // The order is the one of the results: "Repositories & Projekte" leads when the query names a repository or project.
        model.results.sectionOrder.filter { kind in
            if model.results.sections.contains(where: { $0.kind == kind }) { return true }
            switch kind {
            case .githubTargets: return model.showsGitHubTargetRetry || model.isLoadingGitHubTargets
            case .pastEvents: return showsOlderEventsRow
            // The row "Auf GitHub suchen" lives in "Aufgaben", also without hits there.
            case .openTasks: return model.showsOnlineSearchRow || model.onlineState == .loading || model.showsJiraSearch
            // A finished search without a hit still says so.
            case .online: return model.onlineState == .loaded
            default: return false
            }
        }
    }

    private var showsOlderEventsRow: Bool {
        model.filter != .tasks && model.eventState == .loaded && model.canExtendWindow
    }

    /// At least one note is hidden by the lock right now.
    private var hasConcealedNotes: Bool {
        let store = environment.notes
        let lock = environment.noteLock
        guard lock.protection.isActive, !lock.isUnlocked else { return false }
        let privateFolderIDs = store.privateFolderIDs()
        return store.allNotes().contains { $0.deletedAt == nil && lock.isConcealed($0, privateFolderIDs: privateFolderIDs) }
    }

    @ViewBuilder private func sectionView(_ kind: SearchSectionKind) -> some View {
        let section = model.results.sections.first { $0.kind == kind }
        let rows = section.map { model.visibleRows(in: $0) } ?? []
        Section {
            ForEach(rows) { row in
                rowView(row)
                    .groupedListRow()
            }
            if let section, model.hiddenCount(in: section) > 0 {
                Button { model.showMore(kind) } label: {
                    Text("Weitere \(min(SearchModel.pageSize, model.hiddenCount(in: section))) zeigen")
                }
            }
            if kind == .githubTargets {
                if model.showsGitHubTargetRetry {
                    Text("Repositories und Projekte konnten nicht geladen werden.").foregroundStyle(.secondaryText)
                    Button("Erneut laden", systemImage: "arrow.clockwise") { model.retryGitHubTargets() }
                } else if model.isLoadingGitHubTargets {
                    ProgressView("Wird geladen …")
                }
            }
            if kind == .online, model.onlineState == .loaded, section == nil {
                Text("Keine weiteren Treffer auf GitHub.").foregroundStyle(.secondaryText)
            }
            if kind == .openTasks {
                if model.onlineState == .loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("GitHub wird durchsucht …").foregroundStyle(.secondaryText)
                    }
                    .accessibilityElement(children: .combine)
                } else if model.showsOnlineSearchRow {
                    SearchOnlineAskRow(state: model.onlineState) { Task { await searchOnline() } }
                }
                if model.showsJiraSearch { JiraSearchAction(model: model) }
            }
            if kind == .pastEvents, showsOlderEventsRow {
                Button { Task { await model.extendWindow() } } label: {
                    HStack {
                        Text(SearchTexts.olderEventsRow(before: model.windowStart, calendar: calendar))
                        if model.isExtendingWindow { Spacer(); ProgressView() }
                    }
                }
                .disabled(model.isExtendingWindow)
            }
        } header: {
            Text(SearchTexts.header(kind, count: section?.rows.count))
                .accessibilityLabel(SearchTexts.headerAccessibility(kind, count: section?.rows.count))
                .accessibilityAddTraits(.isHeader)
                .foregroundStyle(.secondaryText)
        } footer: {
            sectionFooter(kind).foregroundStyle(.secondaryText)
        }
    }

    @ViewBuilder private func sectionFooter(_ kind: SearchSectionKind) -> some View {
        switch kind {
        case .openTasks:
            if case .offline(let since, _) = environment.taskList.sourceStates[.jira] {
                Text("Jira: Stand von \(DateText.time(since, calendar: calendar))")
            }
            if case .offline(let since, _) = environment.taskList.sourceStates[.github] {
                Text("GitHub: Stand von \(DateText.time(since, calendar: calendar))")
            }
        case .completedTasks:
            if model.hasJira { Text("Geschlossene Vorgänge findest du in der Online-Suche des jeweiligen Dienstes.") }
            else { Text("Geschlossene Issues findet nur die GitHub-Suche.") }
        case .online:
            Text("Online-Treffer öffnen sich auf GitHub. In Tagwerk kannst du offene Issues aus deinen ausgewählten Projekten bearbeiten, die dir oder noch niemandem zugewiesen sind.")
        default:
            EmptyView()
        }
    }

    // MARK: Rows

    @ViewBuilder private func rowView(_ row: SearchRow) -> some View {
        switch row {
        case .event(let eventRow, let match):
            let event = eventRow.event
            let link = EventWebLink(event.url)
            SearchEventRow(row: eventRow, match: match, calendarName: model.calendarName(of: event),
                           isDeadline: model.deadlineEventIDs.contains(event.id),
                           isPast: EventSeriesGrouping.isPast(event, now: now, calendar: calendar),
                           now: now, calendar: calendar,
                           // A time block is recognised by its link in the URL: the search knows no plan of the day.
                           reminderMark: environment.planning.reminderMark(for: event, taskID: event.url.flatMap(TaskLinkURL.parse)))
                .onTapGesture { open(event) }
                .contextMenu { eventMenu(event, link: link) }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: Text("Öffnen")) { open(event) }
                .accessibilityAction(named: Text("Im Plan zeigen")) { showInPlan(event) }
                .accessibilityActions { eventLinkActions(event, link: link) }
        case .task(let item, let match):
            SearchTaskRow(item: item, match: match, now: now, calendar: calendar,
                          isReadOnly: environment.taskList.sourceStates[item.id.source]?.isOffline == true,
                          reminderMark: environment.taskList.reminderMarks[item.id.key],
                          waiting: environment.taskList.waitingBadge(for: item), onOpen: { open(item) }) { complete(item) }
                .contextMenu { taskMenu(item) }
                .modifier(SearchTaskAccessibilityActions(entries: taskMenuEntries(item).filter { $0 != .complete },
                                                         isPlanned: model.plannedTaskIDs.contains(item.id),
                                                         isFocusRunning: environment.focus.isRunning,
                                                         actions: taskMenuActions(item)))
        case .completed(let group, let match):
            let item = group.latest.item
            SearchCompletedRow(group: group, match: match, now: now, calendar: calendar)
                .onTapGesture { open(item) }
                .contextMenu {
                    Button("Öffnen", systemImage: "chevron.right") { open(item) }
                    Button("Wieder öffnen", systemImage: "arrow.uturn.backward") { reopen(item) }
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: Text("Öffnen")) { open(item) }
                .accessibilityAction(named: Text("Wieder öffnen")) { reopen(item) }
        case .online(let issue):
            SearchOnlineRow(issue: issue, now: now, calendar: calendar)
                .onTapGesture { openURL(issue.url) }
                .contextMenu {
                    Button("Auf GitHub öffnen", systemImage: "arrow.up.right.square") { openURL(issue.url) }
                    Button("Link kopieren", systemImage: "link") { UIPasteboard.general.url = issue.url }
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: Text("Auf GitHub öffnen")) { openURL(issue.url) }
                .accessibilityAction(named: Text("Link kopieren")) { UIPasteboard.general.url = issue.url }
        case .note(let note, let match):
            SearchNoteRow(note: note, match: match, calendar: calendar)
                .onTapGesture { open(note) }
                .contextMenu {
                    Button("Öffnen", systemImage: "chevron.right") { open(note) }
                    Button("Im Ordner zeigen", systemImage: "folder") { showNoteFolder(note) }
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(named: Text("Öffnen")) { open(note) }
                .accessibilityAction(named: Text("Im Ordner zeigen")) { showNoteFolder(note) }
        case .book(let item, let match):
            if environment.modules.isEnabled(.books) {
                Button {
                    guard environment.books.book(item.bookID)?.searchItems.contains(item) == true else {
                        model.protectionChanged()
                        return
                    }
                    openBook = item
                } label: {
                    SearchBookLabel(item: item, ranges: match.titleRanges)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(item.chapterID == nil ? "search.book" : "search.chapter")
            }
        case .friend(let item, let match):
            SearchFriendRow(item: item, titleRanges: match.titleRanges)
                .onTapGesture { onShowFriend(item) }
                .accessibilityIdentifier(AccessibilityID.FriendsSearch.hit(item.name))
                .accessibilityAddTraits(.isButton)
        case .setting(let item):
            SearchSettingRow(item: item)
                .onTapGesture { onShowSetting(item.id) }
                .accessibilityAddTraits(.isButton)
        case .githubTarget(let item):
            let destination = NewTaskDestination(reference: item.progressReference)
            SearchGitHubTargetRow(item: item, titleRanges: model.query?.ranges(in: item.title) ?? [])
                .onTapGesture { onShowGitHubTarget(item) }
                .modifier(SearchNewIssueEntry(name: destination.isAvailable(in: environment.taskList) ? destination.actionName : nil) {
                    newIssueFor = destination
                })
                .accessibilityIdentifier(item.kind == .repository ? AccessibilityID.Search.repositoryHit(item.targetID)
                                                                   : AccessibilityID.Search.projectHit(item.title))
                .accessibilityAddTraits(.isButton)
        case .shopping(let item, let match):
            SearchShoppingRow(item: item, match: match, isBusy: model.isCheckingOffShopping,
                              onCheckOff: { checkOff(item) }, onOpen: { showsShopping = true })
        }
    }

    @ViewBuilder private func eventLinkActions(_ event: CalendarEvent, link: EventWebLink?) -> some View {
        if let link {
            Button("Link öffnen · \(link.host)", systemImage: "arrow.up.right.square") {
                if let url = confirmedURL(for: event, link: link) { openURL(url) }
            }
            Button("Link kopieren · \(link.host)", systemImage: "doc.on.doc") {
                guard let url = confirmedURL(for: event, link: link) else { return }
                UIPasteboard.general.url = url
                AccessibilityNotification.Announcement(String(localized: "Link kopiert")).post()
            }
        }
    }

    private func confirmedURL(for event: CalendarEvent, link: EventWebLink) -> URL? {
        let current = environment.planning.resolveEvent(matching: event)
        guard let url = link.confirmedURL(matching: current?.url) else {
            notice = String(localized: "Der Termin wurde geändert.")
            Task { await model.refresh() }
            return nil
        }
        return url
    }

    @ViewBuilder private func eventMenu(_ event: CalendarEvent, link: EventWebLink?) -> some View {
        Button("Öffnen", systemImage: "chevron.right") { open(event) }
        Button("Im Plan zeigen", systemImage: "calendar") { showInPlan(event) }
        eventLinkActions(event, link: link)
        // The deadline entries need the event as "Planen" knows it.
        if let resolved = environment.planning.resolveEvent(matching: event), !environment.planning.isInDeadlineCalendar(resolved) {
            if environment.planning.isMarkedDeadline(resolved) {
                if !environment.planning.needsUnmarkConfirmation(resolved) {
                    Button("Markierung entfernen", systemImage: "flag.slash", role: .destructive) { setDeadline(event, marked: true) }
                }
            } else {
                Button("Als Deadline markieren", systemImage: "flag") { setDeadline(event, marked: false) }
            }
        }
    }

    private func taskMenuEntries(_ item: TaskItem) -> [SearchTaskMenu.Entry] {
        SearchTaskMenu.entries(for: item, isPlanned: model.plannedTaskIDs.contains(item.id),
                               isOffline: environment.taskList.sourceStates[item.id.source]?.isOffline == true,
                               waitingState: environment.taskList.waitingState(of: item),
                               isRecurring: environment.waiting.isRecurring(item))
    }

    private func taskMenuActions(_ item: TaskItem) -> SearchTaskMenuActions {
        SearchTaskMenuActions(
            open: { open(item) },
            show: { showTask(item) },
            plan: { option in plan(item) { await environment.planning.plan(item.id, option: option) } },
            planOnDate: { planningDateFor = item },
            waiting: { requestWaiting(item) },
            startFocus: { startFocus(item) },
            openRemote: { if let url = item.url { openURL(url) } },
            complete: { complete(item) })
    }

    @ViewBuilder private func taskMenu(_ item: TaskItem) -> some View {
        SearchTaskMenuContent(item: item, entries: taskMenuEntries(item), actions: taskMenuActions(item))
    }
}

/// "Issue anlegen" / "Aufgabe anlegen" of a hit among the repositories and projects: an entry of the context menu and an action of
/// VoiceOver with the same name, and no button in the row. Offered only while `name` is set (the source cannot take a task otherwise);
/// without it the row has neither a menu nor the action.
struct SearchNewIssueEntry: ViewModifier {
    let name: String?
    let action: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if let name {
            content
                .contextMenu { Button(name, systemImage: "plus.circle", action: action) }
                .accessibilityAction(named: Text(name), action)
        } else {
            content
        }
    }
}
