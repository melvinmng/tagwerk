import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

struct LearningFileRequest: Identifiable {
    let id = UUID()
    let url: URL

    init?(_ url: URL) {
        guard url.isFileURL, ["md", "markdown", "rem", "apkg", "zip", "tar", "tgz", "gz", "json"].contains(url.pathExtension.lowercased())
        else { return nil }
        self.url = url
    }
}

struct LearningTransferView: View {
    var initialFile: URL?
    @State private var openedFile = false
    private enum PickerAction { case file, folder, report }

    private struct Selection {
        let url: URL
        let folder: Bool
        let source: LearningTransfer.Source
        let plan: LearningTransfer.Plan
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var action = PickerAction.file
    @State private var picking = false
    @State private var selection: Selection?
    @State private var policy = LearningTransfer.Policy.skip
    @State private var history: [LearningTransfer.Entry] = []
    @State private var undoing: LearningTransfer.Entry?
    @State private var request: UUID?
    @State private var message: String?
    @State private var failure: String?

    private var transfer: LearningTransfer { .local(environment) }
    private var enabled: Bool { environment.modules.isEnabled(.recall) && environment.modules.isEnabled(.notes) }
    private var encrypted: Bool { environment.settings.backupEncryptionEnabled && environment.backup.hasKey }

    var body: some View {
        Group {
            if enabled {
                RecallContent { library in
                    Form {
                        inputSection
                        if request != nil { ProgressView("Dateien werden geprüft …") }
                        if let selection { confirmation(selection) }
                        if let message { Text(verbatim: message).accessibilityIdentifier("learning.transfer.result") }
                        historySection
                    }
                    .disabled(request != nil)
                    .onChange(of: library) { invalidate() }
                    .onChange(of: environment.notes.revision) { invalidate() }
                }
            } else {
                Text("Aktiviere Notizen und Lernkarten, um Lerninhalte zu importieren.")
            }
        }
        .navigationTitle("Lerninhalte importieren")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard enabled else { return }
            reload()
            if !openedFile, let initialFile, LearningFileRequest(initialFile) != nil {
                openedFile = true
                load(initialFile, folder: false)
            }
        }
        .onDisappear { request = nil }
        .onChange(of: enabled) { if !enabled { request = nil; selection = nil } }
        .fileImporter(isPresented: $picking, allowedContentTypes: action == .file ? [.data] : [.folder]) { result in
            do {
                let url = try result.get()
                if action == .report {
                    guard enabled, let selection else { throw RecallStore.Failure.changed }
                    try LearningTransferFiles.writeReport(selection.source.input.exportIssues(), to: url)
                    message = String(localized: "Diagnose gespeichert.")
                } else {
                    load(url, folder: action == .folder)
                }
            } catch { failure = describe(error) }
        }
        .alert("Lerninhalte importieren", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
               presenting: failure) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: $0) }
        .confirmationDialog("Import rückgängig machen?", isPresented: Binding(
            get: { undoing != nil }, set: { if !$0 { undoing = nil } }), presenting: undoing) { entry in
            Button("Import rückgängig machen", role: .destructive) { undo(entry) }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Geänderte, später bewertete oder weiterverwendete Inhalte bleiben erhalten. Vorher wird eine verschlüsselte Sicherheitskopie gespeichert.")
        }
    }

    private var inputSection: some View {
        Section {
            Button { pick(.file) } label: {
                FormActionLabel("Datei für Vorschau auswählen", systemImage: "doc")
            }
            .accessibilityIdentifier("learning.transfer.file")
            Button { pick(.folder) } label: {
                FormActionLabel("Ordner für Vorschau auswählen", systemImage: "folder")
            }
            .accessibilityIdentifier("learning.transfer.folder")
        } footer: {
            Text("RemNote (.rem, JSON), Markdown (.md, Ordner, ZIP) oder Anki (.apkg). Medien werden nur aus der Auswahl gelesen.")
        }
    }

    @ViewBuilder private func confirmation(_ item: Selection) -> some View {
        let input = item.source.input
        let plan = item.plan
        Section("Vorschau") {
            Text(verbatim: item.url.lastPathComponent).font(.headline)
            Text("Notizen: \(input.documents.count) · Stapel: \(input.library.decks.count) · Karten: \(input.library.cards.count)")
            Text("Mit Verlauf: \(input.cardsWithHistory) · Starten als neu: \(input.newCards)")
            Text("Einfache Karten: \(input.kindCounts[.basic, default: 0]) · Beide Richtungen: \(input.kindCounts[.bidirectional, default: 0])")
            Text("Lückentexte: \(input.kindCounts[.cloze, default: 0]) · Mehrzeilig: \(input.kindCounts[.multiLine, default: 0])")
            let paths = input.documents.isEmpty
                ? input.library.decks.prefix(8).compactMap { input.deckPaths[$0.id] }
                : input.documents.prefix(8).map(\.path)
            ForEach(paths.indices, id: \.self) { index in
                Text(verbatim: paths[index].joined(separator: " › ")).lineLimit(4)
            }
            if let first = input.library.cards.first {
                Text(verbatim: String(first.front.prefix(120)) + " → " + String(first.back.prefix(120)))
            }
        }
        if !input.issues.isEmpty { diagnostics(input) }
        Section {
            Picker("Bei vorhandenen Inhalten", selection: $policy) {
                Text("Überspringen").tag(LearningTransfer.Policy.skip)
                Text("Nur neue hinzufügen").tag(LearningTransfer.Policy.addNew)
                Text("Text aktualisieren und Lernstand behalten").tag(LearningTransfer.Policy.updateText)
            }
            .pickerStyle(.navigationLink)
            .accessibilityIdentifier("learning.transfer.policy")
            .onChange(of: policy) { replan(item) }
            Text("Nur eindeutige Kennungen erlauben Textänderungen. Geänderte Markdown-Notizen und mehrdeutige Zuordnungen werden übersprungen.")
            Text("Neue Karten: \(plan.addedCards) · Aktualisiert: \(plan.updatedCards) · Übersprungen: \(plan.skippedCards)")
            Text("Neue Notizen: \(plan.batch.notes.count - plan.batch.priorNotes.count) · Aktualisiert: \(plan.batch.priorNotes.count) · Übersprungen: \(plan.skippedNotes)")
            Text("Neue Ordner: \(plan.batch.folders.count) · Neue Stapel: \(plan.batch.decks.count) · Anhänge: \(plan.batch.media.count)")
            if plan.isEmpty {
                Text("Keine sicheren Änderungen für diese Auswahl.")
            } else {
                Button("Import bestätigen") { commit(item) }
                    .frame(minHeight: 44)
                    .disabled(!encrypted)
                    .accessibilityIdentifier("learning.transfer.confirm")
            }
        } header: {
            Text("Konflikte: \(plan.conflicts)")
        } footer: {
            if encrypted {
                Text("Vor jeder Änderung wird eine verschlüsselte lokale Sicherheitskopie angelegt. Die Rücknahme benötigt den aktuellen Sicherungsschlüssel.")
            } else {
                Text("Aktiviere die Verschlüsselung der Datensicherung, bevor du importierst oder einen Import rückgängig machst.")
            }
        }
    }

    private func diagnostics(_ input: LearningImportPreview) -> some View {
        let counts = input.issueCounts
        return Section {
            ForEach(counts.keys.sorted { $0.rawValue < $1.rawValue }, id: \.self) { code in
                LabeledContent(issue(code), value: String(counts[code, default: 0]))
            }
            Button("Diagnose als Klartext speichern") { pick(.report) }
                .frame(minHeight: 44)
                .accessibilityIdentifier("learning.transfer.report")
        } header: {
            Text("Diagnose")
        } footer: {
            Text("Die unverschlüsselte JSON-Datei enthält Fehlercodes und pseudonyme Kennungen. Wer Zugriff auf den Zielordner hat, kann sie lesen.")
        }
    }

    @ViewBuilder private var historySection: some View {
        if !history.isEmpty {
            Section {
                ForEach(history) { entry in
                    Button { undoing = entry } label: {
                        VStack(alignment: .leading) {
                            Text(entry.date, format: .dateTime.day().month().year().hour().minute().second())
                            Text("Import rückgängig machen").font(.callout)
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityIdentifier("learning.transfer.undo")
                    .disabled(!encrypted)
                }
            } header: {
                Text("Importverlauf")
            } footer: {
                Text("Der Verlauf liegt verschlüsselt auf diesem iPhone. Nach einem Schlüsselwechsel können frühere Importe nicht mehr direkt rückgängig gemacht werden.")
            }
        }
    }

    private func pick(_ value: PickerAction) {
        message = nil
        action = value
        if value != .report { selection = nil; policy = .skip }
        picking = true
    }

    private func load(_ url: URL, folder: Bool) {
        let id = UUID()
        request = id
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try LearningTransferFiles.preview(url, folder: folder) }
            }.value
            guard request == id, enabled else { return }
            request = nil
            do {
                let source = try result.get()
                selection = Selection(url: url, folder: folder, source: source, plan: try transfer.preview(source, policy: policy))
            } catch { failure = describe(error) }
        }
    }

    private func replan(_ item: Selection) {
        do {
            selection = Selection(url: item.url, folder: item.folder, source: item.source,
                                  plan: try transfer.preview(item.source, policy: policy))
        } catch { selection = nil; failure = describe(error) }
    }

    private func commit(_ item: Selection) {
        let id = UUID()
        request = id
        let url = item.url
        let folder = item.folder
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try LearningTransferFiles.digest(url, folder: folder) }
            }.value
            guard request == id, enabled else { return }
            request = nil
            guard selection?.plan.id == item.plan.id else { return }
            selection = nil
            message = nil
            do {
                try transfer.commit(item.plan, digest: result.get())
                message = String(localized: "Import abgeschlossen.")
                reload()
            } catch { failure = describe(error) }
        }
    }

    private func invalidate() {
        guard selection != nil else { return }
        selection = nil
        failure = recallMessage(RecallStore.Failure.changed)
    }

    private func reload() {
        do { history = try transfer.history() }
        catch { failure = describe(error) }
    }

    private func undo(_ entry: LearningTransfer.Entry) {
        selection = nil
        message = nil
        do {
            let result = try transfer.undo(entry.id)
            message = String(localized: "Rücknahme geprüft. Geänderte, fehlende oder weiterverwendete Einträge übersprungen: \(result.preserved).")
            if result.cleanupFailed { failure = describe(LearningTransfer.Failure.cleanup) }
            reload()
        } catch { failure = describe(error) }
    }

    private func describe(_ error: Error) -> String {
        switch error {
        case LearningTransfer.Failure.encryption, is BackupCrypto.CryptoError:
            String(localized: "Der passende Sicherungsschlüssel fehlt oder die verschlüsselte Datei ist beschädigt.")
        case LearningTransfer.Failure.safetyCopy:
            String(localized: "Die verschlüsselte Sicherheitskopie konnte nicht geprüft oder gespeichert werden. Es wurde nichts importiert oder entfernt.")
        case LearningTransfer.Failure.collision:
            String(localized: "Ordner, Kennung oder Mediendatei nicht eindeutig. Prüfe die Auswahl.")
        case LearningTransfer.Failure.cleanup:
            String(localized: "Die Rücknahme wurde gespeichert. Einzelne lokale Dateien konnten nicht entfernt werden.")
        case LearningArchive.ReadError.limitExceeded:
            String(localized: "Zu viele oder zu große Dateien. Teile den Export auf.")
        case is LearningImport.Failure, is LearningArchive.ReadError:
            String(localized: "Unbekanntes, beschädigtes oder unsicheres Exportformat. Prüfe die Datei oder verwende Markdown.")
        default: recallMessage(error)
        }
    }

    private func issue(_ code: LearningImportPreview.Code) -> String {
        switch code {
        case .missingCardMetadata: String(localized: "Kartenangaben fehlen")
        case .missingHistory: String(localized: "Kein Verlauf im Export")
        case .invalidHistory: String(localized: "Ungültiger Verlauf verworfen")
        case .scheduleNotImported: String(localized: "Fälligkeit wird neu berechnet")
        case .orphanReview: String(localized: "Bewertung ohne Karte")
        case .duplicateIdentity: String(localized: "Doppelte Kennung")
        case .duplicatePath: String(localized: "Doppelter Pfad")
        case .missingParent: String(localized: "Übergeordnetes Element fehlt")
        case .invalidRecord: String(localized: "Ungültiger Eintrag")
        case .unsupportedRecord: String(localized: "Nicht unterstützter Eintrag")
        case .unsupportedTemplate: String(localized: "Nicht unterstützte Vorlage")
        case .unsupportedMask: String(localized: "Nicht unterstützte Bildabdeckung")
        case .portal: String(localized: "Portal übersprungen")
        case .query: String(localized: "Abfrage übersprungen")
        case .unsupportedFormatting: String(localized: "Formatierung vereinfacht")
        case .missingMedia: String(localized: "Mediendatei fehlt")
        case .remoteMedia: String(localized: "Externe Medien nicht geladen")
        case .unsafeMedia: String(localized: "Unsichere Medien übersprungen")
        case .unusedEntry: String(localized: "Nicht verwendete Datei")
        }
    }
}
