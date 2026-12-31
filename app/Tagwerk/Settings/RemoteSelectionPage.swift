import SwiftUI
import TagwerkCore

/// The existing optional selection remains authoritative, including an explicit empty set.
/// Remember an inactive manual choice separately so older clients still read the active scope.
struct RemoteSelection: Equatable {
    enum Mode: Hashable { case automatic, manual }

    var mode: Mode
    var manual: Set<String>
    var active: Set<String>? { mode == .automatic ? nil : manual }

    init(active: Set<String>?, remembered: Set<String>?) {
        mode = active == nil ? .automatic : .manual
        manual = active ?? remembered ?? []
    }

    func removalCandidates(state: SourceState?, loading: Bool, availableIDs: Set<String>?) -> Set<String> {
        guard mode == .manual, state == .loaded, !loading, let availableIDs else { return [] }
        return manual.subtracting(availableIDs)
    }

    mutating func remove(confirmedIDs: Set<String>, stillMissing: Set<String>) {
        manual.subtract(confirmedIDs.intersection(stillMissing))
    }

    static func summary(_ ids: Set<String>?) -> String {
        guard let ids else { return String(localized: "Automatisch") }
        return String(localized: "Manuell · \(ids.count)")
    }
}

extension AppSettings {
    func rememberedSelection(for key: String) -> Set<String>? {
        guard let data = remoteManualSelectionsData,
              let choices = try? JSONDecoder().decode([String: [String]].self, from: data) else { return nil }
        return choices[key].map(Set.init)
    }

    func rememberSelection(_ ids: Set<String>, for key: String) {
        var choices: [String: [String]] = [:]
        if let data = remoteManualSelectionsData {
            guard let stored = try? JSONDecoder().decode([String: [String]].self, from: data) else { return }
            choices = stored
        }
        choices[key] = ids.sorted()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        remoteManualSelectionsData = try? encoder.encode(choices)
    }
}

struct RemoteSelectionPage: View {
    struct Entry: Identifiable {
        let id: String
        let title: String
    }

    struct Group: Identifiable {
        let id: String
        let title: String
        let entries: [Entry]
        var notice: String?
    }

    let source: TaskSource
    let groups: [Group]
    let canEdit: Bool
    // A presented alert can retain an earlier view value. Read the provider again on confirmation.
    let currentAvailableIDs: () -> Set<String>?
    let reload: @MainActor @Sendable () async -> Void
    let commit: (RemoteSelection, RemoteSelection) -> Void
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RemoteSelection
    @State private var original: RemoteSelection
    @State private var pendingRemoval: Set<String>?
    @State private var query = ""

    init(source: TaskSource, groups: [Group], selection: RemoteSelection, canEdit: Bool = true,
         currentAvailableIDs: @escaping () -> Set<String>?,
         reload: @escaping @MainActor @Sendable () async -> Void, commit: @escaping (RemoteSelection, RemoteSelection) -> Void) {
        self.source = source
        self.canEdit = canEdit
        self.groups = groups
        self.currentAvailableIDs = currentAvailableIDs
        self.reload = reload
        self.commit = commit
        _draft = State(initialValue: selection)
        _original = State(initialValue: selection)
    }

    private var loading: Bool { environment.taskList.loadingSources.contains(source) }
    private var missing: Set<String> { draft.manual.subtracting(groups.flatMap { $0.entries.map(\.id) }) }

    private var removalCandidates: Set<String> {
        guard canEdit else { return [] }
        return draft.removalCandidates(state: environment.taskList.sourceStates[source], loading: loading,
                                       availableIDs: currentAvailableIDs())
    }

