import Combine
import RemindersKit
import SwiftData
import SwiftUI
import TagwerkCore

/// Both entry points pass only the project identity and period. The review itself never enters the draft.
struct ProjectStatusDraftButton: View {
    let project: ProjectProgressReference?
    let range: ProjectRange
    @State private var presenting = false

    var body: some View {
        Button { presenting = true } label: {
            Label {
                WrappingTextLabel(text: String(localized: "Status-Entwurf erstellen"), color: UIColor(Color.accentColor))
            } icon: {
                Image(systemName: "doc.text")
            }
            .frame(minHeight: 44)
        }
        .accessibilityLabel("Status-Entwurf erstellen")
        .accessibilityIdentifier("statusDraft.open")
        .sheet(isPresented: $presenting) {
            ProjectStatusDraftView(project: project, range: range)
        }
    }
}

private struct ProjectStatusDraftView: View {
    typealias Block = ProjectStatusDraft.Block
    let project: ProjectProgressReference?
    let range: ProjectRange
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ProjectProgressReference.local(title: LocalTaskProvider.container.name)
    @State private var blocks = Block.defaults
    @State private var format = ProjectStatusDraft.Format.plain
    @State private var includeTitle = false
    @State private var includeNumbers = false
    @State private var request: Task<Void, Never>?
    @State private var suggestion: Set<Block>?
    @State private var draft: ProjectStatusDraft?
    @State private var draftKey: String?
    @State private var message: String?
    @State private var savedText: String?

    private var reference: ProjectProgressReference { project ?? selection }
    private var store: ProjectProgressStore { environment.projectProgress }
    private var language: ProjectStatusDraft.Language {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true ? .english : .german
    }

    /// The weekly review can always read local tasks. Other projects must already be loaded.
    private var choices: [ProjectProgressReference] {
        [.local(title: LocalTaskProvider.container.name)] + store.catalog.references.filter {
            $0.kind != .local && available($0)
        }
    }

