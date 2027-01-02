import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

struct RecallTransferView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var format = RecallFileFormat.json
    @State private var deckID: UUID?
    @State private var name = ""
    @State private var importing = true
    @State private var picking = false
    @State private var preview: RecallPreview?
    @State private var input: URL?
    @State private var failure: String?
    @State private var success: String?

    var body: some View {
        NavigationStack {
            RecallContent { library in
                Form {
                    if importing {
                        Section {
                            NavigationLink {
                                LearningTransferView()
                            } label: {
                                FormActionLabel("RemNote, Markdown oder Anki importieren", systemImage: "square.and.arrow.down")
                            }
                            .accessibilityIdentifier("learning.transfer")
                        } footer: {
                            Text("Dateien, Ordner, Medien und Importverlauf. Für Tagwerk-Archive und einfachen Text verwende die Auswahl unten.")
                        }
                    }
                    Section {
                        Picker("Richtung", selection: $importing) {
                            Text("Import").tag(true)
                            Text("Export").tag(false)
                        }
                        .accessibilityIdentifier("recall.direction")
                        Picker("Format", selection: $format) {
                            Text(verbatim: "JSON").tag(RecallFileFormat.json)
                            Text(verbatim: "Markdown").tag(RecallFileFormat.markdown)
                            Text(verbatim: "CSV").tag(RecallFileFormat.csv)
                            Text(verbatim: "Anki").tag(RecallFileFormat.anki)
                            Text(verbatim: "RemNote").tag(RecallFileFormat.remNote)
                        }
                        .accessibilityIdentifier("recall.format")
                        options(library)
                    }
                    if importing {
                        Button("Datei für Vorschau auswählen") { reset(); picking = true }
                            .accessibilityIdentifier("recall.pick")
                    } else {
                        Button("Export prüfen") {
                            reset()
                            do {
                                let data = try environment.recall.transferData(format: format, deckID: deckID)
                                let title = library.decks.first { $0.id == deckID }?.name ?? ""
                                let output = try format.decode(data, name: title)
                                preview = RecallPreview(data: data, library: output, format: format, importing: false)
                            } catch { failure = recallMessage(error) }
                        }
                        .accessibilityIdentifier("recall.preview")
                    }
                    if let preview { confirmation(preview) }
                    if let success { Text(verbatim: success).accessibilityIdentifier("recall.success") }
                }
                .onAppear { if deckID == nil { deckID = library.decks.first?.id } }
                .onChange(of: library) {
                    if preview != nil {
                        reset()
                        failure = recallMessage(RecallStore.Failure.changed)
                    }
                    if !library.decks.contains(where: { $0.id == deckID }) { deckID = library.decks.first?.id }
                }
                .onChange(of: importing) { reset() }
                .onChange(of: format) { reset() }
                .onChange(of: deckID) { if !importing { reset() } }
                .onChange(of: name) { reset() }
                .fileImporter(isPresented: $picking, allowedContentTypes: importing ? [.data] : [.folder]) { result in
                    do {
                        let url = try result.get()
                        if importing {
                            let data = try read(url)
                            preview = try environment.recall.previewImport(data, format: format, name: name)
                            input = url
                        } else if let preview {
                            try write(to: url, preview: preview)
                        }
                    } catch { reset(); failure = recallMessage(error) }
                }
            }
            .navigationTitle("Import und Export")
            .recallSheet(failure: $failure)
        }
    }

    @ViewBuilder private func options(_ library: RecallLibrary) -> some View {
        if format.archive == nil {
            if importing {
                TextField("Neuer Stapelname", text: $name)
            } else if !library.decks.isEmpty {
                Picker("Stapel", selection: $deckID) {
                    ForEach(library.decks) { deck in
                        Text(verbatim: deck.name).tag(Optional(deck.id))
                    }
                }
                .pickerStyle(.navigationLink)
            }
            Text("Nur Vorder- und Rückseiten. Jeder Textimport erstellt einen neuen Stapel ohne Verlauf und Quellen.")
            if format == .anki {
                Text("Anki: eine Karte pro Zeile, getrennt durch einen Tabulator.")
            } else {
                Text("RemNote: eine Karte pro Zeile, zum Beispiel Frage >> Antwort.")
            }
        } else {
            Text("Tagwerk-Archiv mit allen Stapeln, Quellenverweisen und Bewertungen.")
            if format == .csv {
                Text("Öffne CSV-Spalten in Tabellenprogrammen als Text, damit Inhalte nicht als Formeln ausgeführt werden.")
            }
        }
    }

    @ViewBuilder private func confirmation(_ value: RecallPreview) -> some View {
        Section("Vorschau") {
            Text("Stapel: \(value.decks.count) · Karten: \(value.count) · Bewertungen: \(value.reviews)")
            ForEach(Array(value.decks.prefix(3).indices), id: \.self) { index in
                Text(verbatim: value.decks[index])
            }
            if let sample = value.sample { Text(verbatim: sample) }
            if importing {
                if value.linked {
                    Text("Karten mit Quellen bleiben bei fehlendem Zugriff verborgen.")
                }
                Text("Der Import fügt Stapel hinzu. Bestehende Daten bleiben unverändert.")
                Button("Import bestätigen") {
                    guard let input, preview != nil else { return }
                    do {
                        try environment.recall.confirmImport(read(input), preview: value)
                        reset()
                        success = String(localized: "Import abgeschlossen.")
                    } catch { reset(); failure = recallMessage(error) }
                }
                .accessibilityIdentifier("recall.confirmImport")
            } else {
                Text("Die Datei ist unverschlüsselt. Wer Zugriff auf den Zielordner hat, kann sie lesen.")
                Button { picking = true } label: {
                    FormActionLabel("Klartext freigeben und Zielordner wählen", systemImage: "folder")
                }
                .accessibilityIdentifier("recall.confirmExport")
            }
        }
    }

    private func read(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    private func write(to folder: URL, preview: RecallPreview) throws {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let data = try environment.recall.transferData(format: format, deckID: deckID)
        try preview.verify(data)
        let filename = "Tagwerk-\(UUID().uuidString).\(format.fileExtension)"
        try data.write(to: folder.appendingPathComponent(filename), options: .withoutOverwriting)
        reset()
        success = String(localized: "Export gespeichert: \(filename)")
    }

    private func reset() {
        preview = nil
        input = nil
        success = nil
    }
}
