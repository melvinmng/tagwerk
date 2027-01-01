import SwiftUI

/// The rows of the comparison before a restore (DS4b): what this iPhone holds and what the file holds. Pure, so the rule "a file
/// without journal and Bible Study leaves them alone" is tested without a view.
enum RestoreComparison {
    struct Row: Equatable {
        let title: String
        let device: Int
        /// `nil`: the file does not touch this row, it stays as it is ("bleibt erhalten").
        let file: Int?

        var hasFewerEntriesInBackup: Bool {
            guard let file else { return false }
            return file < device
        }
    }

    static func rows(device: BackupService.Counts, inspection: BackupService.Inspection) -> [Row] {
        let file = inspection.counts
        var rows = [
            Row(title: String(localized: "Aufgaben"), device: device.tasks, file: file.tasks),
            Row(title: String(localized: "Notizen"), device: device.notes, file: file.notes),
            Row(title: String(localized: "Gewohnheiten"), device: device.habits, file: file.habits),
            Row(title: String(localized: "Mahlzeiten"), device: device.meals, file: file.meals),
            Row(title: String(localized: "Freunde"), device: device.friends, file: file.friends),
        ]
        // Accounts and items only, never an amount. The row stays out while neither side has finance data, so the sheet of a user
        // who never switched the area on shows nothing new. A file without finance data leaves the ones on the device alone.
        let fileHoldsFinance = inspection.header.includesFinance == true
        if device.finance > 0 || (fileHoldsFinance && file.finance > 0) {
            rows.append(Row(title: String(localized: "Finanzen"), device: device.finance, file: fileHoldsFinance ? file.finance : nil))
        }
        if device.studyGoals > 0 || file.studyGoals > 0 {
            rows.append(Row(title: String(localized: "Lernziele"), device: device.studyGoals,
                            file: inspection.entities.studyGoals?.count))
        }
        if device.sleepNights > 0 || file.sleepNights > 0 {
            rows.append(Row(title: String(localized: "Schlafverlauf"), device: device.sleepNights,
                            file: inspection.entities.sleepNights?.count))
        }
        if device.decks > 0 || file.decks > 0 {
            let recall = inspection.entities.recall
            rows.append(Row(title: String(localized: "Lernstapel"), device: device.decks, file: recall?.decks.count))
            rows.append(Row(title: String(localized: "Lernkarten"), device: device.cards, file: recall?.cards.count))
        }
        if !device.focusProfilesUnavailable, device.focusProfiles > 0 || file.focusProfiles > 0 {
            rows.append(Row(title: String(localized: "Fokusprofile"), device: device.focusProfiles,
                            file: inspection.entities.focusProfiles?.profiles.count))
        }
        if !device.experimentsUnavailable, device.experiments > 0 || file.experiments > 0 {
            rows.append(Row(title: String(localized: "Persönliche Experimente"), device: device.experiments,
                            file: inspection.entities.experiments?.count))
            rows.append(Row(title: String(localized: "Bewertete Versuchstage"), device: device.experimentRatings,
                            file: inspection.entities.experiments == nil ? nil : file.experimentRatings))
        }
        if device.playbooks > 0 || file.playbooks > 0 {
            rows.append(Row(title: String(localized: "Playbooks"), device: device.playbooks,
                            file: inspection.entities.playbooks?.count))
        }
        rows.append(Row(title: String(localized: "Tagebuch, Bible Study"), device: device.privateNotes,
                        file: inspection.header.includesPrivateNotes ? file.privateNotes : nil))
        return rows
    }

    /// The restore replaces the finance data on this iPhone (the file carries them and there are some), but the safety copy that
    /// Tagwerk writes before it cannot hold them because the encryption of the backup is off: nothing brings them back afterwards.
    static func warnsAboutFinance(device: BackupService.Counts, inspection: BackupService.Inspection, encryptionEnabled: Bool) -> Bool {
        inspection.header.includesFinance == true && device.finance > 0 && !encryptionEnabled
    }