    private func available(_ reference: ProjectProgressReference) -> Bool {
        guard UIApplication.shared.isProtectedDataAvailable else { return false }
        guard project != nil || environment.modules.isEnabled(.capture) else { return false }
        if project == nil && reference.kind == .local { return true }
        guard store.draftLoad(for: reference) != nil else { return false }
        let settings = environment.settings
        switch reference.kind {
        case .local: return true
        case .remindersList:
            return environment.reminderStore.accessState == .fullAccess && settings.shoppingListID != reference.id &&
                (settings.selectedReminderListIDs?.contains(reference.id) ?? true)
        case .gitHubRepository, .gitHubProject, .jira:
            guard environment.modules.isEnabled(.remote) else { return false }
            let source = reference.kind.taskSource
            switch environment.taskList.sourceStates[source] {
            case .signedOut?, .noAccess?, .failed?: return false
            default: break
            }
            if reference.kind == .jira {
                guard let provider = environment.taskList.provider(for: source) as? JiraTaskProvider else { return false }
                return provider.projectReferences.contains { $0.key == reference.key }
            }
            if reference.kind == .gitHubProject, settings.selectedProjectIDs?.contains(reference.id) == false { return false }
            if store.isCatalogLoaded { return store.catalog.references.contains { $0.key == reference.key } }
            return environment.taskList.provider(for: source) != nil
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if project == nil && environment.modules.isEnabled(.capture) {
                        FormChoiceRow(title: "Projekt", selection: $selection, options: choices, name: {
                            available($0) ? $0.title : String(localized: "Diese Quelle ist nicht verfügbar.")
                        })
                    }
                    WrappingTextLabel.footnote("Offene Aufgaben zeigen den letzten Projektstand. Projekttitel und eindeutige Issue-Nummern sind optional. Aufgabentitel und Notizen bleiben privat.")
                }
                if available(reference), draftKey == reference.key, let draft {
                    options
                    let text = render(draft, blocks: blocks)
                    Section("Vorschau") {
                        if text.isEmpty {
                            Text("Wähle mindestens einen Abschnitt.")
                        } else {
                            WrappingTextLabel(text: text, identifier: "statusDraft.preview", spokenText: text)
                        }
                    }
                    if !text.isEmpty {
                        if environment.ai.hasLocalFallback && blocks.count > 1 {
                            condensation(draft, text: text)
                        }
                        if request == nil && suggestion == nil { actions(text) }
                    }
                } else {
                    Text("Keine vollständigen Projektdaten auf diesem Gerät verfügbar.")
                        .accessibilityIdentifier("statusDraft.unavailable")
                }
            }
            .navigationTitle("Status-Entwurf")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .onChange(of: selection, initial: true) {
                includeTitle = false
                includeNumbers = false
                blocks = Block.defaults
                rebuild()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
                draft = nil
                savedText = nil
                dismiss()
            }
            .onChange(of: store.draftLoad(for: reference)) {
                if project != nil || reference.kind != .local { rebuild() }
            }
            .onDisappear { resetSuggestion() }
            .onChange(of: format) { resetSuggestion() }
            .onChange(of: includeTitle) { resetSuggestion() }
            .onChange(of: includeNumbers) { rebuild() }
            .onChange(of: environment.ai.hasLocalFallback) { resetSuggestion() }
            .onChange(of: available(reference)) { resetSuggestion() }
            .onChange(of: blocks) { old, new in
                resetSuggestion()
                if old.contains(.time) != new.contains(.time) { rebuild() }
            }
        }
    }

    private var options: some View {
        Section {
            FormChoiceRow(title: "Ausgabeformat", selection: $format, options: [.plain, .markdown]) {
                $0 == .plain ? String(localized: "Klartext") : "Markdown"
            }
            .accessibilityIdentifier("statusDraft.format")
            Toggle(isOn: $includeTitle) {
                VStack(alignment: .leading) {
                    WrappingTextLabel(text: String(localized: "Projekttitel freigeben"))
                    WrappingTextLabel(text: ProjectStatusDraft.singleLineTitle(reference.title, format: .plain), style: .subheadline)
                }
            }
            .accessibilityLabel(Text(verbatim: String(localized: "Projekttitel freigeben") + ", " + ProjectStatusDraft.singleLineTitle(reference.title, format: .plain)))
            .accessibilityIdentifier("statusDraft.title")
            if reference.kind.isGitHub {
                WrappingToggle("Issue-Nummern freigeben", isOn: $includeNumbers)
                    .accessibilityIdentifier("statusDraft.numbers")
            }
            ForEach(Block.allCases, id: \.self) { block in
                let title = block.title(language)
                Toggle(isOn: Binding(get: { blocks.contains(block) }, set: { enabled in
                    if enabled { blocks.insert(block) } else { blocks.remove(block) }
                })) {
                    WrappingTextLabel(text: title)
                }
                .accessibilityLabel(Text(verbatim: title))
                .accessibilityIdentifier("statusDraft." + block.rawValue)
            }
        }
    }

    private func render(_ draft: ProjectStatusDraft, blocks: Set<Block>) -> String {
        draft.render(blocks: blocks, format: format, language: language,
                     approvedProjectTitle: includeTitle ? reference.title : nil)
    }

    private func resetSuggestion() {
        request?.cancel()
        request = nil
        suggestion = nil
        message = nil
    }

    private func condensation(_ draft: ProjectStatusDraft, text: String) -> some View {
        Section {
            if let suggestion {
                WrappingTextLabel(text: render(draft, blocks: suggestion), identifier: "statusDraft.suggestion")
                Button("Auswahl übernehmen") { blocks = suggestion }
                Button("Verwerfen") { resetSuggestion() }
            } else if request != nil {
                ProgressView("Verdichtung läuft …")
                Button("Abbrechen") { resetSuggestion() }
            } else {
                Button {
                    message = nil
                    shorten(text)
                } label: {
                    WrappingTextLabel(text: String(localized: "Auf diesem Gerät verdichten"), color: UIColor(Color.accentColor))
                }
                .accessibilityLabel("Auf diesem Gerät verdichten")
                .accessibilityIdentifier("statusDraft.shorten")
            }
        } header: {
            Text("Abschnitte vorschlagen")
        } footer: {
            WrappingTextLabel.footnote("Das lokale Apple-Modell erhält nur die Vorschau. Prüfe die kürzere Auswahl vor der Übernahme.")
        }
    }

    private func shorten(_ text: String) {
        guard request == nil, environment.ai.hasLocalFallback, available(reference) else { return }
        request = Task {
            let result = try? await ProjectStatusCondensation.select(from: text, blocks: blocks, language: language,
                                                                      model: environment.ai.localModel) {
                environment.ai.hasLocalFallback && available(reference)
            }
            guard !Task.isCancelled else { return }
            request = nil
            suggestion = result
            if result == nil { announce(String(localized: "Keine kürzere Auswahl verfügbar.")) }
        }
    }

    @ViewBuilder
    private func actions(_ text: String) -> some View {
        Section {
            Button("Kopieren") {
                guard available(reference) else { return }
                UIPasteboard.general.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
                announce(String(localized: "Kopiert"))
            }
            .accessibilityIdentifier("statusDraft.copy")
            ShareLink(item: text) { Text("Teilen") }
                .accessibilityIdentifier("statusDraft.share")
            if environment.modules.isEnabled(.notes) {
                Button {
                    guard available(reference), environment.modules.isEnabled(.notes), savedText != text else { return }
                    if environment.notes.saveStatusDraft(text) {
                        savedText = text
                        announce(String(localized: "Notiz gesichert"))
                    } else {
                        announce(String(localized: "Notiz konnte nicht gesichert werden."))
                    }
                } label: {
                    WrappingTextLabel(text: String(localized: "Als Notiz sichern"), color: UIColor(Color.accentColor))
                }
                .accessibilityLabel("Als Notiz sichern")
                .accessibilityIdentifier("statusDraft.save")
                .disabled(savedText == text)
            }
            if let message { Text(verbatim: message) }
        }
    }

    private func announce(_ text: String) {
        message = text
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func rebuild() {
        draft = nil
        resetSuggestion()
        guard available(reference) else { return }
        let now = UITestMode.now()
        let load: ProjectFactsLoad
        var completedOccurrences: [Date] = []
        if project == nil && reference.kind == .local {
            let context = environment.modelContainer.mainContext
            let window = DateInterval(start: range.start, end: range.end)
            guard let tasks = try? context.fetch(FetchDescriptor<LocalTask>()),
                  let dates = try? LocalTaskProvider(context: context).occurrenceCompletionDates(in: window),
                  !tasks.isEmpty || !dates.isEmpty else { return }
            completedOccurrences = dates
            load = ProjectFactsLoad(facts: tasks.map(ProjectFactsMapping.fact), fetchedAt: now)
        } else {
            guard let current = store.draftLoad(for: reference) else { return }
            load = current
        }
        draftKey = reference.key
        var waitingKeys = Set(environment.taskList.waitingMarks.keys)
        for task in environment.taskList.items where task.id.source == reference.kind.taskSource && !task.isCompleted {
            if task.blockerLogins != nil || task.openBlockerReferences?.isEmpty == false {
                waitingKeys.insert(task.id.key)
            }
        }
        draft = store.statusDraft(for: reference, load: load, waitingKeys: waitingKeys,
                                  range: range, now: now, calendar: environment.planning.calendar, includeTime: blocks.contains(.time),
                                  includeIssueNumbers: includeNumbers, completedOccurrences: completedOccurrences)
    }
}