    var body: some View {
        searchableList
            .navigationTitle(source == .github ? Text("Projekte") : Text("Jira"))
            .refreshable { [reload] in await reload() }
            .alert("Nicht verfügbare Einträge entfernen?", isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ), presenting: pendingRemoval) { confirmedIDs in
                Button("Entfernen", role: .destructive) {
                    let stillMissing = removalCandidates
                    draft.remove(confirmedIDs: confirmedIDs, stillMissing: stillMissing)
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { confirmedIDs in
                Text("Betroffene Einträge (\(confirmedIDs.count))\nTagwerk entfernt nur Einträge aus der Auswahl, die weiterhin fehlen.")
            }
            .onDisappear {
                guard draft != original else { return }
                commit(original, draft)
                original = draft
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done) { dismiss() }
                }
            }
    }

    @ViewBuilder private var searchableList: some View {
        if draft.mode == .manual {
            selectionList.adaptiveListSearch(text: $query, prompt: Text("Quellen suchen")).autocorrectionDisabled()
        } else {
            selectionList
        }
    }

    private var selectionList: some View {
        List {
            Section {
                AdaptiveSegments(title: "Projektauswahl", selection: $draft.mode, options: [.automatic, .manual]) {
                    $0 == .automatic ? Text("Automatisch") : Text("Manuell")
                }
                .disabled(!canEdit)
            } footer: {
                if !canEdit {
                    Text("Die Auswahl lässt sich ändern, sobald dein Konto geladen ist.").foregroundStyle(.secondaryText)
                } else if draft.mode == .automatic {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Dir zugewiesene Aufgaben aus allen zugänglichen Projekten. Neue Projekte kommen beim Aktualisieren automatisch hinzu.").foregroundStyle(.secondaryText)
                        if source == .github {
                            Text("Unzugewiesene Issues bleiben in den Aufgaben und im GitHub-Posteingang sichtbar.").foregroundStyle(.secondaryText)
                        } else {
                            Text("Für unzugewiesene Vorgänge wählst du im Jira-Posteingang eine Quelle.").foregroundStyle(.secondaryText)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else if draft.manual.isEmpty {
                    Text("Keine Auswahl. Aufgaben aus Projekten bleiben ausgeblendet.").foregroundStyle(.secondaryText)
                } else {
                    Text("Nur ausgewählte Quellen zählen. Aufgaben erscheinen auch bei mehreren Treffern nur einmal.").foregroundStyle(.secondaryText)
                }
            }

            status
            if draft.mode == .manual {
                ForEach(groups) { group in
                    Section {
                        if let notice = group.notice { Text(verbatim: notice).foregroundStyle(.secondaryText) }
                        let entries = group.entries.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
                        if entries.isEmpty && !loading && group.notice == nil {
                            Text("Keine Einträge").foregroundStyle(.secondaryText)
                        }
                        ForEach(entries) { entry in
                            FormSelectionRow(title: Text(verbatim: entry.title), isSelected: draft.manual.contains(entry.id)) {
                                if !draft.manual.insert(entry.id).inserted { draft.manual.remove(entry.id) }
                            }
                        }
                    } header: { Text(verbatim: group.title).foregroundStyle(.secondaryText) }
                    .disabled(!canEdit)
                }
                if !missing.isEmpty && !loading {
                    Section {
                        Text("Nicht verfügbar, aber weiterhin ausgewählt · \(missing.count)")
                            .foregroundStyle(.secondaryText)
                        if !removalCandidates.isEmpty {
                            Button("Nicht verfügbare Einträge aus der Auswahl entfernen", role: .destructive) {
                                let candidates = removalCandidates
                                if !candidates.isEmpty { pendingRemoval = candidates }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        if loading {
            ProgressView("Projekte werden geladen …")
        } else {
            switch environment.taskList.sourceStates[source] {
            case .offline, .failed, .noAccess, .signedOut:
                Text("Quellen konnten nicht aktualisiert werden. Deine Auswahl bleibt gespeichert.")
                    .foregroundStyle(.orangeText)
                retry
            case .loaded, nil:
                if groups.allSatisfy({ $0.entries.isEmpty }) {
                    Text("Keine verfügbaren Quellen").foregroundStyle(.secondaryText)
                    retry
                }
            }
        }
    }

    private var retry: some View {
        Button("Erneut laden") { Task { await reload() } }
    }
}
