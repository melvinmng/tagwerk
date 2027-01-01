import SwiftUI

/// Settings → Datensicherung → "Was wird gesichert?": three lists instead of long footers on the backup page.
struct BackupCoverageView: View {
    @Environment(AppEnvironment.self) private var environment
    /// Where the finance data stand in "Was wird gesichert?".
    private var finance: BackupFinanceCoverage.State {
        BackupFinanceCoverage.state(moduleEnabled: environment.settings.financeEnabled, hasData: environment.financeStore.hasData,
                                    encryptionEnabled: environment.settings.backupEncryptionEnabled,
                                    inBackup: environment.settings.financeInBackup)
    }


    var body: some View {
        List {
            if finance == .notBackedUp {
                Section {
                    Label("Finanzen fehlen in dieser Sicherung", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                    if !environment.settings.backupEncryptionEnabled {
                        NavigationLink { BackupEncryptionView() } label: { Text("Passwort festlegen") }
                    }
                    if !environment.settings.financeInBackup {
                        Text("Aktiviere zusätzlich die Sicherung in den Finanzeinstellungen.")
                    }
                }.listRowBackground(Color.orange.opacity(0.14))
            }
            Section {
                ForEach(backedUp, id: \.self) { Text($0) }
                if environment.settings.backupEncryptionEnabled {
                    Text(BackupCoverage.focusProfiles(encrypted: true))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(BackupCoverage.readingPlans(encrypted: true))
                    WrappingTextLabel(text: BackupCoverage.decisions(encrypted: true), identifier: "backup.decisions")
                    Text("Eigene Lernstapel und Lernkarten mit Bewertungsverlauf")
                    Text(BackupCoverage.playbooks(encrypted: true))
                    Text("Lernziele mit Einheiten und Abrufbewertungen")
                }
            } header: {
                Text("Gesichert")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Alles in einer einzelnen Datei. Beim Wiederherstellen werden die gesicherten Daten ersetzt.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                if !environment.settings.backupEncryptionEnabled {
                    WrappingTextLabel(text: BackupCoverage.decisions(encrypted: false), identifier: "backup.decisions")
                    Text(BackupCoverage.focusProfiles(encrypted: false))
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(notBackedUp, id: \.self) { Text($0) }
                if !environment.settings.backupEncryptionEnabled {
                    Text(BackupCoverage.readingPlans(encrypted: false))
                    Text("Eigene Lernstapel, Lernkarten und Bewertungen sind nur mit Backup-Passwort gesichert.")
                    Text(BackupCoverage.playbooks(encrypted: false))
                    Text("Lernziele werden nur mit Backup-Passwort gesichert.")
                }
                Text("Buch-PDFs bleiben separat. Importiere nach der Wiederherstellung dieselbe Datei, um sie wieder zu verknüpfen.")
            } header: {
                Text("Nicht gesichert")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Der Chatverlauf wird nicht gesichert. Tagwerk baut den Zwischenspeicher bei Bedarf neu auf.")
                    .foregroundStyle(.secondaryText)
            }

            Section {
                ForEach(Self.deviceBound, id: \.self) { Text($0) }
                Text("Die Sperre für Entscheidungen und Verknüpfungen mit Erinnerungslisten bleiben auf diesem Gerät.")
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("An dieses Gerät gebunden")
                    .foregroundStyle(.secondaryText)
            } footer: {
                Text("Angaben zu Kalendern, Erinnerungslisten und der Einkaufsliste werden übernommen; fehlen sie auf dem Gerät, verhält sich Tagwerk wie bei einer fehlenden Liste.")
                    .foregroundStyle(.secondaryText)
            }
        }
        .opaqueNavigationBar()
        .navigationTitle("Was wird gesichert?")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var backedUp: [String] {
        Self.backedUpBase + (finance == .backedUp ? [String(localized: "Finanzen (verschlüsselt)")] : [])
            + (environment.settings.backupEncryptionEnabled ? [String(localized: "Schlafverlauf aus Tagwerk (verschlüsselt)"),
                                                              String(localized: "Experimente mit Fragen, Tagespaaren und Fazit (verschlüsselt)")] : [])
    }

    private var notBackedUp: [String] {
        Self.notBackedUpBase + (finance == .notBackedUp ? [String(localized: "Finanzen: nur in einer verschlüsselten Sicherung")] : [])
            + (environment.settings.backupEncryptionEnabled ? [] : [String(localized: "Schlafverlauf aus Tagwerk nur mit Verschlüsselung"),
                                                                   String(localized: "Persönliche Experimente nur mit Verschlüsselung")])
    }

    private static var backedUpBase: [String] {
        [String(localized: "Aufgaben, Zuordnungen zu Tagen und Wiederholungen"),
         String(localized: "Notizen mit ihren Bildern und Dateien"),
         String(localized: "Tagebuch und Bible Study (wenn der Schalter an ist)"),
         String(localized: "Gewohnheiten, Routinen und Reflexionen"),
         String(localized: "Freunde mit Verlauf und Notizen"),
         String(localized: "Warte-Vermerke mit Person und Notiz"),
         String(localized: "Mahlzeiten, Rezepte und Einkaufsliste"),
         String(localized: "Wecker und Weckmissionen"),
         String(localized: "Fokus-Sitzungen und Einstellungen")]
    }

    private static var notBackedUpBase: [String] {
        [String(localized: "Chatverlauf mit dem Assistenten"),
         String(localized: "Zwischenspeicher (GitHub, Jira, Vorschläge der Planung)")]
    }

    private static var deviceBound: [String] {
        [String(localized: "Anmeldung bei ChatGPT, GitHub und Jira"),
         String(localized: "Zugriff auf Kalender, Erinnerungen und Health"),
         String(localized: "Bildschirmzeit-Freigabe, App-Auswahl und laufender Fokus"),
         String(localized: "Das Passwort der Sicherung: Tagwerk speichert nur den Schlüssel im Schlüsselbund dieses iPhones, nie das Passwort"),
         String(localized: "Der Sicherungsordner dieses iPhones")]
    }
}

/// Where the finance data stand in the list "Was wird gesichert?". Shown only while the area is on or holds data, so a user who never
/// switched it on sees nothing new.
enum BackupFinanceCoverage {
    enum State: Equatable {
        case hidden
        /// In an encrypted backup.
        case backedUp
        /// Not in any file written now: the backup is not encrypted or the finance switch for it is off.
        case notBackedUp
    }

    static func state(moduleEnabled: Bool, hasData: Bool, encryptionEnabled: Bool, inBackup: Bool) -> State {
        guard moduleEnabled || hasData else { return .hidden }
        return encryptionEnabled && inBackup ? .backedUp : .notBackedUp
    }
}
