import PhotosUI
import SwiftUI
import TagwerkCore

struct LearningOutlineEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let noteID: UUID
    @State private var masking = false
    @State private var draft: LearningOutlineDraft?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if let value = draft, environment.recall.canDetach(value.source), phase == .active {
                    LearningLines(draft: Binding(get: { draft ?? value }, set: { draft = $0 })) { updated, cover in
                        do {
                            try environment.recall.saveOutline(updated) { id in
                                environment.modules.isEnabled(.studyGoals) && StudySources(environment: environment).task(id) != nil
                            }
                            if cover { masking = true } else { dismiss() }
                        } catch { failure = recallMessage(error) }
                    }
                    .privacySensitive()
                } else {
                    Text("Quelle oder Karte nicht verfügbar")
                }
            }
            .navigationTitle("Gliederung und Lernkarten")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } }
            }
            .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            }
        }
        .onAppear {
            guard draft == nil else { return }
            do {
                var value = try environment.recall.outline(noteID: noteID)
                if value.blocks.isEmpty {
                    value.blocks = [LearningBlock(depth: 0, text: "")]
                }
                draft = value
            }
            catch { failure = recallMessage(error) }
        }
        .sheet(isPresented: $masking, onDismiss: { dismiss() }) {
            LearningMediaEditor(noteID: noteID)
        }
        .interactiveDismissDisabled()
    }
}

