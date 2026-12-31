import FamilyControls
import SwiftUI

struct FocusShieldSection: View {
    let shield: FocusShieldController
    @State private var showsPicker = false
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
                Button { showsPicker = true } label: {
                    LabeledContent("Erlaubte Apps") {
                        Text(verbatim: "\(shield.exceptions.count) / \(FocusShieldState.maximumExceptions)")
                            .monospacedDigit()
                    }
                }
                .accessibilityIdentifier("focus.shield.exceptions")
                .familyActivityPicker(
                    title: String(localized: "Erlaubte Apps"),
                    headerText: String(localized: "Wähle 1 bis 50 einzelne Apps, die Tagwerk während deiner Fokuszeit nicht sperren soll."),
                    footerText: String(localized: "Öffne eine Kategorie, um einzelne Apps auszuwählen. Websites und ganze Kategorien sind keine Ausnahmen."),
                    isPresented: $showsPicker,
                    selection: Binding(get: { shield.selection }, set: { shield.select($0) })
                )
                if !shield.isConfigured {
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
                WrappingTextLabel.footnote("Tagwerk kann „Immer erlaubt“ nicht auslesen. Wähle deine Ausnahmen einmal hier aus. Andere Bildschirmzeit-Regeln gelten weiterhin.")
            } else {
                WrappingTextLabel.footnote("Der Timer läuft ohne Sperre, bis du Bildschirmzeit freigibst und deine Auswahl bestätigst.")
            }
        }
    }
}

struct FocusShieldStatus: View {
    let shield: FocusShieldController
    let date: Date

    var body: some View {
        if shield.usesProfile || shield.isEnabled || shield.problem != nil {
            Group {
                if shield.isScheduling || shield.isRequesting {
                    Label("App-Sperre wird vorbereitet …", systemImage: "hourglass")
                } else if shield.plan?.isWorking(at: date) == true {
                    Label("App-Sperre aktiv", systemImage: "lock.shield")
                } else if shield.usesProfile && (!shield.isEnabled || shield.problem != nil) {
                    Label("Fokus läuft ohne App-Sperre", systemImage: "lock.open")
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
        case .expired: "Die Ausnahmen sind abgelaufen. Schalte die App-Sperre erneut ein und wähle deine Apps neu aus."
        }
    }
}
