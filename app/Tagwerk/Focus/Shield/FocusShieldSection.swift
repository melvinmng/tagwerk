import FamilyControls
import SwiftUI

struct FocusShieldSection: View {
    let shield: FocusShieldController
    @State private var editing: FocusShieldMode?
    @State private var confirmsEmptySelection = false
    @State private var confirmsReset = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            WrappingToggle("Apps während des Fokus sperren", isOn: Binding(
                get: { shield.isEnabled }, set: { shield.setEnabled($0) }
            ))
            .accessibilityIdentifier("focus.shield.toggle")

            if shield.isRequesting {
                Text("Bildschirmzeit-Zugriff wird geprüft …").foregroundStyle(.secondaryText)
            } else if shield.isEnabled && !shield.hasVerifiedAccess {
                Button("Bildschirmzeit freigeben") { shield.requestAccess() }
                    .accessibilityIdentifier("focus.shield.authorize")
            } else if shield.isEnabled {
                choice(.selected)
                choice(.allExcept)
                if shield.canConfirmAll {
                    Button("Ohne eigene Ausnahmen fortfahren") { confirmsEmptySelection = true }
                        .accessibilityIdentifier("focus.shield.noExceptions")
                        .confirmationDialog("Ohne eigene Ausnahmen sperren?", isPresented: $confirmsEmptySelection, titleVisibility: .visible) {
                            Button("Ohne eigene Ausnahmen sperren") { shield.confirmWithoutExceptions() }
                            Button("Abbrechen", role: .cancel) {}
                        } message: {
                            Text("Während der Arbeitsphasen kann iOS alle sperrbaren Apps blockieren, auch Apps unter „Immer erlaubt“. Wähle wichtige Apps in Tagwerk aus, wenn du sie brauchst.")
                        }
                }
            }

            if shield.isConfigured {
                Button("App-Sperre zurücksetzen", role: .destructive) { confirmsReset = true }
                    .accessibilityIdentifier("focus.shield.reset")
                    .confirmationDialog("App-Sperre ausschalten und Auswahl auf diesem Gerät löschen?", isPresented: $confirmsReset, titleVisibility: .visible) {
                        Button("Ausschalten und löschen", role: .destructive) { shield.clearSelection() }
                        Button("Abbrechen", role: .cancel) {}
                    }
            }

