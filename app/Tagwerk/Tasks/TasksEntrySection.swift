import RemindersKit
import SwiftUI
import TagwerkCore

/// What the shopping row at the head of "Aufgaben" shows.
enum ShoppingEntryState: Equatable {
    /// No full access to Reminders: the row is missing.
    case hidden
    /// Exactly one list looks like a shopping list and nothing was chosen or declined yet.
    case suggestion(listID: String, title: String)
    /// "Einkaufsliste einrichten"; with a hint when the chosen list no longer exists.
    case setup(previousListMissing: Bool)
    case list(subtitle: String, openCount: Int)

    /// `lists` are all reminder lists.
    @MainActor
    static func make(access: AccessState, setupCompleted: Bool, lists: [ListInfo], settings: AppSettings,
                     model: ShoppingModel) -> ShoppingEntryState {
        guard access == .fullAccess else { return .hidden }
        if let chosen = settings.shoppingListID {
            guard lists.contains(where: { $0.id == chosen }) else { return .setup(previousListMissing: true) }
            return .list(subtitle: subtitle(openNames: model.openItems.map(\.name)), openCount: model.openItems.count)
        }
        if setupCompleted, !settings.shoppingSuggestionDismissed, let suggested = ShoppingListFilter.suggestedList(in: lists) {
            return .suggestion(listID: suggested.id, title: suggested.title)
        }
        return .setup(previousListMissing: false)
    }

    /// The first three names, e.g. "Hafermilch, Bananen, Eier und 4 weitere".
    static func subtitle(openNames: [String]) -> String {
        guard !openNames.isEmpty else { return String(localized: "Nichts offen") }
        let shown = openNames.prefix(3).joined(separator: ", ")
        let rest = openNames.count - 3
        return rest > 0 ? shown + " " + String(localized: "und \(rest) weitere") : shown
    }
}

/// "2 von 3" for the reminder lists that feed tasks; the shopping list is not counted.
enum ReminderListSummary {
    static func text(selected: [String]?, lists: [ListInfo], shopping: String?) -> String {
        let available = lists.map(\.id).filter { $0 != shopping }
        guard !available.isEmpty else { return "–" }
        let count = selected.map { Set($0).intersection(available).count } ?? available.count
        return String(localized: "\(count) von \(available.count)")
    }
}

