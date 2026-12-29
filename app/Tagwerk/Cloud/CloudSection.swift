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
                    Button("Konflikte prüfen (\(cloud.conflicts.count))") { resolving = true }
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
            Text("iCloud").foregroundStyle(.secondaryText)
        } footer: {
            Text("Standardmäßig gleicht Tagwerk Einstellungen, lokale Aufgaben, Planung, Routinen, Freunde, Finanzen und alle Notizen mit Anhängen über deinen Apple Account ab. Dazu gehören auch gesperrte Notizen und dein Tagebuch. Löschungen gelten auf allen verbundenen Geräten. Beim Ausschalten bleiben die Daten in iCloud.")
                .foregroundStyle(.secondaryText)
            Text("Gesundheitsdaten, Chats, Wecker und Anmeldungen bleiben ausgenommen. Kalender, Erinnerungen, GitHub und Jira werden nach Freigabe erneut geladen.")
                .foregroundStyle(.secondaryText)
        }
        .sheet(isPresented: $resolving) {
            CloudConflictSheet(conflicts: cloud.conflicts) { choice in
                resolving = false
                Task { await cloud.sync(choice: choice) }
            }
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

private struct CloudConflictSheet: View {
    @Environment(\.dismiss) private var dismiss
    let conflicts: [CloudConflictItem]
    let onChoose: (CloudChoice) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Diese Einträge wurden auf diesem Gerät und in iCloud unterschiedlich geändert. Unabhängige Änderungen bleiben in jedem Fall erhalten.")
                        .font(.subheadline)
                        .foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !conflicts.isEmpty {
                    Section {
                        ForEach(conflicts) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.category)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondaryText)
                                Text(item.title)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(detailText(for: item))
                                    .font(.caption)
                                    .foregroundStyle(.secondaryText)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("Betroffene Einträge (\(conflicts.count))")
                            .foregroundStyle(.secondaryText)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        onChoose(.local)
                    } label: {
                        Text("Änderungen dieses Geräts übernehmen")
                    }
                    Button(role: .destructive) {
                        onChoose(.remote)
                    } label: {
                        Text("Änderungen aus iCloud übernehmen")
                    }
                } footer: {
                    Text("Die Auswahl ersetzt die jeweils andere Fassung aller oben genannten Einträge.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .navigationTitle("iCloud-Konflikte")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
        }
    }

    private func detailText(for item: CloudConflictItem) -> String {
        let localLabel = item.localState == .deleted ? String(localized: "Dieses Gerät: gelöscht") : String(localized: "Dieses Gerät: geändert")
        let remoteLabel = item.remoteState == .deleted ? String(localized: "iCloud: gelöscht") : String(localized: "iCloud: geändert")
        return "\(localLabel) · \(remoteLabel)"
    }
}