private struct LearningLines: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selectedPassage: LearningLinkEntry?
    @Binding var draft: LearningOutlineDraft
    let save: (LearningOutlineDraft, Bool) -> Void
    @State private var photo: PhotosPickerItem?
    @State private var failedImage = false
    @FocusState private var focus: UUID?
    @State private var link: LearningLinkEntry?
    @State private var selections: [UUID: TextSelection] = [:]
    @State private var preview = false
    @State private var commands: LearningBlock?
    @State private var showBacklinks = false

    private struct Row: Identifiable {
        let index: Int
        let block: LearningBlock
        var id: UUID { block.id }
    }

    private var visible: [Row] {
        var hiddenBelow: Int?
        var result: [Row] = []
        for (index, line) in draft.blocks.enumerated() {
            if let limit = hiddenBelow, line.depth > limit { continue }
            hiddenBelow = draft.folded.contains(line.id) ? line.depth : nil
            result.append(Row(index: index, block: line))
        }
        return result
    }

    var body: some View {
        let withinBudget = LearningOutline.canExpand(draft.blocks)
        let match = withinBudget ? draft.result : LearningReconciliation(active: [], suspended: [], unresolved: [])
        let candidates = draft.candidates(for: match)
        let ready = withinBudget && photo == nil && draft.hasContent && (try? draft.resolved(using: match)) != nil
        List {
            Section {
                if withinBudget {
                    Text("Karten: \(match.active.count + match.unresolved.count)")
                        .font(.headline).accessibilityIdentifier("learning.count")
                } else {
                    Text("Zu viele Kartendaten. Teile den Text auf. Der bisherige Lernstand bleibt erhalten.")
                }
                Text("Frage == Antwort, Begriff <> Erklärung oder {{Lücke|Hinweis}}")
                    .font(.subheadline).foregroundStyle(.secondaryText)
            }
            Section {
                ForEach(visible) { line in
                    row(line.block, index: line.index)
                }
                Button { add(after: draft.blocks.indices.last) } label: {
                    Label("Zeile hinzufügen", systemImage: "plus")
                }
                .keyboardShortcut(.return, modifiers: .command)
            }
            if environment.notes.attachments != nil {
                Section {
                    PhotosPicker(selection: $photo, matching: .images) {
                        Label("Bild einfügen", systemImage: "photo.badge.plus")
                    }
                    .accessibilityIdentifier("learning.addImage")
                    if draft.blocks.contains(where: { !MarkdownText.attachmentIDs(in: $0.text).isEmpty }) {
                        Button("Sichern und Bild abdecken") { save(draft, true) }
                            .disabled(!ready)
                            .accessibilityIdentifier("learning.coverImage")
                    }
                }
            }
            if !match.unresolved.isEmpty {
                Section("Zuordnung prüfen") {
                    ForEach(match.unresolved.indices, id: \.self) { index in
                        let prompt = match.unresolved[index]
                        Text(verbatim: prompt.front + " → " + prompt.back)
                        Picker("Lernverlauf", selection: Binding(
                            get: { draft.decisions[index] },
                            set: { draft.decisions[index] = $0 }
                        )) {
                            Text("Bitte auswählen").tag(nil as LearningOutlineDraft.Decision?)
                            Text("Als neue Karte anlegen").tag(Optional(LearningOutlineDraft.Decision.fresh))
                            ForEach(candidates, id: \.cardID) { old in
                                Text(verbatim: old.prompt.front + " → " + old.prompt.back + " · " + String(old.cardID.uuidString.prefix(8)))
                                    .tag(Optional(LearningOutlineDraft.Decision.attach(old.cardID)))
                            }
                        }
                    }
                }
            }
            if !candidates.isEmpty {
                Section("Pausiert · Verlauf gesichert") {
                    ForEach(candidates, id: \.cardID) { old in
                        if !draft.decisions.values.contains(.attach(old.cardID)) {
                            Text(verbatim: old.prompt.front + " → " + old.prompt.back)
                        }
                    }
                }
            }
            if environment.modules.isEnabled(.studyGoals) {
                NavigationLink {
                    LearningTaskPicker(taskID: $draft.taskID)
                } label: {
                    if let id = draft.taskID { StudySourceLabel(source: .task(id)) }
                    else { Label("Übungsaufgabe verknüpfen", systemImage: "checkmark.circle") }
                }
            }
            Button("Rückverweise", systemImage: "link") { showBacklinks = true }
                .keyboardShortcut("r", modifiers: [.option, .shift, .command])
            DisclosureGroup("Kartenvorschau") {
                ForEach(match.active.indices, id: \.self) { index in
                    let prompt = match.active[index].prompt
                    VStack(alignment: .leading) {
                        LearningText(prompt.front).font(.headline)
                        LearningText(prompt.back)
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showBacklinks) { LearningBacklinks(noteID: draft.source.id) }
        .confirmationDialog("Befehle", isPresented: Binding(
            get: { commands != nil }, set: { if !$0 { commands = nil } }
        ), presenting: commands) { block in
            Button("Link einfügen") { showLinks(block) }
            Button("Frage und Antwort") { insert(" == ", in: block) }
            Button("Beide Richtungen") { insert(" <> ", in: block) }
            Button("Lückentext") { cloze(block) }
            Button("In einer Zeile einfügen") { paste(block) }
            Button("Rückverweise") { showBacklinks = true }
        }
        .task(id: photo) {
            guard let item = photo else { return }
            defer { if photo == item { photo = nil } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      !Task.isCancelled, photo == item, environment.recall.canDetach(draft.source),
                      let image = LearningImageInput.jpeg(data) else { throw NoteAttachmentStore.Failure.notAnImage }
                let id = UUID()
                let text = MarkdownText.reference(for: id, name: String(localized: "Bild"), isImage: true)
                draft.pendingImages[id] = image
                draft.decisions.removeAll()
                if draft.blocks.count == 1, draft.blocks[0].text.isEmpty { draft.blocks[0].text = text }
                else { draft.blocks.append(LearningBlock(depth: 0, text: text)) }
                focus = nil
            } catch { if !Task.isCancelled { failedImage = true } }
        }
        .alert("Bild nicht verfügbar", isPresented: $failedImage) { Button("OK") {} }
        .sheet(item: $selectedPassage) { entry in
            LearningDrafts(passage: entry.selected.isEmpty ? entry.original : entry.selected, available: {
                guard let note = environment.recall.availableDocument(draft.source.id),
                      note.text.utf8.elementsEqual(draft.original.utf8), note.learningData == draft.metadata,
                      let block = draft.blocks.first(where: { $0.id == entry.id }) else { return false }
                return block.text.utf8.elementsEqual(entry.original.utf8)
            }, accept: { line in
                guard let index = draft.blocks.firstIndex(where: { $0.id == entry.id }) else { return }
                draft.decisions.removeAll()
                draft.folded.remove(entry.id)
                draft.blocks.insert(LearningBlock(depth: draft.blocks[index].depth + 1, text: line), at: index + 1)
            })
        }
        .sheet(item: $link) { entry in
            LearningLinkPicker(source: draft.source, entry: entry) { text in
                if entry.inserting(text, into: &draft.blocks) {
                    draft.decisions.removeAll()
                    selections[entry.id] = nil
                    focus = entry.id
                }
            }
        }
        .onAppear {
            if draft.original.isEmpty { focus = draft.blocks.first?.id }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    focus = nil
                    preview.toggle()
                } label: {
                    if preview { Label("Bearbeiten", systemImage: "pencil") }
                    else { Label("Vorschau", systemImage: "eye") }
                }
                .accessibilityIdentifier("learning.preview")
            }
            ToolbarItem(placement: .confirmationAction) {
                SheetToolbarButton(.save) { save(draft, false) }
                    .disabled(!ready)
                    .accessibilityIdentifier("learning.save")
            }
            ToolbarItemGroup(placement: .keyboard) {
                if let focus, let index = draft.blocks.firstIndex(where: { $0.id == focus }) {
                    Button("Befehle", systemImage: "command") { commands = draft.blocks[index] }
                        .keyboardShortcut("k", modifiers: .command)
                    Button("Link einfügen", systemImage: "link") { showLinks(draft.blocks[index]) }
                        .keyboardShortcut("k", modifiers: [.option, .command])
                        .accessibilityIdentifier("learning.link")
                    Button("Ausrücken", systemImage: "decrease.indent") { adjust(index, by: -1) }
                        .keyboardShortcut("[", modifiers: .command)
                    Button("Einrücken", systemImage: "increase.indent") { adjust(index, by: 1) }
                        .keyboardShortcut("]", modifiers: .command)
                    Button("Zeile hinzufügen", systemImage: "plus") { add(after: index) }
                }
            }
        }
    }

    private func row(_ block: LearningBlock, index: Int) -> some View {
        HStack(alignment: .top) {
            Menu {
                Button("Link einfügen", systemImage: "link") { showLinks(block) }
                Menu("Kartentyp") {
                    Button("Frage und Antwort") { insert(" == ", in: block) }
                    Button("Beide Richtungen") { insert(" <> ", in: block) }
                    Button("Rückwärts") { insert(" << ", in: block) }
                    Button("Lückentext") { cloze(block) }
                    Button("Mehrzeilige Antwort") {
                        guard draft.blocks.indices.contains(index), draft.blocks[index].id == block.id else { return }
                        draft.decisions.removeAll()
                        draft.blocks[index].text += " >>>"
                        add(after: index)
                        adjust(index + 1, by: 1)
                    }
                }
                Menu("Formatieren") {
                    Button("Fett") { format(.bold, block) }
                    Button("Kursiv") { format(.italic, block) }
                    Button("Überschrift") { format(.heading, block) }
                    Button("Code") {
                        let entry = LearningLinkEntry(block: block, selection: selections[block.id])
                        insert("\u{60}" + entry.selected + "\u{60}", in: block)
                    }
                }
                Button("In einer Zeile einfügen", systemImage: "doc.on.clipboard") { paste(block) }
                    .keyboardShortcut(focus == block.id ? KeyboardShortcut("v", modifiers: [.option, .shift, .command]) : nil)
                Button("Kartenentwürfe", systemImage: "sparkles") {
                    selectedPassage = LearningLinkEntry(block: block, selection: selections[block.id])
                    focus = nil
                }
                .disabled(block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("learning.drafts")
                Button("Einrücken", systemImage: "increase.indent") { adjust(index, by: 1) }
                Button("Ausrücken", systemImage: "decrease.indent") { adjust(index, by: -1) }
                Button("Zeile hinzufügen", systemImage: "plus") { add(after: index) }
                if draft.folded.contains(block.id) {
                    Button("Ausklappen") { draft.folded.remove(block.id) }
                } else {
                    Button("Einklappen") { draft.folded.insert(block.id) }
                }
                Button("Zeile entfernen", role: .destructive) {
                    draft.decisions.removeAll()
                    draft.blocks.removeAll { $0.id == block.id }
                }
            } label: {
                Image(systemName: draft.folded.contains(block.id) ? "chevron.right" : "ellipsis.circle")
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("Zeilenaktionen")
            .accessibilityIdentifier("learning.line.actions.\(index)")
            if let image = inlineImage(block.text) {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Bild")
                    .accessibilityIdentifier("learning.inlineImage")
            } else if preview {
                LearningText(block.text).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            } else {
                field(block, index: index)
            }
        }
        .padding(.leading, CGFloat(min(block.depth, 6)) * 10)
    }

    private func inlineImage(_ text: String) -> UIImage? {
        guard text.hasPrefix("!["), let id = MarkdownText.attachmentReferences(in: text).first,
              let close = text.firstIndex(of: "]"),
              text[close...].lowercased() == "](attachment:" + id.uuidString.lowercased() + ")" else { return nil }
        if let data = draft.pendingImages[id] { return UIImage(data: data) }
        let lookup = RecallSources.Lookup(environment.recall.sources)
        guard let image = try? lookup.selectImage(noteID: draft.source.id, attachmentID: id) else { return nil }
        return lookup.image(image, edge: 800)
    }

    private func cloze(_ block: LearningBlock) {
        let entry = LearningLinkEntry(block: block, selection: selections[block.id])
        insert("{{" + entry.selected + "}}", in: block)
    }

    private func paste(_ block: LearningBlock) {
        guard let text = UIPasteboard.general.string else { return }
        insert(text.split(whereSeparator: \.isNewline).joined(separator: " "), in: block)
    }

    private func insert(_ text: String, in block: LearningBlock) {
        let entry = LearningLinkEntry(block: block, selection: selections[block.id])
        guard entry.inserting(text, into: &draft.blocks) else { return }
        draft.decisions.removeAll()
        selections[block.id] = nil
        focus = block.id
    }

    private func format(_ action: MarkdownFormatting.Action, _ block: LearningBlock) {
        guard let index = draft.blocks.firstIndex(where: { $0.id == block.id }) else { return }
        let entry = LearningLinkEntry(block: block, selection: selections[block.id])
        let start = block.text.distance(from: block.text.startIndex, to: entry.range.lowerBound)
        let end = block.text.distance(from: block.text.startIndex, to: entry.range.upperBound)
        let edit = MarkdownFormatting.apply(action, to: block.text, selection: start..<end)
        draft.decisions.removeAll()
        draft.blocks[index].text = edit.text
        let lower = edit.text.index(edit.text.startIndex, offsetBy: edit.selection.lowerBound)
        let upper = edit.text.index(edit.text.startIndex, offsetBy: edit.selection.upperBound)
        selections[block.id] = TextSelection(range: lower..<upper)
        focus = block.id
    }

    private func showLinks(_ block: LearningBlock) {
        link = LearningLinkEntry(block: block, selection: selections[block.id])
        focus = nil
    }

    private func field(_ block: LearningBlock, index: Int) -> some View {
        TextField("Text", text: Binding(get: {
                guard draft.blocks.indices.contains(index), draft.blocks[index].id == block.id else { return block.text }
                return draft.blocks[index].text
            }, set: { newValue in
                guard draft.blocks.indices.contains(index), draft.blocks[index].id == block.id else { return }
                if newValue.contains("[") && selections[block.id] != nil {
                    let entry = LearningLinkEntry(block: draft.blocks[index], selection: selections[block.id])
                    if entry.startsReference(replacingWith: newValue) {
                        link = entry
                        focus = nil
                        return
                    }
                }
                draft.decisions.removeAll()
                if newValue.contains(where: \.isNewline) {
                    var lines = LearningOutline.blocks(markdown: newValue)
                    if newValue.last?.isNewline == true { lines.append(LearningBlock(depth: 0, text: "")) }
                    for i in lines.indices { lines[i].depth += block.depth }
                    if lines.first?.text == block.text { lines[0] = block }
                    focus = lines.last?.id
                    draft.blocks.replaceSubrange(index...index, with: lines)
                } else {
                    draft.blocks[index].text = newValue
                    let reference = newValue.hasSuffix("[[") && newValue == block.text + "[" && !newValue.hasSuffix("\\[[")
                    let mention = newValue == block.text + "@" && (block.text.isEmpty || block.text.last?.isWhitespace == true)
                    if reference || mention {
                        link = LearningLinkEntry(referenceAtEndOf: draft.blocks[index])
                        focus = nil
                    }
                }
            }), selection: Binding(get: { selections[block.id] }, set: { selections[block.id] = $0 }), axis: .vertical)
            .focused($focus, equals: block.id)
            .frame(minHeight: 44)
            .accessibilityIdentifier("learning.line.\(index)")
    }

    private func add(after index: Int?) {
        let line = LearningBlock(depth: index.map { draft.blocks[$0].depth } ?? 0, text: "")
        draft.decisions.removeAll()
        if let index { draft.folded.remove(draft.blocks[index].id) }
        draft.blocks.insert(line, at: (index ?? -1) + 1)
        focus = line.id
    }

    private func adjust(_ index: Int, by delta: Int) {
        guard draft.blocks.indices.contains(index) else { return }
        let limit = index == 0 ? 0 : draft.blocks[index - 1].depth + 1
        let depth = draft.blocks[index].depth
        guard delta < 0 || depth < limit else { return }
        draft.decisions.removeAll()
        draft.blocks[index].depth = max(0, depth + delta)
    }
}
