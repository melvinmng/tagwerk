import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

/// Settings → Datensicherung: a status card on top, then back up into a file, restore from one, and the automatic backup into a
/// chosen folder.
struct BackupSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var document: BackupDocument?
    @State private var exportFileName = ""
    @State private var isExporting = false
    @State private var isChoosingFile = false
    @State private var isChoosingFolder = false
    @State private var protectAfterDismissal = false
    @State private var pendingRestore: BackupService.Inspection?
    @State private var confirmedRestore: BackupService.Inspection?
    @State private var alertText: String?
    @State private var passwordImport = BackupPasswordImport()
    @State private var passwordResult: Result<BackupService.Inspection, BackupService.BackupError>?
    /// The one-time question when the automatic backup is switched on without a password.
    @State private var isAskingForPassword = false
    @State private var isShowingEncryption = false
    /// Number and size of the own files in the backup folder; read when the page opens and after a backup.
    @State private var folderSummary: (count: Int, bytes: Int)?
    /// Number of safety copies, for the row; read when the page opens and after a restore.
    @State private var safetyCopyCount: Int?
    /// The content of a safety copy the user chose to restore. The list of safety copies closes first; the comparison, the password
    /// question and the result are shown from this page once it is visible again, never while it is covered.
    @State private var safetyCopyToOpen: Data?

    var body: some View {
        let service = environment.backup
        Form {
            statusSection(service)
            actionsSection(service)
            contentSection(service)
            if let cloud = environment.cloud { CloudSection(cloud: cloud) }
            if environment.modules.isEnabled(.books) || !environment.books.books.isEmpty {
                Section {
                    Text("Verschlüsselte Sicherungen enthalten Lesepläne und Lesestände. Die PDF-Dateien kannst du über die private iCloud laden oder im Bereich Bücher erneut importieren.")
                    if let message = environment.books.syncError { Text(message) }
                    NavigationLink("Bücher verwalten") { BooksPage() }
                } header: {
                    Text("Bücher").foregroundStyle(.secondaryText)
                }
            }
            automaticSection(service)
            safetyCopySection(service)
        }
        .opaqueNavigationBar()
        .navigationTitle("Datensicherung")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $isShowingEncryption) { BackupEncryptionView() }
        .task { refreshFolderSummary(service) }
        .onAppear {
            guard let data = safetyCopyToOpen else { return }
            safetyCopyToOpen = nil
            open(data, service: service)
        }
        .onChange(of: environment.settings.backupFolderBookmark) { refreshFolderSummary(service) }
        .onChange(of: environment.settings.lastAutoBackupAt) { refreshFolderSummary(service) }
        .onChange(of: environment.settings.autoBackupEnabled) { askForPasswordOnce() }
        .fileExporter(isPresented: $isExporting, document: document, contentType: document?.contentType ?? .json,
                      defaultFilename: exportFileName) { result in
            if case .failure = result { alertText = BackupService.message(for: .writeFailed) }
        }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.json, .tagwerkBackup]) { result in
            if case .success(let url) = result { inspect(url, service: service) }
        }
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            do { try service.chooseFolder(url) } catch { alertText = BackupService.message(for: .folderUnavailable) }
        }
        .sheet(isPresented: restoreBinding, onDismiss: {
            if protectAfterDismissal {
                protectAfterDismissal = false
                isShowingEncryption = true
            } else if let inspection = confirmedRestore {
                confirmedRestore = nil
                restore(inspection, service: service)
            }
        }) {
            if let pendingRestore {
                RestoreComparisonSheet(inspection: pendingRestore, device: service.currentCounts(),
                                       encryptionEnabled: environment.settings.backupEncryptionEnabled,
                                       onReplace: {
                                           confirmedRestore = pendingRestore
                                           self.pendingRestore = nil
                                       }, onCancel: { self.pendingRestore = nil },
                                       onProtect: {
                                           protectAfterDismissal = true
                                           self.pendingRestore = nil
                                       })
                    .presentationDetents([.large])
            }
        }
        .sheet(isPresented: passwordBinding, onDismiss: finishPasswordImport) {
            BackupImportPasswordSheet(entry: $passwordImport) { openWithTypedPassword(service) }
        }
        .alert("Passwort festlegen?", isPresented: $isAskingForPassword) {
            Button("Passwort festlegen") { isShowingEncryption = true }
            Button("Ohne Passwort sichern", role: .cancel) {}
        } message: {
            Text("Die Sicherung enthält dein Tagebuch unverschlüsselt.")
        }
        .alert("Datensicherung", isPresented: alertBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(verbatim: alertText ?? "")
        }
    }

    // MARK: Sections

    private func statusSection(_ service: BackupService) -> some View {
        Section {
            StatusCard(status: service.status, folderName: service.folderName, summary: folderSummary,
                       includesPrivate: environment.settings.backupIncludesPrivateNotes,
                       encrypted: environment.settings.backupEncryptionEnabled)
        }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
    }

    private func actionsSection(_ service: BackupService) -> some View {
        Section {
            NavigationLink { BackupEncryptionView() } label: {
                LabeledContent("Mit Passwort verschlüsseln") {
                    Text(verbatim: environment.settings.backupEncryptionEnabled ? String(localized: "Ein") : String(localized: "Aus"))
                        .foregroundStyle(.secondaryText)
                }
            }
            Button { makeBackup(service) } label: {
                FormActionLabel("Jetzt sichern", systemImage: "square.and.arrow.up")
            }
            Button { isChoosingFile = true } label: {
                FormActionLabel("Wiederherstellen", systemImage: "arrow.counterclockwise")
            }
        }
    }

    private func automaticSection(_ service: BackupService) -> some View {
        @Bindable var settings = environment.settings
        return Section {
            Toggle(isOn: $settings.autoBackupEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatisch sichern")
                    Text("Täglich beim Verlassen der App, die letzten \(BackupRules.keptFiles) bleiben")
                        .font(.footnote).foregroundStyle(.secondaryText)
                }
            }
            Button { isChoosingFolder = true } label: {
                LabeledContent("Sicherungsordner") {
                    Text(verbatim: service.folderName ?? String(localized: "Nicht gewählt"))
                        .foregroundStyle(.secondaryText)
                }
            }
            .tint(.primary)
        } header: {
            Text("Automatisch")
                .foregroundStyle(.secondaryText)
        } footer: {
            WrappingTextLabel.footnote("Andere Dateien im Ordner rührt Tagwerk nicht an. Gelöscht werden nur ältere Dateien mit dem Namen „Tagwerk-Sicherung-…“.")
        }
    }

    private func contentSection(_ service: BackupService) -> some View {
        @Bindable var settings = environment.settings
        return Section {
            WrappingToggle("Tagebuch und Bible Study einschließen", isOn: $settings.backupIncludesPrivateNotes)
            if environment.notes.lockedCount > 0 {
                LabeledContent("Gesperrte Notizen · \(environment.notes.lockedCount)") {
                    Text(verbatim: Self.lockedNotesValue(encrypted: settings.backupEncryptionEnabled))
                        .foregroundStyle(.secondaryText)
                }
            }
            NavigationLink { BackupCoverageView() } label: { Text("Was wird gesichert?") }
            if let text = Self.attachmentsText(service.attachmentSummary) {
                LabeledContent("Anhänge in Notizen") { Text(verbatim: text).foregroundStyle(.secondaryText) }
            }
        } header: {
            Text("Inhalt")
                .foregroundStyle(.secondaryText)
        } footer: {
            WrappingTextLabel(text: contentFooter(encrypted: settings.backupEncryptionEnabled),
                              style: .footnote, color: UIColor(Color.secondaryText))
        }
    }

    /// The footer of "Inhalt"; with locked notes in a file that is not encrypted it adds that the lock does not protect the file.
    private func contentFooter(encrypted: Bool) -> String {
        var text = String(localized: "Gilt für „Jetzt sichern“ und die automatische Sicherung. Ohne diese Inhalte bleiben beim Wiederherstellen vorhandene Einträge in Tagebuch und Bible Study erhalten.")
        if environment.notes.lockedCount > 0, !encrypted {
            text += " " + String(localized: "Die Sperre schützt vor Mitlesen in Tagwerk, nicht die Sicherungsdatei. Bewahre die Datei an einem geschützten Ort auf.")
        }
        return text
    }

    private func safetyCopySection(_ service: BackupService) -> some View {
        Section {
            NavigationLink {
                SafetyCopiesView(onRestore: { data in safetyCopyToOpen = data })
            } label: {
                LabeledContent("Sicherheitskopien") {
                    Text(verbatim: safetyCopyCount.map { "\($0)" } ?? "").foregroundStyle(.secondaryText)
                }
            }
        } header: {
            Text("Vor dem Wiederherstellen")
                .foregroundStyle(.secondaryText)
        } footer: {
            WrappingTextLabel.footnote("Vor jedem Wiederherstellen legt Tagwerk eine Kopie des bisherigen Stands an. Sie liegt verborgen im Sicherungsordner, sonst nur auf diesem iPhone.")
        }
    }

    private func refreshFolderSummary(_ service: BackupService) {
        folderSummary = service.folderSummary()
        safetyCopyCount = service.safetyCopies().count
    }

    /// Switching the automatic backup on without a password asks once whether to set one; the question never comes back.
    private func askForPasswordOnce() {
        let settings = environment.settings
        guard settings.autoBackupEnabled, !settings.backupEncryptionEnabled, !settings.backupPlainHintShown,
              settings.backupIncludesPrivateNotes else { return }
        settings.backupPlainHintShown = true
        isAskingForPassword = true
    }

    /// The value of the row "Gesperrte Notizen": the file holds them as plain text unless the backup is encrypted.
    static func lockedNotesValue(encrypted: Bool) -> String {
        encrypted ? String(localized: "enthalten") : String(localized: "in der Datei unverschlüsselt enthalten")
    }

    /// "12 · 34 MB"; `nil` without attachments, so the row only shows when it matters for the file size.
    static func attachmentsText(_ summary: (count: Int, bytes: Int)?) -> String? {
        guard let summary, summary.count > 0 else { return nil }
        let size = summary.bytes.formatted(.byteCount(style: .file))
        return "\(summary.count) · \(size)"
    }

    // MARK: Actions

    private func makeBackup(_ service: BackupService) {
        AppTelemetry.client.record(.backupExport)
        do {
            let file = try service.makeBackupFile()
            document = BackupDocument(data: file.data, encrypted: BackupCrypto.isEncrypted(file.data))
            exportFileName = file.fileName
            isExporting = true
        } catch let error as BackupService.BackupError {
            alertText = BackupService.message(for: error)
        } catch {
            alertText = BackupService.message(for: .writeFailed)
        }
    }

    /// Reads the chosen file and asks before anything is replaced.
    private func inspect(_ url: URL, service: BackupService) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            alertText = BackupService.message(for: .unreadable)
            return
        }
        open(data, service: service)
    }

    /// Decodes the file. An encrypted file from another device asks for its password; a wrong one changes nothing.
    private func open(_ data: Data, service: BackupService) {
        do {
            pendingRestore = try service.inspectFile(data)
        } catch BackupService.BackupError.passwordRequired {
            passwordImport.select(data)
        } catch let error as BackupService.BackupError {
            alertText = BackupService.message(for: error)
        } catch {
            alertText = BackupService.message(for: .unreadable)
        }
    }

    private func openWithTypedPassword(_ service: BackupService) {
        guard let attempt = passwordImport.submit() else { return }
        Task {
            let result: Result<BackupService.Inspection, BackupService.BackupError>
            do {
                result = .success(try await service.inspectFile(attempt.file, typedPassword: attempt.password))
            } catch {
                result = .failure(error as? BackupService.BackupError ?? .unreadable)
            }
            let retry: Bool
            switch result {
            case .failure(.wrongPassword), .failure(.passwordRequired): retry = true
            default: retry = false
            }
            guard passwordImport.finish(attempt.id, retry: retry), !retry else { return }
            passwordResult = result
        }
    }

    /// Present the comparison or error only after the password sheet has closed.
    private func finishPasswordImport() {
        guard let result = passwordResult else { return }
        passwordResult = nil
        switch result {
        case .success(let inspection): pendingRestore = inspection
        case .failure(let error): alertText = BackupService.message(for: error)
        }
    }

    enum RestoreResult: Equatable {
        case stopped(String)
        case failed(String)
        case restored

        func message(decisionsExcludedFromCopy: Bool) -> String {
            switch self {
            case .failed(let message), .stopped(let message):
                return message
            case .restored:
                return decisionsExcludedFromCopy
                    ? String(localized: "Wiederhergestellt. Die unverschlüsselte Sicherheitskopie enthält keine bisherigen Entscheidungen oder Prüfungen.")
                    : String(localized: "Wiederhergestellt. Eine Kopie des vorherigen Stands steht unter „Sicherheitskopien“ in der Datensicherung.")
            }
        }
    }

    /// Keep the copy and replacement together. Only a replacement attempt needs a reload.
    static func performRestore(_ inspection: BackupService.Inspection, service: BackupService) -> RestoreResult {
        var copyIncludesFinance = false
        do {
            try service.restoreSavingSafetyCopy(inspection) { copyIncludesFinance = $0.includesFinance == true }
            return .restored
        } catch {
            let failure = error as? BackupService.BackupError ?? .safetyCopyFailed
            let message = BackupService.message(for: failure)
            switch failure {
            case .recoveryFailed where inspection.header.includesFinance == true:
                let detail = copyIncludesFinance
                    ? String(localized: "Die verschlüsselte Kopie unter „Sicherheitskopien“ enthält die bisherigen Finanzdaten.")
                    : String(localized: "Die Kopie unter „Sicherheitskopien“ enthält keine bisherigen Finanzdaten. Dafür brauchst du eine ältere verschlüsselte Sicherung mit Finanzdaten.")
                return .failed(message + " " + detail)
            case .restoreFailed, .recoveryFailed, .wakePlansRestoreFailed:
                return .failed(message)
            case .keyMissing, .sleepHistoryUnavailable:
                return .stopped(message + " " + String(localized: "Es wurde nichts ersetzt."))
            default:
                return .stopped(message)
            }
        }
    }

    /// Present the result after the comparison sheet has closed, so VoiceOver can focus the alert.
    private func restore(_ inspection: BackupService.Inspection, service: BackupService) {
        AppTelemetry.client.record(.backupRestore)
        let decisionsExcludedFromCopy = inspection.entities.decisions != nil && !environment.settings.backupEncryptionEnabled
        let result = Self.performRestore(inspection, service: service)
        if case .stopped(let message) = result {
            alertText = message
            return
        }
        Task {
            await environment.reloadAfterRestore()
            refreshFolderSummary(service)
            alertText = result.message(decisionsExcludedFromCopy: decisionsExcludedFromCopy)
        }
    }

    // MARK: Texts

    static func lastBackupText(_ date: Date?) -> String {
        date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? String(localized: "Noch keine")
    }

    private var restoreBinding: Binding<Bool> {
        Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } })
    }

    private var passwordBinding: Binding<Bool> {
        Binding(get: { passwordImport.file != nil }, set: { if !$0 { passwordImport.cancel() } })
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })
    }
}

