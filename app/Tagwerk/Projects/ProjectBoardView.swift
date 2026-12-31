import SwiftUI
import TagwerkCore

/// The board of one project (#355), variant C: the bar of the columns at the top and the cards of the chosen column below. It loads
/// its data from the reference alone, so it can be pushed from the project page with `TasksDestination.projectBoard`.
struct ProjectBoardView: View {
    let reference: ProjectProgressReference

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The column the user chose; `nil` until the first state arrives (then the first column with cards is chosen once).
    @State private var selected: ProjectBoardColumn.Key?
    /// How many closed cards each column shows (rule 7), by the id of the column.
    @State private var shownClosed: [String: Int] = [:]
    @State private var query = ""
    /// The task whose editor is open, and the containers the editor offers (like the search reads them).
    @State private var editing: TaskItem?
    @State private var editingContainers: [TaskContainer] = []
    /// The state of the store when the editor opened (`ProjectProgressStore.editMark`).
    @State private var editingMark: ProjectProgressStore.EditMark?
    @Environment(\.openURL) private var openURL
    /// The reason a card was not moved, shown in an alert.
    @State private var failureText: String?

    private var store: ProjectProgressStore { environment.projectProgress }
    private var calendar: Calendar { environment.planning.calendar }
    private var now: Date { UITestMode.now() }

