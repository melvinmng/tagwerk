import SwiftUI

struct CloudSection: View {
    let cloud: CloudSync
    @State private var resolving = false

    var body: some View {
        Section {
            Toggle("iCloud-Synchronisation", isOn: Binding(get: { cloud.enabled }, set: cloud.setEnabled))
                .disabled(cloud.running)
            if cloud.running {
                ProgressView("Abgleich läuft …")
            } else if let failure = cloud.failure {
                Label(message(failure), systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                if failure == .conflict {
                    Button("Konflikte lösen") { resolving = true }
                }
            }
            if cloud.enabled {
                if let date = cloud.lastSync {
                    LabeledContent("Letzter Abgleich", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                Button("Jetzt abgleichen") { Task { await cloud.sync() } }
                    .disabled(cloud.running)
            }
        } header: {
            Text("iCloud")
        } footer: {
            Text("Standardmäßig gleicht Tagwerk Einstellungen, lokale Aufgaben, Planung, Routinen, Freunde, Finanzen und alle Notizen mit Anhängen über deinen Apple Account ab. Dazu gehören auch gesperrte Notizen und dein Tagebuch. Löschungen gelten auf allen verbundenen Geräten. Beim Ausschalten bleiben die Daten in iCloud.")
            Text("Gesundheitsdaten, Chats, Wecker und Anmeldungen bleiben ausgenommen. Kalender, Erinnerungen, GitHub und Jira werden nach Freigabe erneut geladen.")
        }
        .confirmationDialog("Welche Änderungen sollen bei Konflikten gelten?", isPresented: $resolving) {
            Button("Änderungen dieses Geräts übernehmen", role: .destructive) { Task { await cloud.sync(choice: .local) } }
            Button("Änderungen aus iCloud übernehmen", role: .destructive) { Task { await cloud.sync(choice: .remote) } }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Die Auswahl ersetzt die jeweils andere Fassung aller widersprüchlichen Einträge. Unabhängige Änderungen bleiben erhalten.")
        }
    }

    private func message(_ failure: CloudFailure) -> String {
        switch failure {
        case .unavailable: String(localized: "Abgleich ausstehend. Prüfe die iCloud-Anmeldung, die Verbindung und den Speicherplatz.")
        case .accountChanged: String(localized: "Der Apple Account hat gewechselt. Melde dich mit dem bisherigen Account an, um fortzufahren.")
        case .missingSnapshot: String(localized: "Der bisherige Stand fehlt in iCloud. Der Abgleich wurde zum Schutz deiner Daten angehalten.")
        case .invalidData: String(localized: "Die Daten konnten nicht vollständig gelesen werden. Der Abgleich wurde angehalten.")
        case .newerVersion: String(localized: "Aktualisiere Tagwerk, um den iCloud-Stand zu lesen.")
        case .conflict: String(localized: "Einträge wurden auf beiden Geräten unterschiedlich geändert. Der Abgleich wartet auf deine Entscheidung.")
        case .changed: String(localized: "Der Stand hat sich geändert. Tagwerk versucht es erneut.")
        case .protectionRequired: String(localized: "Richte einen Gerätecode ein, damit geschützte Inhalte gesperrt bleiben.")
        }
    }
}
