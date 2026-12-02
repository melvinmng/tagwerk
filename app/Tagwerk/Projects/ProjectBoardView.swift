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
        .refreshable { await store.load(reference, force: true) }
        .task { await store.load(reference) }
        // The first column with cards is chosen once; later moves must not make the page jump to another column.
        .onChange(of: state.load != nil, initial: true) { _, hasLoad in
            guard hasLoad, selected == nil, let load = store.facts(of: reference) else { return }
            selected = ProjectBoardTexts.initialColumn(ProjectBoardRules.columns(facts: load.facts, layout: load.layout))
        }
    }

    private var retryButton: some View {
        Button("Erneut laden") { Task { await store.load(reference, force: true) } }
            .accessibilityIdentifier(AccessibilityID.ProjectProgress.retry)
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ load: ProjectFactsLoad, state: ProjectProgressStore.LoadState) -> some View {
        let layout = load.layout
        let columns = ProjectBoardRules.columns(facts: load.facts, layout: layout)
        let fieldName = ProjectBoardTexts.fieldName(of: layout)
        let key = ProjectBoardTexts.shownColumn(selected: selected, in: columns)
        let notes = ProjectBoardTexts.notes(layout: layout, kind: reference.kind,
                                            hiddenNotPlanned: ProjectBoardRules.hiddenNotPlanned(facts: load.facts, layout: layout))
        List {
            if case .failed(let failure, _) = state {
                Section {
                    Text(ProjectBoardTexts.staleNote(failure, isGitHub: reference.kind.isGitHub)).foregroundStyle(.orangeText)
                    retryButton
                }
            }
            if !notes.leading.isEmpty { noteSection(notes.leading) }
            if let column = columns.first(where: { $0.key == key }) {
                cards(of: column, fieldName: fieldName, layout: layout)
            }
            Section {
                ForEach(notes.trailing, id: \.self) { note($0) }
                Text("Stand: \(load.fetchedAt.formatted(date: .abbreviated, time: .shortened))")
            }
            .font(.footnote).foregroundStyle(.secondaryText)
            .listRowBackground(Color.clear)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let key {
                ProjectBoardColumnBar(columns: columns, fieldName: fieldName, selection: Binding(get: { key }, set: { selected = $0 }))
                    .padding(.vertical, 4)
                    // Cards that scroll under the bar must not show through it.
                    .frame(maxWidth: .infinity)
                    .background(Color(.systemGroupedBackground))
            }
        }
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
    private func cards(of column: ProjectBoardColumn, fieldName: String?, layout: ProjectBoardLayout) -> some View {
        let title = ProjectBoardTexts.columnTitle(column, fieldName: fieldName)
        if column.count == 0 {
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
            let shown = shownClosed[column.id] ?? ProjectBoardRules.closedPageSize
            Section {
                ForEach(column.open) { card($0, column: title, layout: layout) }
                ForEach(column.closed.prefix(shown)) { card($0, column: title, layout: layout) }
                if column.closed.count > shown {
                    Button("Weitere zeigen") { shownClosed[column.id] = shown + ProjectBoardRules.closedPageSize }
                        .accessibilityIdentifier(AccessibilityID.ProjectBoard.showMore)
                }
            }
        }
    }

    private func card(_ fact: ProjectItemFact, column: String, layout: ProjectBoardLayout) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !fact.isOpen { Image(systemName: "checkmark").foregroundStyle(.secondaryText).accessibilityHidden(true) }
            Text(fact.title)
        }
        .accessibilityIdentifier(AccessibilityID.ProjectBoard.card(fact.title))
    }
}

extension ProjectProgressStore.LoadState {
    /// The state of a project whose items are read and current: only then cards of GitHub can be moved.
    var isLoaded: Bool {
        if case .loaded = self { true } else { false }
    }
}
