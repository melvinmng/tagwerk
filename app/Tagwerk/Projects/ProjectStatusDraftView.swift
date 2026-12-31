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
                    WrappingTextLabel.footnote("Nur lokale Projektzahlen und die nächsten drei Fristtage. Offene Aufgaben zeigen den letzten Projektstand. Titel, Namen und Notizen bleiben privat.")
                }
                if available(reference), draftKey == reference.key, let draft {
                    options
                    let text = draft.render(blocks: blocks, format: format, language: language)
                    Section("Vorschau") {
                        if text.isEmpty {
                            Text("Wähle mindestens einen Abschnitt.")
                        } else {
                            WrappingTextLabel(text: text, identifier: "statusDraft.preview", spokenText: text)
                        }
                    }
                    if !text.isEmpty { actions(text) }
                } else {
                    Text("Keine vollständigen Projektdaten auf diesem Gerät verfügbar.")
                        .accessibilityIdentifier("statusDraft.unavailable")
                }
            }
            .navigationTitle("Status-Entwurf")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
            .onChange(of: selection, initial: true) {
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
            .onChange(of: format) { message = nil }
            .onChange(of: blocks) { old, new in
                message = nil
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
        message = nil
        guard available(reference) else { return }
        let now = UITestMode.now()
        let load: ProjectFactsLoad
        if project == nil && reference.kind == .local {
            guard let tasks = try? environment.modelContainer.mainContext.fetch(FetchDescriptor<LocalTask>()),
                  !tasks.isEmpty else { return }
            load = ProjectFactsLoad(facts: tasks.map(ProjectFactsMapping.fact), fetchedAt: now)
        } else {
            guard let current = store.draftLoad(for: reference) else { return }
            load = current
        }
        draftKey = reference.key
        draft = store.statusDraft(for: reference, load: load, waitingKeys: Set(environment.taskList.waitingMarks.keys),
                                  range: range, now: now, calendar: environment.planning.calendar, includeTime: blocks.contains(.time))
    }
}