/// The section at the head of "Aufgaben": the shopping list and the notes, each opening its own page.
struct TasksEntrySection: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    /// Open reminders of the suggested list, read once for the suggestion card.
    @State private var suggestedOpenCount: Int?

    var plugins = false
    var body: some View {
        if plugins {
            Section {
                tiles {
                    Button { environment.routines.openStart() } label: { entryLabel(symbol: "sunrise", title: "Tagesstart", tint: .orangeText) }
                    Button { environment.routines.openEvening() } label: { entryLabel(symbol: "moon", title: "Tagesabschluss", tint: .accentColor) }
                }
            } header: {
                Text("Alltag").foregroundStyle(.secondaryText)
            }
            if hasOrganizationTiles {
                Section {
                    tiles {
                        if environment.modules.isEnabled(.notes) { notesRow }
                        if environment.modules.isEnabled(.shopping) {
                            Button {
                                environment.notes.ensureDefaultFolders()
                                if let folder = environment.notes.folder(role: .recipes) {
                                    environment.pluginPath.append(.notesFolder(.folder(folder.id)))
                                }
                            } label: { entryLabel(symbol: "fork.knife", title: "Rezepte", tint: .orangeText) }
                            if case .suggestion = entryState { EmptyView() } else { shoppingRow }
                        }
                        if environment.modules.isEnabled(.counter) {
                            Button { environment.pluginPath.append(.counter) } label: {
                                entryLabel(symbol: AppModule.counter.symbol, title: "Zähler")
                            }
                            .accessibilityIdentifier("plugins.counter")
                        }
                        if environment.modules.isEnabled(.finance) { financeRow }
                    }
                    if environment.modules.isEnabled(.shopping), case .suggestion = entryState { shoppingRow }
                } header: {
                    Text("Organisation").foregroundStyle(.secondaryText)
                }
            }
            if hasPersonalTiles {
                Section {
                    tiles {
                        if environment.modules.isEnabled(.friends) { friendsRow }
                        if environment.modules.isEnabled(.journal) {
                            Button {
                                let folder = environment.notes.ensureJournalFolder()
                                environment.pluginPath.append(.notesFolder(.folder(folder.id)))
                            } label: { entryLabel(symbol: "book.closed", title: "Journal", tint: .probeText) }
                        }
                        if environment.modules.isEnabled(.bibleStudy) { bibleStudyRow }
                        if environment.modules.isEnabled(.decisions) {
                            Button { environment.pluginPath.append(.decisions) } label: {
                                entryLabel(symbol: AppModule.decisions.symbol, title: "Entscheidungen")
                            }
                            .accessibilityIdentifier("plugins.decisions")
                        }
                        if environment.modules.isEnabled(.studyGoals) {
                            Button { environment.pluginPath.append(.studyGoals) } label: {
                                entryLabel(symbol: "graduationcap", title: "Lernziele")
                            }
                            .accessibilityIdentifier("plugins.studyGoals")
                        }
                        if environment.modules.isEnabled(.recall) {
                            Button { environment.pluginPath.append(.recall) } label: {
                                entryLabel(symbol: AppModule.recall.symbol, title: "Lernkarten")
                            }
                            .accessibilityIdentifier("plugins.recall")
                        }
                        if environment.modules.isEnabled(.books) {
                            Button { environment.pluginPath.append(.books) } label: {
                                entryLabel(symbol: "books.vertical", title: "Bücher")
                            }
                            .accessibilityIdentifier("plugins.books")
                        }
                    }
                } header: {
                    Text("Persönlich").foregroundStyle(.secondaryText)
                }
            }
        } else {
            Section {
                projectProgressRow
                    .groupedListRow()
                PlaybookEntry()
                    .groupedListRow()
                inboxEntries
            }
        }
    }

    @ViewBuilder private var inboxEntries: some View {
        let snapshot = TaskInboxSnapshot(environment: environment)
        let list = environment.taskList
        let sources = snapshot.sources
        let outside = snapshot.outside
        let rows = snapshot.undated(lists: snapshot.reminderLists, outside: outside)
        let inboxes = TasksDestination.inboxes(github: sources.contains(.github) && environment.isGitHubActive,
                                               jira: sources.contains(.jira) && environment.activeJiraInboxSource != nil)
        if inboxes.contains(.gitHubInbox) {
            let live = snapshot.live(.github)
            let accessible = list.sourceStates[.github] != .noAccess && list.sourceStates[.github] != .signedOut
            if case .populated(let count) = InboxEntry(count: list.unassignedIssues.count, confirmed: live, accessible: accessible) {
                inboxRow("GitHub-Posteingang", destination: .gitHubInbox, identifier: "github.inbox", count: count)
            }
            if case .populated(let count) = InboxEntry(count: outside.count, confirmed: live, accessible: accessible) {
                inboxRow("GitHub · Ohne Projekt", destination: .gitHubPersonalInbox, identifier: "github.personalInbox", count: count)
            }
        }
        if case .populated(let count) = InboxEntry(count: rows.count, confirmed: sources.allSatisfy({ snapshot.live($0) })) {
            inboxRow("Ohne Fälligkeitsdatum", destination: .undatedInbox, identifier: "tasks.undated", count: count)
        }
        if inboxes.contains(.jiraInbox), let source = environment.activeJiraInboxSource,
           source.selection?.isEmpty != true, list.sourceStates[.jira] != .noAccess {
            let entry = source.inbox.entry(at: Date(), lastSync: list.lastLoaded[.jira], live: snapshot.live(.jira))
            switch entry {
            case .hidden: EmptyView()
            case .populated(let count):
                inboxRow("Jira-Posteingang", destination: .jiraInbox, identifier: "jira.inbox", count: count)
            case .check:
                if !list.loadingSources.contains(.jira) && !source.inbox.isLoading {
                    Button {
                        environment.tasksPath.append(.jiraInbox)
                    } label: {
                        Label("Unzugewiesene Jira-Vorgänge prüfen", systemImage: "arrow.clockwise")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("jira.inbox.check")
                    .groupedListRow()
                }
            }
            if let error = source.inbox.failure {
                Text(verbatim: error.message).foregroundStyle(.secondaryText)
                    .groupedListRow()
            }
        }
        if snapshot.loading || (sources.contains(.jira) && environment.activeJiraInboxSource?.inbox.isLoading == true) {
            ProgressView("Posteingänge werden aktualisiert …").accessibilityIdentifier("tasks.inboxes.loading")
                .groupedListRow()
        }
        ForEach(sources, id: \.self) { source in
            // The main list already explains denied access and load errors of the visible sources.
            if let warning = snapshot.warning(source),
               !list.shownSources.contains(source) || source == .github && list.sourceStates[source] == .loaded
                    || source == .reminders && list.sourceStates[source] == .loaded {
                Label {
                    Text(verbatim: snapshot.title(source) + " · " + warning)
                } icon: { Image(systemName: "exclamationmark.triangle") }
                .foregroundStyle(.secondaryText)
                .accessibilityIdentifier("tasks.inboxes.warning.\(source.rawValue)")
                .groupedListRow()
            }
        }
    }

    private var hasOrganizationTiles: Bool {
        environment.modules.isEnabled(.notes)
            || environment.modules.isEnabled(.shopping)
            || environment.modules.isEnabled(.counter)
            || environment.modules.isEnabled(.finance)
    }

    private var hasPersonalTiles: Bool {
        environment.modules.isEnabled(.friends)
            || environment.modules.isEnabled(.decisions)
            || environment.modules.isEnabled(.studyGoals)
            || environment.modules.isEnabled(.recall)
            || environment.modules.isEnabled(.books)
            || environment.modules.isEnabled(.journal)
            || (environment.modules.isEnabled(.bibleStudy) && environment.settings.bibleStudyOffer != .never)
    }

    private func inboxRow(_ title: LocalizedStringResource, destination: TasksDestination, identifier: String, count: Int?) -> some View {
        Button { environment.tasksPath.append(destination) } label: {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize { Image(systemName: "tray").foregroundStyle(.tint) }
                WrappingTextLabel(text: String(localized: title), style: .headline)
                Spacer(minLength: 0)
                if let count {
                    Text(verbatim: String(count))
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.tint)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.10), in: Capsule())
                }
                if !typeSize.isAccessibilitySize { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
            }
            .accessibilityElement(children: .combine)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(identifier)
        .groupedListRow()
    }

    private func tiles<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let columns = typeSize >= .xxLarge
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 145), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            content()
        }
        .buttonStyle(PluginTile())
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private var entryState: ShoppingEntryState {
        let store = environment.reminderStore
        let access = store.accessState
        return ShoppingEntryState.make(access: access, setupCompleted: environment.settings.setupCompleted,
                                       lists: access == .fullAccess ? store.lists() : [],
                                       settings: environment.settings, model: environment.shopping)
    }

    @ViewBuilder private var shoppingRow: some View {
        switch entryState {
        case .hidden:
            EmptyView()
        case .suggestion(let listID, let title):
            suggestionCard(listID: listID, title: title)
        case .setup(let previousListMissing):
            Button {
                environment.pluginPath.append(.shoppingSettings)
            } label: {
                entryLabel(symbol: "cart", title: "Einkaufsliste einrichten",
                           subtitle: previousListMissing ? String(localized: "Die bisherige Liste gibt es nicht mehr.") : nil,
                           trailing: previousListMissing ? String(localized: "Liste fehlt") : nil)
            }
        case .list(let subtitle, let openCount):
            Button {
                environment.pluginPath.append(.shopping)
            } label: {
                entryLabel(symbol: "cart", title: "Einkaufsliste", tint: .greenText, subtitle: subtitle,
                           trailing: openCount > 0 ? String(localized: "\(openCount) offen") : nil)
            }
        }
    }

    /// "Projektfortschritt" (#332): the overview of all projects. The subtitle comes from what the overview loaded before; showing the
    /// row starts no request.
    private var projectProgressRow: some View {
        Button {
            environment.tasksPath.append(.projectProgressOverview)
        } label: {
            let detail = environment.projectProgress.entrySubtitle(calendar: environment.planning.calendar)
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "chart.line.uptrend.xyaxis").foregroundStyle(.tint)
                }
                VStack(alignment: .leading, spacing: 6) {
                    WrappingTextLabel(text: String(localized: "Projektfortschritt"), style: .headline)
                    if let detail { WrappingTextLabel(text: detail, style: .subheadline) }
                }
                if !typeSize.isAccessibilitySize { Image(systemName: "chevron.right").foregroundStyle(.tertiary) }
            }
            .accessibilityElement(children: .combine)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(AccessibilityID.ProjectProgress.entryRow)
    }

    private var notesRow: some View {
        Button {
            environment.pluginPath.append(.notes)
        } label: {
            let notes = environment.notes
            entryLabel(symbol: "note.text", title: "Notizen", tint: .orangeText,
                       subtitle: NotesListView.entrySubtitle(latest: notes.latest, now: .now, calendar: environment.planning.calendar),
                       trailing: notes.count > 0 ? "\(notes.count)" : nil, isCount: true)
        }
    }

    /// "Freunde" (#427): the people to get in touch with, by the urgency of their lamp.
    private var friendsRow: some View {
        Button {
            environment.pluginPath.append(.friends)
        } label: {
            let friends = environment.friends
            entryLabel(symbol: "person.2", title: "Freunde", tint: .probeText, subtitle: friends.entrySubtitle,
                       trailing: FriendText.waitingText(count: friends.redCount))
        }
        .accessibilityLabel("Freunde")
        .accessibilityValue(environment.friends.entryValue)
        .accessibilityIdentifier(AccessibilityID.Friends.entryRow)
    }

    /// "Finanzen": only with the module switched on. The subtitle never shows an amount (it stands outside of the lock and in the app
    /// switcher): "Gesperrt", "Konten anlegen" or the day of the balances.
    @ViewBuilder private var financeRow: some View {
        if environment.settings.financeEnabled {
            let subtitle = environment.finance.entrySubtitle
            Button {
                environment.pluginPath.append(.finance(.overview))
            } label: {
                entryLabel(symbol: "eurosign.circle", title: "Finanzen", tint: .greenText, trailing: subtitle)
            }
            .accessibilityLabel("Finanzen")
            .accessibilityValue(subtitle)
            .accessibilityIdentifier(AccessibilityID.Finance.entryRow)
        }
    }

    /// "Bible Study" (#306, decision 1B): a plain row like the other two, no highlight; it is only part of the evening routine. With
    /// a session running it leads into its note, otherwise to the start sheet (the way of the reminder "Starten"). Not shown while
    /// the user offers Bible Study nowhere (Einstellungen › Routinen › Bible Study).
    @ViewBuilder private var bibleStudyRow: some View {
        if environment.settings.bibleStudyOffer != .never {
            let notes = environment.notes
            let running = notes.latestOpenSession
            Button {
                if let running { environment.openBibleSessionNote(running) } else { environment.router.open(.bibleStudyStart) }
            } label: {
                entryLabel(symbol: "book.pages", title: "Bible Study", tint: .accentColor,
                           subtitle: bibleStudySubtitle(running: running, store: notes),
                           trailing: running == nil ? nil : String(localized: "Fortsetzen"))
            }
            .accessibilityIdentifier("tasks.bibleStudy")
        }
    }

    private func bibleStudySubtitle(running: BibleStudySessionRecord?, store: NoteStore) -> String? {
        if let running {
            return BibleSessionEndModel(session: running, store: store)?.runningTitle
                ?? String(localized: "Sitzung läuft · \(NotesListView.sessionTitle(running))")
        }
        let calendar = environment.planning.calendar
        if let offer = store.readingPlanOffer(today: environment.routines.eveningDay, calendar: calendar) {
            return BibleReadingPlanText.routineDetail(offer, locale: locale)
        }
        guard let last = store.lastSession else { return nil }
        return String(localized: "Zuletzt: \(NotesListView.sessionTitle(last))")
    }

    /// Counts can be shown at a glance. Personal names and the last note stay out of the visible tile.
    private func entryLabel(symbol: String, title: LocalizedStringKey, tint: Color = .accentColor,
                            subtitle: String? = nil, trailing: String? = nil, isCount: Bool = false) -> some View {
        let isRow = typeSize >= .xxLarge
        let layout = isRow
            ? AnyLayout(HStackLayout(spacing: 10))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        return layout {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(tint)
                    .frame(width: isRow ? 40 : 33, height: isRow ? 40 : 33)
                    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                if let trailing, !isRow {
                    Spacer(minLength: 0)
                    tileStatus(trailing, isCount: isCount).multilineTextAlignment(.trailing)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                if let trailing, isRow && !isCount {
                    tileStatus(trailing, isCount: false)
                }
            }
            if let trailing, isRow && isCount {
                Spacer(minLength: 0)
                tileStatus(trailing, isCount: true).fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([subtitle, trailing].compactMap { $0 }.joined(separator: ", "))
    }

    private func tileStatus(_ text: String, isCount: Bool) -> some View {
        Text(text)
            .font(.caption.weight(.medium)).monospacedDigit().foregroundStyle(.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, isCount ? 7 : 0)
            .padding(.vertical, isCount ? 3 : 0)
            .background(Color.secondary.opacity(isCount ? 0.1 : 0), in: Capsule())
    }

    private func suggestionCard(listID: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Liste „\(title)“ als Einkaufsliste verwenden?", systemImage: "cart").font(.headline)
            Text(Self.suggestionText(openCount: suggestedOpenCount)).font(.subheadline).foregroundStyle(.secondaryText)
            WrappingRowLayout(spacing: 8) {
                Button("Verwenden") { Task { await environment.setShoppingList(listID) } }
                    .buttonStyle(.borderedProminent)
                Button("Andere Liste …") { environment.pluginPath.append(.shoppingSettings) }
                    .buttonStyle(.bordered)
                Button("Nicht jetzt") { environment.settings.shoppingSuggestionDismissed = true }
                    .buttonStyle(.borderless)
            }
            .font(.subheadline)
        }
        .padding(.vertical, 4)
        .task(id: listID) {
            // Its own query: the suggested list need not be among the lists chosen for tasks.
            suggestedOpenCount = await environment.reminderStore.openReminders(in: [listID]).count
        }
    }

    /// The explanation of the suggestion card; the count follows once it is known.
    static func suggestionText(openCount: Int?) -> String {
        let explanation = String(localized: "Sie erscheint dann hier als eigene Liste und nicht mehr unter den Aufgaben.")
        guard let openCount else { return explanation }
        return explanation + " " + String(localized: "\(openCount) offene Erinnerungen.")
    }
}


private struct PluginTile: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
