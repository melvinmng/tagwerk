import SwiftUI
import TagwerkCore

/// All projects at a glance (#332), with local search and filters for the source and service.
/// Opened from the row "Projektfortschritt" at the head of "Aufgaben".
struct ProjectProgressOverviewView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var filter = ProjectSourceFilter.all
    @State private var service: TaskSource?
    @State private var searchText = ""

    private var store: ProjectProgressStore { environment.projectProgress }
    private var calendar: Calendar { environment.planning.calendar }
    private var now: Date { UITestMode.now() }

    /// One row of the overview: the project and what is known of it.
    private struct Row: Identifiable {
        var reference: ProjectProgressReference
        var state: ProjectProgressStore.LoadState
        var summary: ProjectSummary?
        var id: String { reference.key }
    }

    private func rows(for references: [ProjectProgressReference]) -> [Row] {
        let now = self.now
        let calendar = self.calendar
        return references.map { reference in
            let state = store.state(of: reference)
            let summary = state.load.map {
                ProjectProgress.summary(facts: $0.facts, period: .fourWeeks, now: now, calendar: calendar)
            }
            return Row(reference: reference, state: state, summary: summary)
        }
    }

    var body: some View {
        let catalog = store.catalog
        let selection = ProjectOverviewFilter(source: filter, service: service, searchText: searchText)
        let rows = self.rows(for: selection.matchingReferences(in: catalog))
        List {
            if store.isCatalogLoaded && catalog.references.isEmpty && selection.query.isEmpty {
                emptyState
            } else {
                Section {
                    if typeSize.isAccessibilitySize {
                        FormChoiceRow(title: "Quelle", selection: $filter, options: ProjectSourceFilter.allCases,
                                      name: { String(localized: $0.title) })
                            .accessibilityIdentifier(AccessibilityID.ProjectProgress.sourceFilter)
                    } else {
                        Picker("Quelle", selection: $filter) {
                            ForEach(ProjectSourceFilter.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier(AccessibilityID.ProjectProgress.sourceFilter)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }
                if selection.offersServicePicker(in: catalog) {
                    Picker("Dienst", selection: $service) {
                        Text("Beide Dienste").tag(TaskSource?.none)
                        Text("GitHub").tag(Optional(TaskSource.github))
                        Text("Jira").tag(Optional(TaskSource.jira))
                    }
                }
                if rows.contains(where: { $0.summary != nil }) { headerSection(rows) }
                rowSection(title: "Zuletzt bewegt", rows: sorted(rows.filter { isActive($0) }))
                rowSection(title: "Länger nicht bewegt", rows: sorted(rows.filter { isQuiet($0) }))
                rowSection(title: "Noch nicht geladen", rows: rows.filter { $0.summary == nil })
                if rows.isEmpty && store.isCatalogLoaded {
                    if selection.query.isEmpty {
                        Text("Keine Projekte in dieser Quelle.").foregroundStyle(.secondaryText)
                    } else {
                        ContentUnavailableView.search(text: selection.query)
                            .listRowBackground(Color.clear)
                    }
                }
                footer(rows)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .adaptiveListSearch(text: $searchText, prompt: Text("Nach Namen suchen"))
        .navigationTitle("Projektfortschritt")
        .navigationBarTitleDisplayMode(typeSize >= .xxLarge ? .inline : .automatic)
        .toolbarBackground(.visible, for: .navigationBar)
        .refreshable { await store.loadAll(force: true) }
        .task { await store.loadAll() }
    }

    // MARK: Sections

    private func isActive(_ row: Row) -> Bool {
        guard let trend = row.summary?.trend else { return false }
        switch trend {
        case .advancing, .growingBacklog, .steady: return true
        case .empty, .finished, .resting: return false
        }
    }

    private func isQuiet(_ row: Row) -> Bool { row.summary != nil && !isActive(row) }

    /// Newest movement first; projects without a known date last.
    private func sorted(_ rows: [Row]) -> [Row] {
        rows.sorted {
            switch ($0.summary?.lastMovement, $1.summary?.lastMovement) {
            case let (left?, right?) where left != right: left > right
            case (_?, nil): true
            case (nil, _?): false
            default: $0.reference.title.localizedStandardCompare($1.reference.title) == .orderedAscending
            }
        }
    }

    private func headerSection(_ rows: [Row]) -> some View {
        let loaded = rows.compactMap { row in row.state.load?.facts }
        let since = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let counts = ProjectProgress.counts(facts: loaded, since: since, until: now.addingTimeInterval(1))
        let resting = rows.filter { $0.summary.map { ProjectProgressTexts.isResting($0.trend) } ?? false }.count
        return Section {
            ProjectFigures(completed: counts.completed, created: counts.created, resting: resting)
                .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func rowSection(title: LocalizedStringResource, rows: [Row]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    NavigationLink(value: TasksDestination.projectProgress(row.reference)) { rowLabel(row) }
                        .accessibilityIdentifier(AccessibilityID.ProjectProgress.row(row.reference.title))
                }
            } header: {
                ProgressSectionHeader(title: title)
            }
        }
    }

    private func rowLabel(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.reference.title).font(.body.weight(.semibold))
            let source = ProjectProgressTexts.sourceLabel(row.reference.kind)
            if source != row.reference.title {
                ProjectIndicator(title: source, symbol: ProjectProgressTexts.sourceSymbol(row.reference.kind), style: .caption1)
            }
            if let summary = row.summary {
                Text(ProjectProgressTexts.countsText(summary)).font(.subheadline)
                ProgressView(value: summary.completedShare).accessibilityHidden(true)
                ProjectIndicator(title: ProjectProgressTexts.trendText(summary.trend),
                                 symbol: ProjectProgressTexts.trendSymbol(summary.trend),
                                 color: ProjectProgressTexts.isResting(summary.trend) ? .orangeText : .primary)
                Text(ProjectProgressTexts.movementText(summary.lastMovement, now: now, calendar: calendar))
                    .font(.caption).foregroundStyle(.secondaryText)
                if case .failed(let failure, _) = row.state {
                    Text(ProjectProgressTexts.failureText(failure)).font(.caption).foregroundStyle(.orangeText)
                }
            } else {
                switch row.state {
                case .failed(let failure, _):
                    Text(ProjectProgressTexts.failureText(failure)).font(.subheadline).foregroundStyle(.orangeText)
                default:
                    ProgressView("Wird geladen …").font(.subheadline)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func footer(_ rows: [Row]) -> some View {
        let kinds = Set(rows.map(\.reference.kind))
        let truncated = rows.filter { $0.state.load?.isTruncated == true }.map(\.reference.title)
        Section {
            if filter.includes(.gitHubProject) && !store.catalog.gitHubConnected && !store.catalog.jiraConnected {
                note(ProjectProgressTexts.failureText(.notConnected))
            }
            if filter.includes(.remindersList) && !store.catalog.remindersAccess {
                note(ProjectProgressTexts.failureText(.noAccess))
            }
            if kinds.contains(.remindersList) {
                note(String(localized: "Gelöschte Erinnerungen fehlen im Verlauf, wiederkehrende zählen als eine offene Aufgabe."))
            }
            if kinds.contains(.jira) {
                note(String(localized: "Bei Jira zählen alle sichtbaren Vorgänge der jeweiligen Auswahl."))
            }
            if kinds.contains(.gitHubProject) || kinds.contains(.gitHubRepository) {
                note(String(localized: "Bei GitHub zählen alle Issues des Projekts, auch die anderer Personen."))
            }
            ForEach(truncated, id: \.self) { title in
                note(String(localized: "Bei „\(title)“ wurden nicht alle Einträge geladen."))
            }
        }
        .listRowBackground(Color.clear)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.secondaryText)
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Noch keine Projekte", systemImage: "chart.line.uptrend.xyaxis")
        } description: {
            Text("Verbinde GitHub oder Jira oder erlaube Erinnerungen unter Einstellungen.")
        } actions: {
            Button("Einstellungen öffnen") { environment.requestedTab = 2 }
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
    }
}

struct ProjectOverviewFilter {
    private let source: ProjectSourceFilter
    private let service: TaskSource?
    let query: String

    init(source: ProjectSourceFilter, service: TaskSource?, searchText: String) {
        self.source = source
        self.service = service
        query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func offersServicePicker(in catalog: ProjectCatalog) -> Bool {
        source == .remote && catalog.jiraConnected && catalog.gitHubConnected
    }

    func matchingReferences(in catalog: ProjectCatalog) -> [ProjectProgressReference] {
        let selectedService = offersServicePicker(in: catalog) ? service : nil
        let terms = query.split(whereSeparator: \.isWhitespace).map { SearchText.fold(String($0)) }
        return catalog.references.filter { reference in
            guard source.includes(reference.kind),
                  selectedService == nil || selectedService == reference.kind.taskSource else { return false }
            guard !terms.isEmpty else { return true }
            // Only a repository's identifier is a user-facing name (owner/repository).
            let name = reference.kind == .gitHubRepository ? reference.title + " " + reference.id : reference.title
            let folded = SearchText.fold(name)
            return terms.allSatisfy { folded.contains($0) }
        }
    }
}

/// The title of a section of the project progress in the primary text colour: the grey of the system header only nearly reaches the
/// contrast the audit asks for.
struct ProgressSectionHeader: View {
    let title: LocalizedStringResource

    var body: some View {
        WrappingTextLabel(text: String(localized: title), style: .subheadline, bold: true)
            .accessibilityAddTraits(.isHeader)
    }
}
