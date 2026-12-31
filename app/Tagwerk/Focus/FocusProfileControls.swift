import FamilyControls
import SwiftUI
import TagwerkCore

struct FocusProfileControls: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsProfiles = false
    @State private var allowedApps = 0
    @State private var editing: FocusProfile?
    let profile: FocusProfile?
    let task: TaskItem?
    let originalTask: TaskItem?
    let allowsTaskSelection: Bool
    let select: (FocusProfile?) -> Void
    let chooseTask: (TaskItem?) -> Void

    private var focus: FocusTimerModel { environment.focus }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { showsProfiles = true } label: {
                FormActionLabel(verbatim: profile?.name ?? String(localized: "Fokusprofil wählen"),
                                systemImage: "person.crop.circle")
            }
            .accessibilityLabel("Fokusprofil wählen")
            .accessibilityValue(Text(verbatim: profile?.name ?? String(localized: "Ohne Profil")))
            .accessibilityIdentifier("focus.profile.choose")
            .sheet(isPresented: $showsProfiles) { profilePicker.modifier(UITestAppearance()) }

            if let profile, !focus.profiles.catalog.profiles.contains(profile) {
                Text("Das Fokusprofil wurde geändert oder gelöscht. Wähle das Profil erneut.")
                    .foregroundStyle(.redText)
            } else if let profile {
                if !profile.taskFilter.isEmpty {
                    FocusTaskFilterSummary(name: profile.name, filter: profile.taskFilter)
                        .accessibilityIdentifier("focus.profile.filter")
                }
                Button { editing = profile } label: {
                    FormActionLabel("Profil bearbeiten", systemImage: "pencil")
                }
                .accessibilityIdentifier("focus.profile.edit")
                if allowsTaskSelection {
                    NavigationLink {
                        FocusProfileTaskPicker(profile: profile, selected: task?.id, choose: chooseTask)
                    } label: {
                        FormActionLabel("Aufgabe wählen", systemImage: "checklist")
                    }
                    .accessibilityValue(Text(verbatim: task?.title ?? String(localized: "Ohne Aufgabe")))
                    .accessibilityIdentifier("focus.profile.tasks")
                    if task == nil {
                        if let originalTask, !profile.matches(originalTask) {
                            Text("Die ursprüngliche Aufgabe passt nicht zum Profil. Du kannst frei starten oder eine andere Aufgabe wählen.")
                                .accessibilityIdentifier("focus.profile.excluded")
                        } else {
                            Text("Ohne Aufgabe")
                        }
                    }
                }
                if let level = focus.load(for: task, profile: profile) {
                    Text("Anspruch · \(TaskLoadText.choiceName(level))")
                        .accessibilityIdentifier("focus.profile.load")
                }
                Group {
                    if allowedApps > 0, focus.shield.problem != .access {
                        Text("Erlaubte Apps · \(allowedApps)")
                    } else if focus.profiles.selectionID(for: profile) != nil && focus.shield.needsProfileVerification {
                        Text("Tagwerk prüft die gespeicherte App-Auswahl beim Start.")
                    } else {
                        Text("Dieses Profil startet ohne App-Sperre.")
                    }
                }
                .onChange(of: focus.profiles.selectionID(for: profile), initial: true) { refreshAllowedApps(profile) }
                .onChange(of: focus.shield.hasVerifiedAccess) { refreshAllowedApps(profile) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { refreshAllowedApps(profile) }
                }
            }
        }
        .sheet(item: $editing) { existing in
            NavigationStack {
                FocusProfileEditor(profile: existing, focus: focus) { updated in
                    editing = nil
                    select(updated)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { editing = nil } }
                }
            }
            .modifier(UITestAppearance())
        }
        .font(.subheadline)
        .foregroundStyle(.secondaryText)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func refreshAllowedApps(_ profile: FocusProfile) {
        let id = focus.profiles.selectionID(for: profile)
        allowedApps = focus.shield.profileSelection(id)?.applicationTokens.count ?? 0
    }

    private var profilePicker: some View {
        NavigationStack {
            List {
                if focus.profiles.unreadable {
                    Text("Die Fokusprofile konnten nicht geladen werden. Du kannst ohne Profil starten.")
                } else {
                    NavigationLink {
                        FocusProfileEditor(profile: FocusProfile(timer: environment.settings.focusTimerSettings),
                                           isNew: true, focus: focus, saved: apply)
                    } label: {
                        FormActionLabel("Neues Fokusprofil", systemImage: "plus")
                    }
                    .accessibilityIdentifier("focus.profile.new")
                }
                choice(nil)
                ForEach(focus.profiles.catalog.profiles) { item in choice(item) }
                Section { FocusProfilePreferenceLink() }
            }
            .navigationTitle("Fokusprofile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { showsProfiles = false } }
            }
        }
    }

    private func choice(_ item: FocusProfile?) -> some View {
        let selected = item?.id == profile?.id
        return Button { apply(item) } label: {
            HStack {
                Text(verbatim: item?.name ?? String(localized: "Ohne Profil"))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(item == nil ? "focus.profile.none" : "focus.profile.item")
    }

    private func apply(_ value: FocusProfile?) {
        select(value)
        showsProfiles = false
    }
}

private struct FocusProfileTaskPicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let profile: FocusProfile
    let selected: TaskID?
    let choose: (TaskItem?) -> Void

    var body: some View {
        let matches = environment.taskList.focusItems(matching: profile.taskFilter)
        List {
            Button("Ohne Aufgabe") { choose(nil); dismiss() }
                .accessibilityAddTraits(selected == nil ? .isSelected : [])
            if matches.isEmpty {
                Text("Keine offene Aufgabe passt zu diesem Profil.")
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("focus.profile.empty")
            }
            ForEach(matches) { item in
                Button { choose(item); dismiss() } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.title).fixedSize(horizontal: false, vertical: true)
                        Text(verbatim: item.container.name).font(.subheadline).foregroundStyle(.secondaryText)
                    }
                }
                .accessibilityAddTraits(selected == item.id ? .isSelected : [])
                .accessibilityIdentifier("focus.profile.task")
            }
        }
        .navigationTitle("Aufgabe wählen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