    static func warnsAboutSleep(device: BackupService.Counts, inspection: BackupService.Inspection, encryptionEnabled: Bool) -> Bool {
        inspection.entities.sleepNights != nil && device.sleepNights > 0 && !encryptionEnabled
    }

    static func warnsAboutFocusProfiles(device: BackupService.Counts, inspection: BackupService.Inspection,
                                        encryptionEnabled: Bool) -> Bool {
        inspection.entities.focusProfiles != nil && device.focusProfiles > 0 && !encryptionEnabled
    }

    static func warnsAboutExperiments(device: BackupService.Counts, inspection: BackupService.Inspection,
                                      encryptionEnabled: Bool) -> Bool {
        inspection.entities.experiments != nil && device.experiments > 0 && !encryptionEnabled
    }
    static func warnsAboutPlaybooks(device: BackupService.Counts, inspection: BackupService.Inspection, encryptionEnabled: Bool) -> Bool {
        inspection.entities.playbooks != nil && device.playbooks > 0 && !encryptionEnabled
    }

    /// The moment the file was written; `nil` when the header holds no readable date.
    static func createdAt(_ inspection: BackupService.Inspection) -> Date? {
        ISO8601DateFormatter().date(from: inspection.header.createdAt)
    }
}

/// The sheet that opens after a file was chosen: shows both states side by side before anything is replaced. Replacing is the only
/// way; merging is not built. The copy of the current state and the restore itself stay with the caller.
struct RestoreComparisonSheet: View {
    let inspection: BackupService.Inspection
    let device: BackupService.Counts
    /// The encryption of the backup is on on this iPhone: the safety copy then holds the finance data too.
    var encryptionEnabled = true
    let onReplace: () -> Void
    let onCancel: () -> Void
    let onProtect: () -> Void

    private var warnsAboutFinance: Bool {
        RestoreComparison.warnsAboutFinance(device: device, inspection: inspection, encryptionEnabled: encryptionEnabled)
    }

    private var warnsAboutSleep: Bool {
        RestoreComparison.warnsAboutSleep(device: device, inspection: inspection, encryptionEnabled: encryptionEnabled)
    }

    private var warnsAboutDecisions: Bool {
        inspection.entities.decisions != nil && !encryptionEnabled
    }

    private var warnsAboutStudyGoals: Bool {
        inspection.entities.studyGoals != nil && device.studyGoals > 0 && !encryptionEnabled
    }

    private var warnsAboutPlaybooks: Bool {
        RestoreComparison.warnsAboutPlaybooks(device: device, inspection: inspection, encryptionEnabled: encryptionEnabled)
    }

    private var warnsAboutExperiments: Bool {
        RestoreComparison.warnsAboutExperiments(device: device, inspection: inspection, encryptionEnabled: encryptionEnabled)
    }

    private var warnsAboutFocusProfiles: Bool {
        RestoreComparison.warnsAboutFocusProfiles(device: device, inspection: inspection, encryptionEnabled: encryptionEnabled)
    }

