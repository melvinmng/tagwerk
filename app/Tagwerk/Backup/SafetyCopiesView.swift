import SwiftUI
import TagwerkCore

/// Settings → Datensicherung → "Sicherheitskopien": the copies Tagwerk made before a restore (DS7c). They are hidden in the
/// backup folder, so this list is the place to find them again.
struct SafetyCopiesView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    /// Hands the content of a copy to the page that owns the restore flow; this page closes right after, so that page shows the
    /// comparison, the password question and the result on the visible level.
    let onRestore: (Data) -> Void
    @State private var copies: [SafetyCopy] = []
    @State private var copyNumbers: [String: Int] = [:]
    @State private var isInBackupFolder = false
    @State private var document: BackupDocument?
    @State private var exportFileName = ""
    @State private var isExporting = false
    @State private var copyToDelete: SafetyCopy?
    @State private var failedDeletions: Set<String> = []
    @State private var alertText: String?

    var body: some View {
        let service = environment.backup
        List {
            Section {
                if copies.isEmpty {
                    WrappingTextLabel(text: String(localized: "Noch keine Sicherheitskopien."), color: UIColor(Color.secondaryText))
                }
                ForEach(copies) { copy in
                    row(copy, service: service)
                        .groupedListRow()
                }
            } footer: {
                WrappingTextLabel(text: locationText, style: .footnote, color: UIColor(Color.secondaryText))
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    WrappingTextLabel(text: String(localized: "Vor dem Wiederherstellen sichert Tagwerk den aktuellen Stand. Die Kopie enthält immer Tagebuch und Bible Study."),
                                      style: .subheadline, identifier: "backup.copies.contents")
                    WrappingTextLabel(text: retentionText, style: .subheadline, color: UIColor(Color.secondaryText),
                                      identifier: "backup.copies.retention")
                }
                .padding(.vertical, 4)
            } header: {
                Text("Aufbewahrung").foregroundStyle(.secondaryText)
            }
        }
        .opaqueNavigationBar()
        .navigationTitle("Sicherheitskopien")
        .navigationBarTitleDisplayMode(.inline)
        .task { reload(service) }
        .fileExporter(isPresented: $isExporting, document: document, contentType: document?.contentType ?? .json,
                      defaultFilename: exportFileName) { result in
            if case .failure = result { alertText = BackupService.message(for: .writeFailed) }
        }
        .confirmationDialog("Sicherheitskopie löschen?", isPresented: deleteBinding, titleVisibility: .visible, presenting: copyToDelete) { copy in
            Button("Löschen", role: .destructive) { delete(copy, service: service) }
            Button("Abbrechen", role: .cancel) {}
        } message: { copy in
            Text("\(copyTitle(copy))\nDieser Stand lässt sich danach nicht mehr zurückholen.")
        }
        .alert(alertText ?? "", isPresented: Binding(get: { alertText != nil }, set: { if !$0 { alertText = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func row(_ copy: SafetyCopy, service: BackupService) -> some View {
        let title = copyTitle(copy)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail(copy)).font(.footnote).foregroundStyle(.secondaryText)
                if failedDeletions.contains(copy.id) {
                    Text("Die Sicherheitskopie vom \(title) ließ sich nicht löschen. Prüfe, ob der Ordner erreichbar ist und du Dateien löschen darfst.")
                        .font(.footnote)
                        .foregroundStyle(.redText)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Erneut löschen", role: .destructive) { delete(copy, service: service) }
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                        .accessibilityLabel(Text("Kopie vom \(title) erneut löschen"))
                }
            }
            Spacer(minLength: 8)
            Menu {
                Button { restore(copy, service: service) } label: { Label("Diesen Stand zurückholen", systemImage: "arrow.counterclockwise") }
                Button { export(copy, service: service) } label: { Label("Als Datei sichern", systemImage: "square.and.arrow.up") }
                Button(role: .destructive) { copyToDelete = copy } label: { Label("Löschen", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("Aktionen für die Kopie vom \(title)"))
        }
        .accessibilityElement(children: .contain)
    }

    private func copyTitle(_ copy: SafetyCopy) -> String {
        let date = copy.createdAt.formatted(date: .abbreviated, time: .shortened)
        guard let number = copyNumbers[copy.id] else { return date }
        return String(localized: "\(date) · Kopie \(number)")
    }

    private var retentionText: String {
        isInBackupFolder
            ? String(localized: "Die letzten \(BackupRules.keptSafetyCopies) Kopien bleiben bis zu \(BackupRules.safetyCopyRetentionDays) Tage im Sicherungsordner.")
            : String(localized: "Auf diesem iPhone bleiben die Kopien, bis du sie löschst.")
    }

    private func detail(_ copy: SafetyCopy) -> String {
        var parts = [String(localized: "Stand vor dem Wiederherstellen"), copy.bytes.formatted(.byteCount(style: .file))]
        // Only copies in the backup folder expire; the others stay until they are deleted here.
        if copy.isInBackupFolder { parts.append(String(localized: "Verbleibende Tage: \(copy.daysLeft)")) }
        if copy.isEncrypted { parts.append(String(localized: "verschlüsselt")) }
        return parts.joined(separator: " · ")
    }

    private var locationText: String {
        isInBackupFolder
            ? String(localized: "Die Kopien liegen verborgen im Sicherungsordner, im Unterordner „.Sicherheitskopien“. Die Dateien-App zeigt ihn nicht an.")
            : String(localized: "Kein Sicherungsordner gewählt. Die Kopien liegen nur auf diesem iPhone.")
    }

    // MARK: Actions

    private func reload(_ service: BackupService) {
        isInBackupFolder = service.safetyCopiesAreInBackupFolder
        copies = service.safetyCopies()
        copyNumbers = SafetyCopy.numbersByID(newestFirst: copies)
    }

    private func delete(_ copy: SafetyCopy, service: BackupService) {
        do {
            try service.deleteSafetyCopy(copy)
            failedDeletions.remove(copy.id)
            copies.removeAll { $0.id == copy.id }
            copyNumbers = SafetyCopy.numbersByID(newestFirst: copies)
        } catch {
            // Keep the row and its retry action even when the folder can no longer be listed.
            failedDeletions.insert(copy.id)
        }
    }

    private func restore(_ copy: SafetyCopy, service: BackupService) {
        do {
            onRestore(try service.safetyCopyData(copy))
            dismiss()
        } catch {
            alertText = String(localized: "Die Sicherheitskopie ließ sich nicht lesen. Der Sicherungsordner ist vielleicht nicht erreichbar.")
        }
    }

    private func export(_ copy: SafetyCopy, service: BackupService) {
        do {
            document = BackupDocument(data: try service.safetyCopyData(copy), encrypted: copy.isEncrypted)
            exportFileName = copy.id
            isExporting = true
        } catch {
            alertText = String(localized: "Die Sicherheitskopie ließ sich nicht lesen. Der Sicherungsordner ist vielleicht nicht erreichbar.")
        }
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { copyToDelete != nil }, set: { if !$0 { copyToDelete = nil } })
    }
}
