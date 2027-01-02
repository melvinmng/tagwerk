import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

struct LearningFileRequest: Identifiable {
    let id = UUID()
    let url: URL

    init?(_ url: URL) {
        guard url.isFileURL, ["md", "markdown", "rem", "apkg", "zip", "tar", "tgz", "gz", "json", "csv"].contains(url.pathExtension.lowercased())
        else { return nil }
        self.url = url
    }
}

struct LearningTransferView: View {
    var initialFile: URL?
    @State private var openedFile = false
    private enum PickerAction { case file, folder, report, export }

    private struct Selection {
        let url: URL
        let folder: Bool
        let source: LearningTransfer.Source?
        let plan: LearningTransfer.Plan
        var excluded = false
        var reviews = 0
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var action = PickerAction.file
    @State private var picking = false
    @State private var selection: Selection?
    @State private var format = LearningPackage.Format.json
    @State private var exporting: LearningTransfer.ExportPreview?
    @State private var showingDetails = false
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
                        if selection == nil { exportSection }
                        if let message { Text(verbatim: message).accessibilityIdentifier("learning.transfer.result") }
                        historySection
                    }
                    .disabled(request != nil)
                    .onChange(of: library) { invalidate() }
                    .onChange(of: environment.notes.revision) { invalidate() }
                }
            } else {
                Text("Aktiviere Notizen und Lernkarten, um Lerninhalte zu übertragen.")
            }
        }
        .sheet(isPresented: $showingDetails) {
            if enabled, let selection, let source = selection.source {
                LearningImportDetails(input: source.input, plan: selection.plan)
            }
        }
        .navigationTitle("Lerninhalte übertragen")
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
        .onChange(of: enabled) { if !enabled { request = nil; selection = nil; exporting = nil } }
        .fileImporter(isPresented: $picking, allowedContentTypes: action == .file ? [.data] : [.folder]) { result in
            do {
                let url = try result.get()
                if action == .export {
                    guard enabled, let exporting else { throw RecallStore.Failure.changed }
                    self.exporting = nil
                    let data = try transfer.exportData(exporting)
                    let filename = "Tagwerk-Learning-" + UUID().uuidString + "." + exporting.format.rawValue
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    try data.write(to: url.appending(path: filename), options: .withoutOverwriting)
                    message = String(localized: "Export gespeichert: \(filename)")
                } else if action == .report {
                    guard enabled, let source = selection?.source else { throw RecallStore.Failure.changed }
                    try LearningTransferFiles.writeReport(source.input.exportIssues(), to: url)
                    message = String(localized: "Diagnose gespeichert.")
                } else {
                    load(url, folder: action == .folder)
                }
            } catch { failure = describe(error) }
        }
        .alert("Lerninhalte übertragen", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } }),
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
            Text("Tagwerk-Lernarchiv (JSON, Markdown oder CSV), RemNote, Markdown-Ordner, ZIP oder Anki. Medien werden nur aus der Auswahl gelesen.")
        }
    }

    private var exportSection: some View {
        Section("Tagwerk-Lernarchiv") {
            Picker("Format", selection: $format) {
                Text(verbatim: "JSON").tag(LearningPackage.Format.json)
                Text(verbatim: "Markdown").tag(LearningPackage.Format.markdown)
                Text(verbatim: "CSV").tag(LearningPackage.Format.csv)
            }
            .onChange(of: format) { exporting = nil }
            Text("Enthält Lernordner, zugehörige Notizen, Anhänge, Bildabdeckungen, Stapel, Karten, Bewertungen und freigegebene Prüfungsziele. Buchdateien bleiben in der Bibliothek.")
            Button("Export prüfen") {
                message = nil
                exporting = nil
                do { exporting = try transfer.exportPreview(format) }
                catch { failure = describe(error) }
            }
            .frame(minHeight: 44)
            .accessibilityIdentifier("learning.transfer.previewExport")
            if let exporting {
                Text("Ordner: \(exporting.folders) · Notizen: \(exporting.notes) · Anhänge: \(exporting.media)")
                Text("Stapel: \(exporting.decks) · Karten: \(exporting.cards) · Bewertungen: \(exporting.reviews)")
                Text("Prüfungsziele: \(exporting.goals)")
                if exporting.excluded { exclusions }
                Text("Die Datei ist unverschlüsselt. Wer Zugriff auf den Zielordner hat, kann sie lesen.")
                Text("Bewahre die Datei für den Rückimport unverändert auf.")
                Button { pick(.export) } label: {
                    FormActionLabel("Klartext freigeben und Zielordner wählen", systemImage: "folder")
                }
                .accessibilityIdentifier("learning.transfer.confirmExport")
                .disabled(exporting.folders + exporting.notes + exporting.decks + exporting.goals == 0)
            }
        }
    }

    private var exclusions: some View {
        Label("Geschützte oder nicht verfügbare Inhalte wurden ausgelassen.", systemImage: "exclamationmark.triangle")
    }

    @ViewBuilder private func confirmation(_ item: Selection) -> some View {
        if let source = item.source {
            externalPreview(source.input, item: item)
        } else {
            let plan = item.plan
            Section("Vorschau") {
                Text(verbatim: item.url.lastPathComponent).font(.headline)
                if item.excluded { exclusions }
                Text("Neue Ordner: \(plan.batch.folders.count) · Neue Stapel: \(plan.batch.decks.count) · Anhänge: \(plan.batch.media.count)")
                Text("Neue Notizen: \(plan.batch.notes.count) · Neue Karten: \(plan.addedCards) · Bewertungen: \(item.reviews)")
                Text("Neue Prüfungsziele: \(plan.batch.goals?.count ?? 0) · Identische Einträge übersprungen: \(plan.conflicts)")
                Text("Bestehende Einträge bleiben unverändert. Verknüpfungen zu Büchern und Kalendern benötigen weiterhin Zugriff.")
            }
        }
        Section {
            if item.plan.isEmpty {
                Text("Keine sicheren Änderungen für diese Auswahl.")
            } else {
                Button("Import bestätigen") { commit(item) }
                    .frame(minHeight: 44)
                    .disabled(!encrypted)
                    .accessibilityIdentifier("learning.transfer.confirm")
            }
            Button("Abbrechen", role: .cancel) { selection = nil }
                .frame(minHeight: 44)
                .accessibilityIdentifier("learning.transfer.cancel")
        } footer: {
            if encrypted {
                Text("Vor jeder Änderung wird eine verschlüsselte lokale Sicherheitskopie angelegt. Die Rücknahme benötigt den aktuellen Sicherungsschlüssel.")
            } else {
                Text("Aktiviere die Verschlüsselung der Datensicherung, bevor du importierst oder einen Import rückgängig machst.")
            }
        }
    }

    @ViewBuilder private func externalPreview(_ input: LearningImportPreview, item: Selection) -> some View {
        let plan = item.plan
        Section("Vorschau") {
            Text(verbatim: item.url.lastPathComponent).font(.headline)
            Text("Notizen: \(input.documents.count) · Stapel: \(input.library.decks.count) · Karten: \(input.library.cards.count)")
            Text("Mit Verlauf: \(input.cardsWithHistory) · Starten als neu: \(input.newCards)")
            Text("Einfache Karten: \(input.kindCounts[.basic, default: 0]) · Beide Richtungen: \(input.kindCounts[.bidirectional, default: 0])")
            Text("Lückentexte: \(input.textClozeCount) · Mehrzeilig: \(input.kindCounts[.multiLine, default: 0])")
            Text("Bildabdeckungen: \(input.maskCount) · Medien: \(input.media.count)")
            let paths = input.documents.isEmpty
                ? input.library.decks.prefix(8).compactMap { input.deckPaths[$0.id] }
                : input.documents.prefix(8).map(\.path)
            ForEach(paths.indices, id: \.self) { index in
                Text(verbatim: paths[index].joined(separator: " › ")).lineLimit(4)
            }
            Button("Alle Pfade und Karten prüfen") { showingDetails = true }
                .frame(minHeight: 44)
                .accessibilityIdentifier("learning.transfer.details")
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
        } header: {
            Text("Konflikte: \(plan.conflicts)")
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
        if value != .export { exporting = nil }
        #if DEBUG && targetEnvironment(simulator)
        if value == .file, UITestMode.isActive,
           ProcessInfo.processInfo.arguments.contains("-TagwerkUITestLearningMarkdown") {
            do {
                let url = URL.temporaryDirectory.appending(path: "Planets.md")
                try Data("Planet == Mars".utf8).write(to: url, options: .atomic)
                load(url, folder: false)
            } catch { failure = describe(error) }
            return
        }
        #endif
        picking = true
    }

    private func load(_ url: URL, folder: Bool) {
        let id = UUID()
        request = id
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try LearningTransferFiles.selection(url, folder: folder) }
            }.value
            guard request == id, enabled else { return }
            request = nil
            do {
                switch try result.get() {
                case .external(let source):
                    selection = Selection(url: url, folder: folder, source: source, plan: try transfer.preview(source, policy: policy))
                case .standalone(let package, let digest):
                    let plan = try transfer.preview(package, digest: digest)
                    let reviews = try plan.batch.cards.reduce(0) { count, row in
                        count + (try JSONDecoder().decode(RecallCardBackup.Content.self, from: row.content)).reviews.count
                    }
                    selection = Selection(url: url, folder: folder, source: nil, plan: plan,
                                          excluded: package.excluded, reviews: reviews)
                }
            } catch { failure = describe(error) }
        }
    }

    private func replan(_ item: Selection) {
        guard let source = item.source else { return }
        do {
            selection = Selection(url: item.url, folder: item.folder, source: source,
                                  plan: try transfer.preview(source, policy: policy))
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
        guard selection != nil || exporting != nil else { return }
        exporting = nil
        selection = nil
        failure = recallMessage(RecallStore.Failure.changed)
    }

    private func reload() {
        do { history = try transfer.history() }
        catch { failure = describe(error) }
    }

    private func undo(_ entry: LearningTransfer.Entry) {
        exporting = nil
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
        case LearningPackage.Failure.unsupportedVersion, RecallArchive.Failure.unsupportedVersion,
             StudyGoalArchive.Failure.unsupportedVersion:
            String(localized: "Diese Archivversion wird nicht unterstützt.")
        case is LearningPackage.Failure, is StudyGoalArchive.Failure, is DecodingError:
            String(localized: "Das Lernarchiv ist unvollständig, verändert oder nicht gültig. Verwende die unveränderte Exportdatei.")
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

/// Show the selected file's contents only. Never copy a local conflict's title or sides here.
private struct LearningImportDetails: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    let input: LearningImportPreview
    let plan: LearningTransfer.Plan

    var body: some View {
        NavigationStack {
            List {
                if phase == .active {
                    let matched = Set(input.deckPaths.compactMap { id, path in matches(path) ? id : nil })
                    let writes = Set(plan.batch.cards.map(\.id))
                    let updates = Set(plan.batch.priorCards.map(\.id))
                    if !input.documents.isEmpty {
                        Section("Dokumente") {
                            ForEach(input.documents.indices.filter { matches(input.documents[$0].path) }, id: \.self) { i in
                                Text(verbatim: input.documents[i].path.joined(separator: " › "))
                            }
                        }
                    }
                    Section("Stapel") {
                        ForEach(input.library.decks.filter { matched.contains($0.id) }) { deck in
                            Text(verbatim: (input.deckPaths[deck.id] ?? [deck.name]).joined(separator: " › "))
                        }
                    }
                    Section("Karten") {
                        ForEach(input.library.cards.filter { card in
                            matched.contains(card.deckID) || card.front.localizedCaseInsensitiveContains(query) ||
                                card.back.localizedCaseInsensitiveContains(query)
                        }) { card in
                            VStack(alignment: .leading, spacing: 6) {
                                if let path = input.deckPaths[card.deckID] {
                                    Text(verbatim: path.joined(separator: " › ")).font(.caption)
                                }
                                Text(verbatim: card.front).font(.headline)
                                Text(verbatim: card.back)
                                if updates.contains(card.id) {
                                    Text("Text aktualisieren · Eigener Verlauf bleibt erhalten")
                                } else if !writes.contains(card.id) {
                                    Text("Wird übersprungen")
                                } else if card.reviews.isEmpty {
                                    Text("Neu · Ohne Verlauf")
                                } else {
                                    Text("Neu · \(card.reviews.count) Bewertungen")
                                }
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle("Pfade und Karten")
            .searchable(text: $query, prompt: "Pfad oder Kartentext")
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { dismiss() } } }
        }
        .privacySensitive()
        .autocorrectionDisabled()
    }

    private func matches(_ path: [String]) -> Bool {
        query.isEmpty || path.joined(separator: " › ").localizedCaseInsensitiveContains(query)
    }
}