    var body: some View {
        let state = store.state(of: reference)
        Group {
            if let load = state.load {
                content(load, state: state)
            } else if case .failed(let failure, _) = state {
                // Nothing was ever stored for this project (Z2).
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(ProjectBoardTexts.notLoadedTitle).font(.headline)
                            Text(ProjectBoardTexts.unloadedText(failure)).foregroundStyle(.orangeText)
                        }
                        retryButton
                    }
                }
            } else {
                List { Section { ProgressView("Wird geladen …") } }
            }
        }
        .navigationTitle(ProjectBoardTexts.title)
        .navigationBarTitleDisplayMode(.inline)
        // What the editor changed (the due date, the state) shows on the board after it closes. A completion or reopening has caused a
        // reading of the project already (`reloadAfterEditing`).
        .sheet(item: $editing, onDismiss: { [editingMark] in
            Task {
                if let editingMark { await store.reloadAfterEditing(reference, since: editingMark) } else { await store.load(reference, force: true) }
            }
        }) { item in
            AppTaskEditorSheet(item: item, measuresUsage: true, containers: editingContainers, allowsComments: true, respectsOffline: true)
        }
        .alert(ProjectBoardTexts.moveFailedTitle, isPresented: Binding(get: { failureText != nil }, set: { if !$0 { failureText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failureText ?? "")
        }
        .refreshable { await store.load(reference, force: true) }
        .task { await store.load(reference) }
        // The first column with cards is chosen once; later moves must not make the page jump to another column.
        .onChange(of: state.load != nil, initial: true) { _, hasLoad in
            guard hasLoad, selected == nil, let load = store.facts(of: reference) else { return }
            selected = ProjectBoardTexts.initialColumn(ProjectBoardRules.columns(facts: load.facts, layout: load.layout))
        }
    }

    private var retryButton: some View {
        ProjectReloadButton { Task { await store.load(reference, force: true) } }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ load: ProjectFactsLoad, state: ProjectProgressStore.LoadState) -> some View {
        let layout = load.layout
        let columns = ProjectBoardRules.columns(facts: load.facts, layout: layout)
        let fieldName = ProjectBoardTexts.fieldName(of: layout)
        let key = ProjectBoardTexts.shownColumn(selected: selected, in: columns)
        let notes = ProjectBoardTexts.notes(layout: layout, kind: reference.kind,
                                            hiddenNotPlanned: ProjectBoardRules.hiddenNotPlanned(facts: load.facts, layout: layout),
                                            truncatedProject: load.isTruncated ? reference.title : nil)
        List {
            if case .failed(let failure, _) = state {
                Section {
                    Text(ProjectBoardTexts.staleNote(failure, isRemote: reference.kind.taskSource.isRemote)).foregroundStyle(.orangeText)
                    retryButton
                }
            }
            if !notes.leading.isEmpty { noteSection(notes.leading) }
            if let column = columns.first(where: { $0.key == key }) {
                cards(of: column, columns: columns, fieldName: fieldName, layout: layout)
            }
            Section {
                ForEach(notes.trailing, id: \.self) { note($0) }
                Text("Stand: \(load.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
            }
            .font(.footnote).foregroundStyle(.secondaryText)
            .listRowBackground(Color.clear)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                if case .failed = state {
                    EmptyView()
                } else {
                    TimelineView(.everyMinute) { tick in
                        if tick.date.timeIntervalSince(load.fetchedAt) >= 3600 {
                            HStack {
                                Image(systemName: "clock")
                                    .foregroundStyle(.secondaryText)
                                    .accessibilityHidden(true)
                                let age = load.fetchedAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
                                WrappingTextLabel(text: age, style: .subheadline, color: UIColor(Color.secondaryText),
                                                  compact: true)
                                Spacer()
                                ProjectReloadButton(compact: true) {
                                    Task { await store.load(reference, force: true) }
                                }
                                .layoutPriority(1)
                            }
                            .font(.subheadline)
                            .padding(.horizontal)
                            .background(Color(.systemGroupedBackground))
                        }
                    }
                }
                if let key {
                    ProjectBoardColumnBar(columns: columns, fieldName: fieldName, selection: Binding(get: { key }, set: { selected = $0 }),
                                      onDrop: { target, texts in drop(texts, onto: target, columns: columns, fieldName: fieldName, layout: layout) })
                    .padding(.vertical, 4)
                    // Cards that scroll under the bar must not show through it.
                    .frame(maxWidth: .infinity)
                    .background(Color(.systemGroupedBackground))
                }
            }
        }
        .adaptiveListSearch(text: $query, prompt: Text("Titel, #123, @login, owner/repo"))
    }

    private func noteSection(_ notes: [String]) -> some View {
        Section {
            ForEach(notes, id: \.self) { note($0) }
        }
        .font(.footnote).foregroundStyle(.secondaryText)
        .listRowBackground(Color.clear)
    }

    private func note(_ text: String) -> some View {
        Text(text).accessibilityIdentifier(AccessibilityID.ProjectBoard.note)
    }

    // MARK: Cards

    @ViewBuilder
    private func cards(of column: ProjectBoardColumn, columns: [ProjectBoardColumn], fieldName: String?, layout: ProjectBoardLayout) -> some View {
        let title = ProjectBoardTexts.columnTitle(column, fieldName: fieldName)
        let shown = shownClosed[column.id] ?? ProjectBoardRules.closedPageSize
        let results = ProjectBoardCardResults(column: column, query: query, closedLimit: shown)
        if results.isFiltering && results.cards.isEmpty {
            Section {
                Text("Keine Karten gefunden.").font(.headline)
            }
        } else if column.count == 0 {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ProjectBoardTexts.noCards(in: title)).font(.headline)
                    if let hint = ProjectBoardTexts.emptyColumnHint(canMove: layout.canMove && store.state(of: reference).isLoaded,
                                                                    isAccessibilitySize: typeSize.isAccessibilitySize) {
                        Text(hint).font(.subheadline).foregroundStyle(.secondaryText)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(AccessibilityID.ProjectBoard.emptyColumn)
            }
        } else {
            Section {
                ForEach(results.cards) { card($0, column: title, columns: columns, fieldName: fieldName, layout: layout) }
                if results.hasMore {
                    Button("Weitere zeigen") { shownClosed[column.id] = shown + ProjectBoardRules.closedPageSize }
                        .accessibilityIdentifier(AccessibilityID.ProjectBoard.showMore)
                }
            }
        }
    }

    private func card(_ fact: ProjectItemFact, column: String, columns: [ProjectBoardColumn], fieldName: String?,
                      layout: ProjectBoardLayout) -> some View {
        ProjectBoardCard(fact: fact, source: reference.kind.taskSource, layout: layout, column: column,
                         now: now, calendar: calendar, onOpen: opener(for: fact),
                         moveEntries: moveEntries(for: fact, columns: columns, fieldName: fieldName, layout: layout),
                         isMoving: store.movingIDs.contains(TaskID(source: reference.kind.taskSource, rawValue: fact.id)),
                         onMove: { move(fact, to: $0, columns: columns, fieldName: fieldName, layout: layout) },
                         dragPayload: typeSize.isAccessibilitySize || !canDrag(fact, columns: columns)
                             ? nil : ProjectBoardDrag.payload(projectKey: reference.key, factID: fact.id))
    }

    // MARK: Moving

    /// The menu of a card: the columns it can go to and its own column. Empty when the store would refuse the move.
    private func moveEntries(for fact: ProjectItemFact, columns: [ProjectBoardColumn], fieldName: String?,
                             layout: ProjectBoardLayout) -> [ProjectBoardCard.MoveEntry] {
        let targets = store.moveTargets(for: fact, in: reference, columns: columns)
        guard !targets.isEmpty else { return [] }
        let current = ProjectBoardRules.key(of: fact, layout: layout)
        return columns.filter { targets.contains($0.key) || $0.key == current }.map {
            ProjectBoardCard.MoveEntry(key: $0.key, title: ProjectBoardTexts.columnTitle($0, fieldName: fieldName), isCurrent: $0.key == current)
        }
    }

    /// A card can be dragged while the store would take a move of it (rule 17).
    private func canDrag(_ fact: ProjectItemFact, columns: [ProjectBoardColumn]) -> Bool {
        !store.moveTargets(for: fact, in: reference, columns: columns).isEmpty
    }

    /// A card was dropped onto an entry of the bar: the same move as the menu makes, when the text is a card of this project and the
    /// store takes a move into that column.
    private func drop(_ texts: [String], onto key: ProjectBoardColumn.Key, columns: [ProjectBoardColumn], fieldName: String?,
                      layout: ProjectBoardLayout) -> Bool {
        guard let load = store.facts(of: reference),
              let fact = texts.lazy.compactMap({ ProjectBoardDrag.fact(from: $0, projectKey: reference.key, in: load.facts) }).first,
              store.moveTargets(for: fact, in: reference, columns: columns).contains(key) else { return false }
        move(fact, to: key, columns: columns, fieldName: fieldName, layout: layout)
        return true
    }

    /// Moves a card (rules 9 to 12): it changes its column at once; when the write fails it comes back and an alert says why, when it
    /// works VoiceOver says where it went. The names are read before the move, because the store changes the state and may load again.
    private func move(_ fact: ProjectItemFact, to key: ProjectBoardColumn.Key, columns: [ProjectBoardColumn], fieldName: String?,
                      layout: ProjectBoardLayout) {
        func title(_ key: ProjectBoardColumn.Key?) -> String {
            columns.first { $0.key == key }.map { ProjectBoardTexts.columnTitle($0, fieldName: fieldName) } ?? ""
        }
        let from = title(ProjectBoardRules.key(of: fact, layout: layout))
        let to = title(key)
        let stateChange = (try? ProjectBoardRules.move(fact, to: key, layout: layout))?.stateChange
        AppTelemetry.client.record(.projectsMove)
        let repository = fact.repository
        Task {
            if let failure = await store.move(fact, in: reference, to: key) {
                failureText = ProjectBoardTexts.failureText(failure, repository: repository, from: from, to: to)
            } else {
                AccessibilityNotification.Announcement(ProjectBoardTexts.moveAnnouncement(column: to, stateChange: stateChange)).post()
            }
        }
    }

    /// Tapping a card (rule 16, `ProjectBoardOpening`): a task Tagwerk has loaded opens in the editor like in the search; a completed
    /// card (also a completed GitHub issue, which the editor offers to open on GitHub) and a card without a link is read from its source
    /// and opens in the editor too, where it can be reopened; if it cannot be read (offline, gone), the link opens instead. Any other card
    /// with a link opens the issue on GitHub. `nil` when there is none of these.
    private func opener(for fact: ProjectItemFact) -> (() -> Void)? {
        let loaded = fact.taskKey.flatMap { key in environment.taskList.items.first { $0.id.key == key } }
        let action = ProjectBoardOpening.action(for: fact, kind: reference.kind, hasLoadedTask: loaded != nil,
                                                hasProvider: { environment.taskList.provider(for: $0) != nil })
        switch action {
        case .openLoaded:
            guard let loaded else { return nil }
            return { open(loaded) }
        case .fetch(let id, let fallback): return { openFetched(id, fallback: fallback) }
        case .openURL(let url): return { openURL(url) }
        case nil: return nil
        }
    }

    /// The completed tasks are not in the task list, so the source is asked for the task. A task that cannot be read opens its link, if
    /// the card has one, and otherwise nothing.
    private func openFetched(_ id: TaskID, fallback: URL?) {
        Task {
            if let item = try? await environment.taskList.provider(for: id.source)?.task(id: id) {
                open(item)
            } else if let fallback {
                openURL(fallback)
            }
        }
    }

    private func open(_ item: TaskItem) {
        Task {
            editingContainers = item.editableFields.contains(.container) ? await environment.taskList.containers(for: item.id.source) : []
            editingMark = store.editMark(of: reference, task: item.id.rawValue)
            editing = item
        }
    }
}

extension ProjectProgressStore.LoadState {
    /// The state of a project whose items are read and current: only then cards of GitHub can be moved.
    var isLoaded: Bool {
        if case .loaded = self { true } else { false }
    }
}