            if let problem = shield.problem {
                Text(problem.descriptionText)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("focus.shield.problem")
                if problem == .access, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("Einstellungen öffnen") { openURL(url) }
                }
                if problem == .schedule {
                    Button("Erneut versuchen") { shield.retry() }.disabled(shield.isScheduling)
                }
            }
        } header: {
            Text("App-Sperre").foregroundStyle(.secondaryText)
        } footer: {
            if shield.isConfigured {
                WrappingTextLabel.footnote("Der Schalter pausiert die Sperre. Deine Auswahl bleibt nur auf diesem Gerät, bis du sie zurücksetzt. In Pausen und nach Fokusende gibt Tagwerk die Apps frei.")
            } else if shield.hasVerifiedAccess {
                WrappingTextLabel.footnote("Tagwerk übernimmt „Immer erlaubt“ nicht. Andere Bildschirmzeit-Regeln gelten weiterhin.")
            } else {
                WrappingTextLabel.footnote("Der Timer läuft ohne Sperre, bis du Bildschirmzeit freigibst und deine Auswahl bestätigst.")
            }
        }
        .sheet(item: $editing) { mode in
            FocusShieldPicker(mode: mode, draft: shield.selection(for: mode)) { selection in
                shield.select(selection, for: mode)
            }
        }
        .onChange(of: shield.hasVerifiedAccess) { if !shield.hasVerifiedAccess { editing = nil } }
    }

    private func choice(_ mode: FocusShieldMode) -> some View {
        let current = shield.isConfigured && shield.mode == mode
        let selection = shield.selection(for: mode)
        return Button { editing = mode } label: {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: current ? "checkmark.circle.fill" : "circle")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(mode.title)
                    if mode == .selected {
                        Text("Apps \(selection.applicationTokens.count) / 50 · Kategorien \(selection.categoryTokens.count) / 50")
                            .font(.subheadline).foregroundStyle(.secondaryText)
                    } else {
                        Text("Erlaubte Apps \(selection.applicationTokens.count) / 50")
                            .font(.subheadline).foregroundStyle(.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier(mode == .selected ? "focus.shield.selected" : "focus.shield.exceptions")
    }
}

private extension FocusShieldMode {
    var title: LocalizedStringResource {
        switch self {
        case .selected: "Nur ausgewählte Apps und Kategorien sperren"
        case .allExcept: "Alle außer erlaubten Apps sperren"
        }
    }
}

/// Keep edits local until Apply. Dismissing a picker cannot switch a running session.
private struct FocusShieldPicker: View {
    let mode: FocusShieldMode
    @State var draft: FamilyActivitySelection
    let apply: (FamilyActivitySelection) -> Void
    @Environment(\.dismiss) private var dismiss

    private var valid: Bool {
        mode.accepts(apps: draft.applicationTokens.count, categories: draft.categoryTokens.count,
                     websites: draft.webDomainTokens.count)
    }

    var body: some View {
        NavigationStack {
            FamilyActivityPicker(
                headerText: mode == .selected
                    ? String(localized: "Wähle bis zu 50 Apps und 50 Kategorien ohne Websites. Tagwerk lässt alle übrigen Apps frei.")
                    : String(localized: "Wähle 1 bis 50 einzelne Apps, die Tagwerk während deiner Fokuszeit nicht sperren soll."),
                footerText: mode == .selected
                    ? String(localized: "Eine Kategorie sperrt alle zugehörigen Apps. Andere Bildschirmzeit-Regeln gelten weiterhin.")
                    : String(localized: "Öffne eine Kategorie, um einzelne Apps auszuwählen. Websites und ganze Kategorien sind keine Ausnahmen."),
                selection: $draft
            )
            .safeAreaInset(edge: .bottom) {
                if !valid {
                    let problem: FocusShieldController.Problem = mode == .selected ? .blockedSelection : .selection
                    WrappingTextLabel.footnote(problem.descriptionText)
                        .padding().background(.bar)
                }
            }
            .navigationTitle(mode == .selected ? String(localized: "Gesperrte Apps") : String(localized: "Erlaubte Apps"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Übernehmen") {
                        apply(draft)
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
        }
    }
}

struct FocusShieldStatus: View {
    let shield: FocusShieldController
    let date: Date

    var body: some View {
        if shield.isEnabled || shield.problem != nil {
            Group {
                if shield.isScheduling || shield.isRequesting {
                    Label("App-Sperre wird vorbereitet …", systemImage: "hourglass")
                } else if shield.plan?.isWorking(at: date) == true {
                    Label("App-Sperre aktiv", systemImage: "lock.shield")
                } else if !shield.isEnabled || shield.problem == .schedule {
                    Label("Fokus läuft ohne App-Sperre", systemImage: "exclamationmark.triangle")
                } else if !shield.isConfigured || !shield.hasVerifiedAccess {
                    Label("Fokus läuft ohne App-Sperre", systemImage: "lock.open")
                } else {
                    Label("Apps freigegeben", systemImage: "lock.open")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private extension FocusShieldController.Problem {
    var descriptionText: LocalizedStringResource {
        switch self {
        case .access: "Bildschirmzeit hat den Zugriff nicht freigegeben. Du kannst den Timer ohne App-Sperre nutzen."
        case .unavailable: "Die App-Sperre ist hier nicht verfügbar. Der Fokus-Timer funktioniert weiterhin."
        case .storage: "Die App-Sperre konnte auf diesem Gerät nicht gespeichert werden. Sie wurde ausgeschaltet."
        case .schedule: "iOS konnte das automatische Ende der Sperre nicht einrichten. Die Apps bleiben frei."
        case .selection: "Wähle 1 bis 50 einzelne Apps ohne Kategorien oder Websites. Deine bisherige Auswahl bleibt erhalten."
        case .blockedSelection: "Wähle mindestens eine App oder Kategorie, höchstens je 50 und keine Websites. Deine bisherige Auswahl bleibt erhalten."
        case .expired: "Die Auswahl ist abgelaufen. Schalte die App-Sperre erneut ein und wähle neu."
        }
    }
}