/// The card on top of the page: whether, when, where to and with which content the backup ran. The warning state is orange and
/// carries a symbol and text, never colour alone.
private struct StatusCard: View {
    let status: BackupStatus
    let folderName: String?
    let summary: (count: Int, bytes: Int)?
    let includesPrivate: Bool
    var encrypted = false
    private let now = Date()

    var body: some View {
        let calendar = Calendar.tagwerk
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(BackupStatusText.headline(status))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(status.isWarning ? Color.orangeText : status == .off ? Color.secondaryText : Color.greenText)
            } icon: {
                Image(systemName: symbolName).foregroundStyle(status.isWarning ? Color.orange : status == .off ? Color.secondaryText : Color.green)
            }
            if let title = BackupStatusText.title(status, now: now, calendar: calendar) {
                Text(title).font(.title3.weight(.semibold))
            }
            Text(BackupStatusText.detail(status, folderName: folderName, summary: summary, includesPrivate: includesPrivate, encrypted: encrypted))
                .font(.footnote).foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(status.isWarning ? Color.orange.opacity(0.14) : Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("backup.statusCard")
    }

    private var symbolName: String {
        switch status {
        case .backedUp: "checkmark.circle.fill"
        case .off: "pause.circle"
        case .overdue, .folderMissing, .failed: "exclamationmark.triangle.fill"
        }
    }
}

private struct BackupImportPasswordSheet: View {
    @Binding var entry: BackupPasswordImport
    let submit: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Passwort", text: $entry.password)
                        .textContentType(.password)
                        .focused($focused)
                        .disabled(entry.isChecking)
                        .onSubmit { submit() }
                    if entry.needsRetry {
                        Text(BackupService.message(for: .wrongPassword)).foregroundStyle(.redText)
                    }
                } footer: {
                    Text("Diese Sicherung ist verschlüsselt. Gib das Passwort ein, mit dem sie gesichert wurde.")
                        .foregroundStyle(.secondaryText)
                }
                Button(action: submit) {
                    HStack {
                        Text("Öffnen")
                        if entry.isChecking { ProgressView() }
                    }
                }
                .disabled(entry.password.isEmpty || entry.isChecking)
            }
            .navigationTitle("Passwort der Sicherung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { entry.cancel() }
                }
            }
            .onAppear { focused = true }
            .onChange(of: entry.needsRetry) { if entry.needsRetry { focused = true } }
        }
    }
}
