import SwiftUI
import TagwerkCore

struct LearningLinkEntry: Identifiable {
    let id: UUID
    let original: String
    let range: Range<String.Index>

    init(block: LearningBlock, selection: TextSelection?) {
        id = block.id
        original = block.text
        if case .selection(let range)? = selection?.indices {
            self.range = range
        } else {
            range = block.text.endIndex..<block.text.endIndex
        }
    }

    init(referenceAtEndOf block: LearningBlock) {
        id = block.id
        original = block.text
        range = block.text.dropLast(block.text.last == "@" ? 1 : 2).endIndex..<block.text.endIndex
    }

    var selected: String {
        let value = String(original[range])
        return value == "[[" || value == "@" ? "" : value
    }

    func inserting(_ text: String, into blocks: inout [LearningBlock]) -> Bool {
        guard let index = blocks.firstIndex(where: { $0.id == id }),
              blocks[index].text.utf8.elementsEqual(original.utf8) else { return false }
        blocks[index].text.replaceSubrange(range, with: text)
        return true
    }
}

struct LearningLinkPicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let source: RecallSource
    let entry: LearningLinkEntry
    let insert: (String) -> Void
    @State private var address = ""
    @State private var label = ""
    @State private var query = ""
    @State private var rawLink = false

    var body: some View {
        NavigationStack {
            List {
                Section("Weblink") {
                    TextField("Linktext", text: $label)
                    TextField("Webadresse", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityIdentifier("learning.link.address")
                    Toggle("Adresse als Linktext", isOn: $rawLink)
                    Button("Link einfügen") {
                        if let value = LearningLink.web(address, label: rawLink ? address : label) { finish(value) }
                    }
                    .disabled(LearningLink.webURL(address) == nil)
                    .accessibilityIdentifier("learning.link.insert")
                }
                Section("Dokument verknüpfen") {
                    TextField("Dokument suchen", text: $query)
                    ForEach(choices, id: \.id) { note in
                        Button {
                            guard environment.recall.availableDocument(note.id) != nil else { return }
                            let name = label.isEmpty ? String(localized: "Dokument") : label
                            finish(LearningLink.document(note.id, label: name))
                        } label: {
                            Label { Text(verbatim: NoteText.title(note.text)) } icon: { Image(systemName: "doc.text") }
                        }
                    }
                }
            }
            .navigationTitle("Link einfügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
            }
            .onAppear {
                if LearningLink.webURL(entry.selected) != nil { address = entry.selected }
                else { label = entry.selected }
            }
        }
        .privacySensitive()
    }

    private var choices: [NoteRecord] {
        let notes = environment.notes
        _ = notes.revision
        guard environment.recall.canDetach(source) else { return [] }
        let allowed = Set(LearningFolders.choices(notes.folders()).map(\.id))
        let all = notes.notes()
        let unique = Dictionary(grouping: all, by: \.id)
        return all.filter { note in
            note.id != source.id && unique[note.id]?.count == 1 && note.kindRaw == NoteKind.free.rawValue &&
            !note.isLocked && !notes.isPrivate(note) && note.folderID.map(allowed.contains) != false &&
            !environment.noteLock.isConcealed(note, in: notes) && !ChatRegistry.containsCredential(note.text) &&
            (query.isEmpty || NoteText.title(note.text).localizedCaseInsensitiveContains(query))
        }
    }

    private func finish(_ value: String) {
        guard environment.recall.canDetach(source) else { return }
        insert(value)
        dismiss()
    }
}

extension RecallStore {
    func availableDocument(_ id: UUID) -> NoteRecord? {
        guard let source = try? RecallSource(kind: .note, id: id), canDetach(source),
              let note = sources?.notes.note(id: id), note.kindRaw == NoteKind.free.rawValue,
              !ChatRegistry.containsCredential(note.text) else { return nil }
        return note
    }
}

/// Parse inline styles locally. Neither remote images nor previews are fetched.
struct LearningText: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL
    @State private var destination: UUID?
    @State private var external: URL?
    let text: String

    init(_ text: String) { self.text = text }

    static func formatted(_ value: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: value, options: options)) ?? AttributedString(value)
    }

    var body: some View {
        Text(Self.formatted(text))
            .environment(\.openURL, OpenURLAction { url in
                if let id = LearningLink.documentID(url) {
                    guard environment.recall.availableDocument(id) != nil else { return .discarded }
                    destination = id
                } else if let url = LearningLink.webURL(url.absoluteString) {
                    external = url
                } else { return .discarded }
                return .handled
            })
            .sheet(isPresented: Binding(get: { destination != nil }, set: { if !$0 { destination = nil } })) {
                if let destination, environment.recall.availableDocument(destination) != nil {
                    NoteEditorSheet(noteID: destination)
                } else { Text("Quelle oder Karte nicht verfügbar") }
            }
            .confirmationDialog("Weblink öffnen?", isPresented: Binding(
                get: { external != nil }, set: { if !$0 { external = nil } }
            ), titleVisibility: .visible, presenting: external) { url in
                Button("Im Browser öffnen") { openURL(url) }
            } message: { url in Text(verbatim: url.absoluteString) }
    }
}

/// Resolve incoming links on demand, so a lock or a move removes the title without rebuilding an index.
struct LearningBacklinks: View {
    @Environment(AppEnvironment.self) private var environment
    let noteID: UUID
    @State private var selected: UUID?

    private var sources: [NoteRecord] {
        let store = environment.recall
        guard store.availableDocument(noteID) != nil else { return [] }
        let target = noteID.uuidString
        return environment.notes.notes().compactMap { note in
            guard note.id != noteID, note.kindRaw == NoteKind.free.rawValue, !note.isLocked,
                  !environment.notes.isPrivate(note), note.text.localizedCaseInsensitiveContains(target),
                  store.availableDocument(note.id) != nil,
                  LearningText.formatted(note.text).runs.contains(where: {
                      $0.link.flatMap(LearningLink.documentID) == noteID
                  }) else { return nil }
            return note
        }
    }

    var body: some View {
        List {
            let links = sources
            if links.isEmpty { Text("Keine Rückverweise") }
            ForEach(links, id: \.id) { note in
                Button { selected = note.id } label: {
                    Label { Text(verbatim: NoteText.title(note.text)) } icon: { Image(systemName: "arrow.uturn.left") }
                }
            }
        }
        .navigationTitle("Rückverweise")
        .sheet(isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } })) {
            if let selected, sources.contains(where: { $0.id == selected }) { NoteEditorSheet(noteID: selected) }
            else { Text("Quelle oder Karte nicht verfügbar") }
        }
        .privacySensitive()
    }
}
