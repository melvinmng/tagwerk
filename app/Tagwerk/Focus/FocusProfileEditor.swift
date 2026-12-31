import FamilyControls
import SwiftUI
import TagwerkCore

/// Changes stay in the draft until the profile and its local selection can be saved together.
struct FocusProfileEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft: FocusProfile
    @State private var apps = FocusProfileAppSelection.unchanged(nil)
    @State private var showsPicker = false
    @State private var newLabel = ""
    @State private var confirmsDeletion = false
    @State private var saveFailed = false
    let original: FocusProfile?
    let focus: FocusTimerModel
    let saved: (FocusProfile?) -> Void

    init(profile: FocusProfile, isNew: Bool = false, focus: FocusTimerModel, saved: @escaping (FocusProfile?) -> Void) {
        self.original = isNew ? nil : profile
        self.focus = focus
        self.saved = saved
        _draft = State(initialValue: profile)
    }

    private var existing: FocusProfile? { focus.profiles.catalog.profiles.first { $0.id == draft.id } }
    private var shield: FocusShieldController { focus.shield }
    private var storedID: UUID? { existing.flatMap { focus.profiles.selectionID(for: $0) } }
    private var unavailable: Bool {
        if case .unchanged(nil) = apps { return storedID != nil }
        return false
    }

    private var validSelection: Bool {
        guard case .replace(let selection) = apps else { return true }
        return FocusShieldController.accepts(apps: selection.applicationTokens.count,
                                             categories: selection.categoryTokens.count,
                                             websites: selection.webDomainTokens.count)
    }

    private func reloadSelection() {
        if shield.canChooseProfileApps {
            apps.reload(shield.profileSelection(storedID))
        } else {
            showsPicker = false
            if case .remove = apps { return }
            apps = .unchanged(nil)
        }
    }

    var body: some View {
        Form {
            if existing != original {
                Text("Das Fokusprofil wurde geändert oder gelöscht. Schließe den Entwurf und wähle das Profil erneut.")
                    .foregroundStyle(.redText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                TextField("Profilname", text: $draft.name, axis: .vertical)
                    .keyboardDoneButton()
                    .accessibilityIdentifier("focus.profile.name")
                WrappingToggle("Pomodoro", isOn: $draft.timer.isPomodoro)
                    .accessibilityIdentifier("focus.profile.pomodoro")
                ValueStepper("Dauer", value: $draft.timer.workMinutes, in: FocusTimerSettings.workRange, step: 5,
                             kind: .durationMinutes, unit: "min", display: ValueStepper.minutesText)
                if draft.timer.isPomodoro {
                    ValueStepper("Kurze Pause", value: $draft.timer.shortBreakMinutes, in: FocusTimerSettings.shortBreakRange,
                                 kind: .durationMinutes, unit: "min", display: ValueStepper.minutesText)
                    ValueStepper("Lange Pause", value: $draft.timer.longBreakMinutes, in: FocusTimerSettings.longBreakRange,
                                 step: 5, kind: .durationMinutes, unit: "min", display: ValueStepper.minutesText)
                    ValueStepper("Runden", value: $draft.timer.rounds, in: FocusTimerSettings.roundsRange) { "\($0)" }
                }
            }
            Section {
                Picker("Standard-Anspruch", selection: $draft.defaultLoad) {
                    ForEach(TaskLoadText.choices, id: \.self) { level in
                        Text(verbatim: TaskLoadText.choiceName(level)).tag(level)
                    }
                }
                .pickerStyle(.inline)
            } footer: {
                Text("Der Standard gilt nur für diese Sitzung und nur, wenn die Aufgabe noch keinen Anspruch hat.")
            }
            filters
            shieldSection
            if let original, existing == original {
                Button("Profil löschen", role: .destructive) { confirmsDeletion = true }
                    .confirmationDialog("Fokusprofil löschen?", isPresented: $confirmsDeletion, titleVisibility: .visible) {
                        Button("Profil löschen", role: .destructive) {
                            do {
                                guard existing == original else { return }
                                try shield.deleteProfile(original, from: focus.profiles)
                                saved(nil)
                            } catch { saveFailed = true }
                        }
                    }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: shield.hasVerifiedAccess, initial: true) { _, _ in reloadSelection() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reloadSelection() }
        }
        .onChange(of: shield.problem) { _, problem in
            if problem == .access { selection = FamilyActivitySelection(includeEntireCategory: false) }
        }
        .navigationTitle("Fokusprofil")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SheetToolbarButton(.save, action: save)
                    .disabled(existing != original || draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !validSelection)
                    .accessibilityIdentifier("focus.profile.save")
            }
        }
        .alert("Das Fokusprofil konnte nicht gespeichert werden.", isPresented: $saveFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder private var filters: some View {
        let items = environment.taskList.items.filter { !$0.isCompleted }
        let labels = Set(items.flatMap { $0.labels ?? [] }).union(draft.labels).sorted()
        let projects = projectNames(items)
        Section {
            ForEach(TaskSource.allCases, id: \.self) { source in
                option(TaskInboxSnapshot(environment: environment).title(source), value: source, in: $draft.sources)
                    .accessibilityIdentifier("focus.profile.source.\(source.rawValue)")
            }
        } header: {
            Text("Quellen")
        } footer: {
            Text("Leere Gruppen schränken nichts ein. Pro Gruppe muss mindestens eine Auswahl passen.")
        }
        Section("Labels") {
            ForEach(labels, id: \.self) { label in
                option(label, value: label, in: $draft.labels)
            }
            TextField("Neues Label", text: $newLabel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit(addLabel)
            if !newLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button("Label hinzufügen", action: addLabel)
            }
        }
        Section("Projekte") {
            ForEach(projects.keys.sorted { (projects[$0] ?? $0) < (projects[$1] ?? $1) }, id: \.self) { key in
                option(projects[key] ?? key, value: key, in: $draft.projectKeys)
            }
            if projects.isEmpty { Text("Keine Projekte mit offenen Aufgaben.").foregroundStyle(.secondaryText) }
        }
    }

    private func projectNames(_ items: [TaskItem]) -> [String: String] {
        var names: [String: String] = [:]
        for item in items {
            let keys = ProjectProgressReference.keys(of: item)
            for (key, container) in zip(keys, [item.container] + item.subContainers) { names[key] = container.name }
        }
        for key in draft.projectKeys where names[key] == nil { names[key] = String(localized: "Unbekanntes Projekt") }
        return names
    }

    private func option<Value: Hashable>(_ title: String, value: Value, in values: Binding<Set<Value>>) -> some View {
        let selected = values.wrappedValue.contains(value)
        return Button {
            if selected { values.wrappedValue.remove(value) } else { values.wrappedValue.insert(value) }
        } label: {
            HStack {
                Text(verbatim: title).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var shieldSection: some View {
        Section {
            if shield.isRequesting {
                Text("Bildschirmzeit-Zugriff wird geprüft …")
            } else if shield.canChooseProfileApps {
                Button { showsPicker = true } label: {
                    if unavailable {
                        Text("Erlaubte Apps")
                    } else {
                        Text("Erlaubte Apps · \(apps.value?.applicationTokens.count ?? 0)")
                    }
                }
                .familyActivityPicker(
                    title: String(localized: "Erlaubte Apps"),
                    headerText: String(localized: "Wähle 1 bis 50 einzelne Apps, die Tagwerk während deiner Fokuszeit nicht sperren soll."),
                    footerText: String(localized: "Öffne eine Kategorie, um einzelne Apps auszuwählen. Websites und ganze Kategorien sind keine Ausnahmen."),
                    isPresented: $showsPicker,
                    selection: Binding(get: { apps.value ?? FamilyActivitySelection(includeEntireCategory: false) },
                                       set: { if shield.canChooseProfileApps { apps.pick($0) } })
                )
            } else {
                Button("Bildschirmzeit freigeben") { shield.requestAccess(forProfile: true) }
                if shield.problem != nil {
                    Text("Dieses Profil startet ohne App-Sperre.").foregroundStyle(.secondaryText)
                }
            }
            if unavailable {
                Text("Die App-Auswahl ist gerade nicht lesbar. Beim Sichern bleibt sie unverändert.")
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if apps.value != nil || unavailable {
                Button("App-Auswahl entfernen") { apps = .remove }
            }
            if !validSelection {
                Text("Wähle 1 bis 50 einzelne Apps ohne Kategorien oder Websites. Deine bisherige Auswahl bleibt erhalten.")
            }
        } header: {
            Text("App-Sperre")
        } footer: {
            Text("Nur auf diesem Gerät. Ohne gültige Auswahl bleibt die Sperre aus. Mit Auswahl sperrt iOS während der Fokuszeit alle anderen sperrbaren Apps.")
        }
    }

    private func addLabel() {
        let label = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty, !draft.labels.contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) {
            draft.labels.insert(label)
        }
        newLabel = ""
    }

    private func save() {
        guard existing == original else { return }
        addLabel()
        do {
            let profile = try shield.saveProfile(draft, selection: apps, in: focus.profiles)
            saved(profile)
        } catch { saveFailed = true }
    }
}
