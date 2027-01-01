import SwiftUI

struct CloudSection: View {
    let cloud: CloudSync
    @State private var presentedReview: CloudConflictReview?

    var body: some View {
        Section {
            Toggle("iCloud-Synchronisation", isOn: Binding(get: { cloud.enabled }, set: cloud.setEnabled))
                .disabled(cloud.running)
            if cloud.running {
                ProgressView("Abgleich läuft …")
            } else if let failure = cloud.failure {
                Label(message(failure), systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                if failure == .conflict, let review = cloud.review {
                    Button("Konflikte prüfen (\(review.items.count))") { presentedReview = review }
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
            WrappingTextLabel.footnote("Deine private iCloud synchronisiert Fokusprofile mit Timer, Anspruch und Aufgabenfiltern. Die App-Auswahl und laufende Sitzungen bleiben auf diesem Gerät.")
            WrappingTextLabel.footnote("Auch persönliche Experimente mit Fragen, Antworten und Fazit werden über deine private iCloud synchronisiert.")
            WrappingTextLabel.footnote("Playbooks werden mit allen Schritten und Notizen abgeglichen. Der gewählte Zieltermin und die Auswahl in der Vorschau bleiben auf diesem Gerät.")
            WrappingTextLabel.footnote("Lernziele, Einheiten und Abrufbewertungen werden auch bei ausgeblendetem Modul mit deiner privaten iCloud abgeglichen.")
            WrappingTextLabel.footnote("Auch gesperrte Entscheidungen und Prüfungen werden über dein privates iCloud-Konto abgeglichen. Übernommene Karten sind zunächst gesperrt.")
            WrappingTextLabel.footnote("Der Abgleich umfasst auch abgeschlossene Schlafzeiten aus Tagwerk und die Anzahl möglicher Schnarchphasen. Daten aus Health, Chats, Wecker, laufende Timer und Anmeldungen bleiben ausgenommen. Kalender, Erinnerungen, GitHub und Jira werden nach Freigabe erneut geladen.")
        }
        .sheet(item: $presentedReview) { presented in
            if let current = cloud.review {
                CloudConflictSheet(review: current, changed: !presented.matches(current), running: cloud.running) {
                    presentedReview = current
                } onChoose: { choice in
                    let resolution = CloudResolution(review: current, choice: choice)
                    Task { await cloud.sync(resolution: resolution) }
                }
            }
        }
        .onChange(of: cloud.review == nil) { _, cleared in
            if cleared { presentedReview = nil }
        }
    }

    private func message(_ failure: CloudFailure) -> String {
        switch failure {
        case .unavailable: String(localized: "Abgleich ausstehend. Prüfe die iCloud-Anmeldung, die Verbindung und den Speicherplatz.")
        case .accountChanged: String(localized: "Der Apple Account hat gewechselt. Melde dich mit dem bisherigen Account an, um fortzufahren.")
        case .missingSnapshot: String(localized: "Der bisherige Stand fehlt in iCloud. Der Abgleich wurde zum Schutz deiner Daten angehalten.")
        case .invalidData: String(localized: "Die Daten konnten nicht vollständig gelesen werden. Der Abgleich wurde angehalten.")
        case .newerVersion: String(localized: "Aktualisiere Tagwerk auf allen Geräten. Diese Version kann den neueren iCloud-Stand nicht lesen. Der Abgleich ist angehalten.")
        case .conflict: String(localized: "Einträge wurden auf beiden Geräten unterschiedlich geändert. Der Abgleich wartet auf deine Entscheidung.")
        case .changed: String(localized: "Der Stand hat sich geändert. Tagwerk versucht es erneut.")
        case .overlappingExperiments: String(localized: "Die Zeiträume zweier Experimente überschneiden sich. Prüfe beide Versuche vor dem nächsten Abgleich. Einen laufenden oder geplanten Versuch kannst du vorzeitig beenden. Deine Einträge bleiben erhalten.")
        case .protectionRequired: String(localized: "Richte einen Gerätecode ein, damit geschützte Inhalte gesperrt bleiben.")
        }
    }
}

private struct CloudConflictSheet: View {
    @Environment(\.dismiss) private var dismiss
    let review: CloudConflictReview
    let changed: Bool
    let running: Bool
    let onReview: () -> Void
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

                if review.items.contains(where: { FocusProfileCloud.isProfile($0.key) }) {
                    Text("Die Auswahl gilt jeweils für das ganze Fokusprofil. Bei geänderten Profilen musst du erlaubte Apps auf diesem Gerät neu wählen.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if review.items.contains(where: { $0.key.hasPrefix(ExperimentBackup.modelName + "/") }) {
                    Text("Bei einem Experiment gilt die Auswahl für den ganzen Versuch mit allen Tagespaaren und dem Fazit.")
                        .font(.subheadline)
                }
                if !review.items.isEmpty {
                    Section {
                        ForEach(review.items) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                if item.title != item.category {
                                    Text(item.category)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondaryText)
                                }
                                Text(item.title)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(detailText(for: item))
                                    .font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .foregroundStyle(.secondaryText)
                            }
                            .padding(.vertical, 2)
                            .accessibilityElement(children: .combine)
                        }
                    } header: {
                        Text("Betroffene Einträge (\(review.items.count))")
                            .foregroundStyle(.secondaryText)
                    }
                }

                if running {
                    ProgressView("Abgleich läuft …")
                } else if changed {
                    Section {
                        Button("Aktuelle Konflikte prüfen", action: onReview)
                    } header: {
                        Text("Die Konflikte haben sich geändert. Prüfe die aktuelle Liste erneut.")
                    }
                } else {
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
