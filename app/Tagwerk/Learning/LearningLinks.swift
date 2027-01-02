import SwiftUI
import TagwerkCore

struct LearningLinkEntry: Identifiable {
    let id: UUID
    let original: String
    let range: Range<String.Index>

    init(block: LearningBlock, selection: TextSelection?) {
        id = block.id
        original = block.text
        if case .selection(let range)? = selection?.indices,
           range.upperBound <= block.text.endIndex,
           let lower = range.lowerBound.samePosition(in: block.text),
           let upper = range.upperBound.samePosition(in: block.text) {
            self.range = lower..<upper
        } else {
            range = block.text.endIndex..<block.text.endIndex
        }
    }

    init(referenceIn block: LearningBlock, range: Range<String.Index>) {
        id = block.id
        original = block.text
        self.range = range
    }

    var isReference: Bool { original[range] == "[[" || original[range] == "@" }

    /// Only intercept an exact replacement of an existing selection. A typed opening
    /// bracket with an empty selection remains ordinary Markdown until the second bracket.
    func startsReference(replacingWith text: String) -> Bool {
        guard !range.isEmpty, text.utf8.count == original.utf8.count - original[range].utf8.count + 1 else { return false }
        let expected = original.replacingCharacters(in: range, with: "[")
        return text.utf8.elementsEqual(expected.utf8)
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
    @FocusState private var searchingDocuments: Bool
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            List {
                if entry.isReference { documentSection }
                webSection
                if !entry.isReference { documentSection }
            }
            .navigationTitle("Link einfügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
            }
            .onAppear {
                if LearningLink.webURL(entry.selected) != nil { address = entry.selected }
                else { label = entry.selected }
                searchingDocuments = entry.isReference
            }
        }
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
    }

    private var webSection: some View {
        Section("Weblink") {
            TextField("Linktext", text: $label)
                .accessibilityIdentifier("learning.link.label")
            TextField("Webadresse", text: $address)
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("learning.link.address")
            PasteButton(payloadType: String.self) { values in
                guard values.count == 1, let value = values.first else { return }
                address = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .accessibilityLabel("Webadresse einfügen")
            .accessibilityIdentifier("learning.link.paste")
            Toggle("Adresse als Linktext", isOn: $rawLink)
            Button("Link einfügen") {
                if let value = LearningLink.web(address, label: rawLink ? address : label) { finish(value) }
            }
            .disabled(LearningLink.webURL(address) == nil)
            .accessibilityIdentifier("learning.link.insert")
        }
    }

    private var documentSection: some View {
        Section("Dokument verknüpfen") {
            TextField("Dokument suchen", text: $query)
                .focused($searchingDocuments)
                .accessibilityIdentifier("learning.link.search")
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
    @State private var availableWidth: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var mathSize: CGFloat = 17
    let text: String

    init(_ text: String) { self.text = text }

    static func formatted(_ value: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: value, options: options)) ?? AttributedString(value)
    }

    enum Fragment {
        case text(AttributedString)
        case formula(LearningFormula)
    }

    /// Parse Markdown once, including emphasis spanning a formula. Never feed LaTeX escapes
    /// or unsupported commands to the Markdown parser. Fall back verbatim on ambiguous markers.
    static func fragments(_ text: String) -> [Fragment] {
        let parts = LearningFormula.parts(in: text)
        if parts.count == 1, let part = parts.first {
            switch part {
            case .markdown(let value): return [.text(formatted(value))]
            case .literal(let value): return [.text(AttributedString(value))]
            case .formula(let value): return [.formula(value)]
            }
        }
        let marker: Character = "\u{FFFC}"
        var markdown = ""
        var replacements = [Fragment]()
        for part in parts {
            switch part {
            case .markdown(let value):
                markdown += value
                continue
            case .literal(let value): replacements.append(.text(AttributedString(value)))
            case .formula(let value): replacements.append(.formula(value))
            }
            markdown.append(marker)
        }
        let parsed = formatted(markdown)
        let characters = parsed.characters
        let positions = characters.indices.filter { characters[$0] == marker }
        guard !text.contains(marker), positions.count == replacements.count else {
            return [.text(AttributedString(text))]
        }
        var result = [Fragment]()
        var start = characters.startIndex
        for (index, replacement) in zip(positions, replacements) {
            if start != index { result.append(.text(AttributedString(parsed[start..<index]))) }
            start = characters.index(after: index)
            let slot = parsed[index..<start]
            guard slot.link == nil, slot.inlinePresentationIntent?.contains(.code) != true else {
                return [.text(AttributedString(text))]
            }
            result.append(replacement)
        }
        if start != characters.endIndex { result.append(.text(AttributedString(parsed[start...]))) }
        return result
    }

    /// Store the generic label only. A rename, lock or deletion must take effect
    /// on the next render without rewriting the Markdown or a card's identity.
    static func resolvingTitles(in value: AttributedString, lookup: (UUID) -> String?) -> AttributedString {
        var result = AttributedString()
        for run in value.runs {
            let slice = value[run.range]
            guard let url = run.link, let id = LearningLink.documentID(url),
                  ["Dokument", "Document"].contains(String(slice.characters)),
                  let title = lookup(id), !title.isEmpty else {
                result.append(AttributedString(slice))
                continue
            }
            result.append(AttributedString(title, attributes: run.attributes))
        }
        return result
    }

    private func display(_ value: AttributedString) -> Text {
        guard text.contains("tagwerk-note:") else { return Text(value) }
        return Text(Self.resolvingTitles(in: value) { id in
            guard let note = environment.recall.availableDocument(id) else { return nil }
            return NoteText.title(note.text)
        })
    }

    @ViewBuilder private var preview: some View {
        let fragments = Self.fragments(text)
        if fragments.count == 1, case .text(let value)? = fragments.first {
            display(value)
        } else {
            mathText(fragments)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
        }
    }

    private func mathText(_ fragments: [Fragment]) -> Text {
        var result = Text(verbatim: "")
        var atLineStart = true
        var needsBreak = false
        let newline = Text(verbatim: "\n")
        for part in fragments {
            let fragment: Text
            let startsWithBreak: Bool
            let endsWithBreak: Bool
            var block = false
            switch part {
            case .text(let value):
                startsWithBreak = value.characters.first?.isNewline == true
                endsWithBreak = value.characters.last?.isNewline == true
                fragment = display(value)
            case .formula(let formula):
                startsWithBreak = false
                endsWithBreak = false
                if let rendered = formula.render(fontSize: mathSize, width: availableWidth),
                   let bitmap = rendered.image.cgImage {
                    let image = Image(bitmap, scale: rendered.image.scale, label: Text("Formel: \(formula.latex)"))
                    fragment = Text(image.renderingMode(.template)).baselineOffset(rendered.baseline)
                    block = formula.block
                } else {
                    fragment = Text(verbatim: formula.source)
                }
            }
            if (needsBreak || block) && !atLineStart && !startsWithBreak {
                result = Text("\(result)\(newline)")
            }
            result = Text("\(result)\(fragment)")
            atLineStart = endsWithBreak
            needsBreak = block
        }
        return result
    }

    var body: some View {
        preview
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