    private var needsWarning: Bool { warnsAboutFinance || warnsAboutSleep || warnsAboutExperiments || warnsAboutPlaybooks || warnsAboutStudyGoals || warnsAboutDecisions || warnsAboutFocusProfiles }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(headline).font(.headline)
                    let rows = RestoreComparison.rows(device: device, inspection: inspection)
                    Text("Wird aus der Sicherung ersetzt").font(.headline).accessibilityAddTraits(.isHeader)
                    Text("Links steht die Anzahl auf dem iPhone, rechts die Anzahl in der Sicherung.")
                        .font(.footnote).foregroundStyle(.secondaryText)
                    if rows.contains(where: \.hasFewerEntriesInBackup) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orangeText)
                                .accessibilityHidden(true)
                            WrappingTextLabel(
                                text: String(localized: "Markierte Bereiche enthalten in der Sicherung weniger Einträge."),
                                style: .footnote, color: UIColor(Color.orangeText)
                            )
                        }
                    }
                    ForEach(rows.filter { $0.file != nil }, id: \.title) { row in
                        if let count = row.file {
                            LabeledContent(row.title) {
                                comparisonCount(row, fileCount: count)
                            }
                        }
                    }
                    if inspection.entities.decisions != nil {
                        WrappingTextLabel(text: String(localized: "Entscheidungen und Moduleinstellung werden ersetzt. Übernommene Karten sind zunächst gesperrt."),
                                          identifier: "restore.decisions")
                    }
                    if let profiles = inspection.entities.focusProfiles, device.focusProfiles > 0 || !profiles.profiles.isEmpty {
                        WrappingTextLabel.footnote("Neue und geänderte Fokusprofile starten ohne App-Sperre. Wähle erlaubte Apps auf diesem Gerät neu. Eine laufende Sitzung bleibt unverändert.")
                    }
                    if !encryptionEnabled, device.decks > 0, inspection.entities.recall != nil {
                        Text("Ohne Backup-Passwort enthält die Sicherheitskopie keine bisherigen Lernstapel und Lernkarten.")
                            .foregroundStyle(.orangeText)
                    }
                    if let library = inspection.readingLibrary, !library.books.isEmpty {
                        LabeledContent("Lesepläne in der Sicherung", value: library.books.count.formatted())
                        Text("Bei identischen PDFs wird der gespeicherte Lesestand übernommen. Andere Bücher bleiben erhalten.")
                            .font(.footnote).foregroundStyle(.secondaryText)
                        if !encryptionEnabled {
                            Text("Ohne Backup-Passwort enthält die Sicherheitskopie keine bisherigen Lesepläne.")
                                .foregroundStyle(.orangeText)
                        }
                    }
                    Divider()
                    Text("Bleibt erhalten").font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(rows.filter { $0.file == nil }, id: \.title) { row in
                        LabeledContent(row.title) {
                            Text(verbatim: String(row.device)).foregroundStyle(.secondaryText)
                        }
                    }
                    if inspection.entities.decisions == nil {
                        Text("Entscheidungen und Moduleinstellung").fixedSize(horizontal: false, vertical: true)
                    }
                    WrappingTextLabel(text: String(localized: "Nicht betroffen: Chatverlauf, Anmeldung bei ChatGPT, GitHub und Jira."),
                                      style: .footnote, color: UIColor(Color.secondaryText))
                    WrappingTextLabel(text: addedLater, style: .subheadline)
                    if device.focusProfilesUnavailable {
                        Text("Die Fokusprofile konnten nicht geladen werden.").foregroundStyle(.redText)
                    }
                    if device.experimentsUnavailable {
                        Text("Die Experimente konnten nicht geladen werden.").foregroundStyle(.redText)
                    }
                    if needsWarning {
                        VStack(alignment: .leading, spacing: 10) {
                            if warnsAboutFinance {
                                Label("Keine Kopie der bisherigen Finanzdaten", systemImage: "exclamationmark.triangle")
                                    .font(.headline).foregroundStyle(.orangeText)
                                WrappingTextLabel(
                                    text: String(localized: "Die Finanzdaten auf diesem iPhone werden ersetzt. Die Sicherheitskopie enthält sie nicht, weil die Verschlüsselung der Sicherung aus ist."),
                                    identifier: "restore.financeWarning"
                                )
                            }
                            if warnsAboutStudyGoals {
                                WrappingTextLabel(
                                    text: String(localized: "Die Lernziele werden ersetzt. Ohne Verschlüsselung enthält die Sicherheitskopie keine bisherigen Lernziele."),
                                    identifier: "restore.studyWarning"
                                )
                            }
                            if warnsAboutSleep {
                                WrappingTextLabel(
                                    text: String(localized: "Der Schlafverlauf auf diesem iPhone wird ersetzt. Ohne Verschlüsselung enthält die Sicherheitskopie den bisherigen Verlauf nicht."),
                                    identifier: "restore.sleepWarning"
                                )
                            }
                            if warnsAboutFocusProfiles {
                                WrappingTextLabel(
                                    text: String(localized: "Die Fokusprofile auf diesem iPhone werden ersetzt. Ohne Verschlüsselung enthält die Sicherheitskopie keine bisherigen Fokusprofile."),
                                    identifier: "restore.focusProfilesWarning"
                                )
                            }
                            if warnsAboutExperiments {
                                WrappingTextLabel(
                                    text: String(localized: "Die Experimente auf diesem iPhone werden ersetzt. Ohne Verschlüsselung enthält die Sicherheitskopie keine bisherigen Experimente."),
                                    identifier: "restore.experimentsWarning"
                                )
                            }
                            if warnsAboutPlaybooks {
                                WrappingTextLabel(
                                    text: String(localized: "Die Playbooks auf diesem iPhone werden ersetzt. Ohne Verschlüsselung enthält die Sicherheitskopie die bisherigen Vorlagen nicht."),
                                    identifier: "restore.playbooksWarning"
                                )
                            }
                            if warnsAboutDecisions {
                                WrappingTextLabel(
                                    text: String(localized: "Ohne Backup-Passwort enthält die Sicherheitskopie keine bisherigen Entscheidungen oder Prüfungen."),
                                    identifier: "restore.decisionWarning"
                                )
                            }
                            Button(action: onProtect) {
                                Text("Abbrechen und Verschlüsselung öffnen")
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .primaryFormAction()
                            .accessibilityIdentifier("restore.protect")
                        }
                        .padding(12)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }
                    Button(role: .destructive, action: onReplace) {
                        Text(needsWarning ? String(localized: "Trotzdem ersetzen") : String(localized: "Daten ersetzen"))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .secondaryFormAction()
                    .tint(.redText)
                    .disabled((device.experimentsUnavailable && inspection.entities.experiments != nil)
                              || (device.focusProfilesUnavailable && (encryptionEnabled || inspection.entities.focusProfiles != nil)))
                    .accessibilityIdentifier("restore.replace")
                }
                .padding(16)
            }
            .opaqueNavigationBar(Color(.systemBackground))
            .navigationTitle("Wiederherstellen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel, action: onCancel) }
            }
        }
    }

    private func comparisonCount(_ row: RestoreComparison.Row, fileCount: Int) -> some View {
        let isLower = row.hasFewerEntriesInBackup
        let isEqual = row.device == fileCount
        let countColor: Color = isEqual ? .secondaryText : .primary
        return HStack(spacing: 4) {
            if isLower {
                Image(systemName: "exclamationmark.triangle")
            }
            Text("\(row.device) → \(fileCount)").monospacedDigit()
                .fontWeight(isEqual ? .regular : .semibold)
        }
        .foregroundStyle(isLower ? Color.orangeText : countColor)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isLower
            ? Text("Weniger Einträge in der Sicherung. Auf dem iPhone \(row.device), in der Sicherung \(fileCount)")
            : Text("Auf dem iPhone \(row.device), in der Sicherung \(fileCount)"))
    }

    private var headline: String {
        guard let date = RestoreComparison.createdAt(inspection) else { return String(localized: "Sicherung") }
        return String(localized: "Sicherung vom \(date.formatted(date: .abbreviated, time: .shortened))")
    }

    private var addedLater: String {
        let date = RestoreComparison.createdAt(inspection).map { $0.formatted(date: .abbreviated, time: .omitted) }
            ?? inspection.header.createdAt
        return String(localized: "In den ersetzten Bereichen gehen Änderungen seit dem \(date) verloren. Tagwerk legt vorher eine Sicherheitskopie an.")
    }
}
