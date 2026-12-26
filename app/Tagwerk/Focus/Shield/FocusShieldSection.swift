import FamilyControls
import SwiftUI

struct FocusShieldSection: View {
    let shield: FocusShieldController
    @State private var showsPicker = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            WrappingToggle("Apps während des Fokus sperren", isOn: Binding(
                get: { shield.isEnabled || shield.isRequesting }, set: { shield.setEnabled($0) }
            ))
            .accessibilityIdentifier("focus.shield.toggle")

            if shield.isRequesting {
                Text("Bildschirmzeit-Zugriff wird geprüft …").foregroundStyle(.secondaryText)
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
                    headerText: String(localized: "Wähle bis zu 50 einzelne Apps, die während deiner Fokuszeit verfügbar bleiben."),
                    footerText: String(localized: "Öffne eine Kategorie, um einzelne Apps auszuwählen. Websites und ganze Kategorien sind keine Ausnahmen."),
                    isPresented: $showsPicker,
                    selection: Binding(get: { shield.selection }, set: { shield.select($0) })
                )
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
            Text("Mit deiner Bildschirmzeit-Freigabe sperrt Tagwerk während der Arbeitsphasen alle sperrbaren Apps außer deinen Ausnahmen. In Pausen und nach dem Ende sind sie wieder frei. Die Auswahl bleibt auf diesem Gerät und wird beim Ausschalten gelöscht.")
                .foregroundStyle(.secondaryText)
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
        case .selection: "Wähle höchstens 50 einzelne Apps ohne Kategorien oder Websites. Deine bisherige Auswahl bleibt erhalten."
        case .expired: "Die Ausnahmen sind abgelaufen. Schalte die App-Sperre erneut ein und wähle deine Apps neu aus."
        }
    }
}
