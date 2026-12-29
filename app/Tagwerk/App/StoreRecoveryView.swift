import SwiftUI

/// Shown instead of crashing when the local SwiftData database cannot be opened on launch.
struct StoreRecoveryView: View {
    let errorDescription: String
    let storeURL: URL
    let onRetry: () -> Void

    @State private var confirmReset = false
    @State private var exportURL: URL?
    @State private var statusMessage: String?
    @State private var showTechnicalDetails = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "externaldrive.badge.exclamationmark")
                            .font(.largeTitle)
                            .foregroundStyle(.orangeText)
                            .accessibilityHidden(true)
                        Text("Lokale Datenbank konnte nicht geöffnet werden")
                            .font(.title3.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Tagwerk konnte deinen lokalen Speicher nicht laden. Deine Dateien wurden nicht gelöscht. Du kannst es erneut versuchen, die Datenbankdateien sichern oder mit einer frischen Datenbank neu starten.")
                            .font(.body)
                            .foregroundStyle(.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                }

                if let statusMessage {
                    Section {
                        Label(statusMessage, systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(.secondaryText)
                    }
                }

                Section {
                    Button {
                        statusMessage = nil
                        onRetry()
                    } label: {
                        Label("Erneut versuchen", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .primaryFormAction()

                    if let exportURL {
                        ShareLink(item: exportURL) {
                            Label("Gesicherte Dateien teilen", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Button {
                            prepareExport()
                        } label: {
                            Label("Datenbankdateien für Export vorbereiten", systemImage: "doc.zipper")
                        }
                    }
                }

                Section {
                    Button(role: .destructive) {
                        confirmReset = true
                    } label: {
                        Label("Datenbank archivieren und neu starten", systemImage: "arrow.counterclockwise")
                    }
                } footer: {
                    Text("Die bisherige Datenbankdatei wird vor dem Neustart in einem Wiederherstellungsordner aufbewahrt. Falls iCloud-Synchronisation oder eine Dateisicherung aktiv war, kannst du deine Daten danach wiederherstellen.")
                        .foregroundStyle(.secondaryText)
                }

                Section {
                    DisclosureGroup("Technische Details", isExpanded: $showTechnicalDetails) {
                        Text(verbatim: errorDescription)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondaryText)
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Wiederherstellung")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Datenbank wirklich archivieren und neu starten?", isPresented: $confirmReset,
                                titleVisibility: .visible) {
                Button("Archivieren und neu starten", role: .destructive) { archiveAndRestart() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Die beschädigte Datei wird lokal aufbewahrt und Tagwerk startet mit einer neuen, leeren Datenbank.")
            }
        }
    }

    private func prepareExport() {
        do {
            exportURL = try StoreRecovery.prepareExportFolder(storeURL: storeURL)
            statusMessage = String(localized: "Die Datenbankdateien wurden zum Teilen vorbereitet.")
        } catch {
            statusMessage = String(localized: "Keine Datenbankdateien zum Export gefunden.")
        }
    }

    private func archiveAndRestart() {
        do {
            _ = try StoreRecovery.archiveAndReset(storeURL: storeURL)
            statusMessage = nil
            onRetry()
        } catch {
            statusMessage = String(localized: "Archivieren fehlgeschlagen: \(error.localizedDescription)")
        }
    }
}
