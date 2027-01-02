import SwiftUI
import TagwerkCore

/// Present as a sheet. External callers pass a reference and load the proposed sides only after authorization.
struct RecallCardEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    var deckID: UUID?
    var cardID: UUID?
    var source: RecallSource?
    var proposedSides: @MainActor () -> (front: String, back: String) = { ("", "") }
    var permitsProposal: @MainActor () -> Bool = { true }
    var onCreated: @MainActor () -> Void = {}
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            RecallContent { library in
                let card = cardID.flatMap { library.card(id: $0) }
                if (cardID != nil && card == nil) || !available(source) {
                    Text("Quelle oder Karte nicht verfügbar").onAppear { dismiss() }
                } else {
                    RecallDraftForm(library: library, deckID: deckID, card: card,
                                    source: source, proposedSides: proposedSides, permitsProposal: permitsProposal, onCreated: onCreated, failure: $failure)
                }
            }
            .navigationTitle("Lernkarte")
            .recallSheet(failure: $failure)
        }
    }

    private func available(_ reference: RecallSource?) -> Bool {
        guard let reference else { return true }
        return environment.recall.canDetach(reference) && permitsProposal()
    }
}

private struct RecallDraftForm: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let library: RecallLibrary
    let deckID: UUID?
    let card: RecallCard?
    let source: RecallSource?
    let proposedSides: @MainActor () -> (front: String, back: String)
    let permitsProposal: @MainActor () -> Bool
    let onCreated: @MainActor () -> Void
    @State private var includePage = true
    @State private var scheduler = RecallLearning.Scheduler.fsrs6
    @State private var retention = 90
    @Binding var failure: String?
    @State private var expected: RecallCard?
    @State private var deck: UUID?
    @State private var front = ""
    @State private var back = ""
    @State private var reference: RecallSource?
    @State private var initialized = false
    @State private var invalidated = false
    @State private var addingDeck = false
    @State private var removing = false
    @State private var opening = false
    @State private var choosing = false
    @State private var saved = false
    @State private var preview = false

    private var authorized: Bool {
        guard initialized else { return true }
        guard !invalidated, expected == card else { return false }
        guard let reference else { return source == nil }
        if let source {
            return source == reference && environment.recall.canDetach(source) && permitsProposal()
        }
        return (try? environment.recall.target(for: reference)) != nil
    }

    var body: some View {
        if authorized {
            Form {
                Section("Stapel") {
                    if initialized, !library.decks.isEmpty {
                        Picker("Stapel", selection: $deck) {
                            if !library.decks.contains(where: { $0.id == deck }) {
                                Text("Stapel nicht mehr verfügbar").tag(deck)
                            }
                            ForEach(library.decks) { item in
                                Text(verbatim: item.name).tag(Optional(item.id))
                            }
                        }
                        .pickerStyle(.navigationLink)
                    }
                    Button("Stapel anlegen") { addingDeck = true }
                        .accessibilityIdentifier("recall.addDeck")
                }
                Section("Vorderseite") {
                    RecallSideEditor(title: "Vorderseite", id: "recall.front", text: $front, preview: preview)
                }
                Section("Rückseite") {
                    RecallSideEditor(title: "Rückseite", id: "recall.back", text: $back, preview: preview)
                }
                Section("Quelle (optional)") {
                    if let reference {
                        if let name = title(for: reference) {
                            Text(verbatim: name)
                        }
                        if source?.kind == .book, let page = reference.page {
                            Toggle("Seite \(page) verknüpfen", isOn: $includePage)
                                .accessibilityIdentifier("recall.includePage")
                        }
                        Button("Quelle öffnen") { opening = true }
                            .accessibilityIdentifier("recall.openSource")
                        if source == nil && card?.learning?.occlusion == nil && environment.recall.canDetach(reference) {
                            Button("Quelle entfernen") {
                                guard environment.recall.canDetach(reference) else {
                                    failure = recallMessage(RecallStore.Failure.sourceUnavailable)
                                    return
                                }
                                self.reference = nil
                            }
                        }
                    } else {
                        Button("Quelle auswählen") { choosing = true }
                            .accessibilityIdentifier("recall.chooseSource")
                    }
                }
                if card == nil {
                    Section("Wiederholungen") {
                        Picker("Lernalgorithmus", selection: $scheduler) {
                            Text(verbatim: "FSRS-6").tag(RecallLearning.Scheduler.fsrs6)
                            Text("Klassisch (SM-2)").tag(RecallLearning.Scheduler.classic)
                        }
                        if scheduler == .fsrs6 {
                            Stepper("Ziel-Behaltensquote: \(retention) %", value: $retention, in: 1...99)
                        }
                    }
                }
                Button("Speichern") { save() }
                    .disabled(!initialized || saved || !library.decks.contains(where: { $0.id == deck }))
                    .accessibilityIdentifier("recall.saveCard")
                if let expected {
                    Button("Lernkarte löschen", role: .destructive) { removing = true }
                        .alert("Lernkarte und Bewertungen löschen?", isPresented: $removing) {
                            Button("Löschen", role: .destructive) {
                                do {
                                    try environment.recall.deleteCard(expected)
                                    dismiss()
                                } catch { failure = recallMessage(error) }
                            }
                            Button("Abbrechen", role: .cancel) {}
                        }
                }
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { preview.toggle() } label: {
                        if preview { Label("Bearbeiten", systemImage: "pencil") }
                        else { Label("Vorschau", systemImage: "eye") }
                    }
                    .accessibilityIdentifier("recall.preview")
                }
            }
            .onAppear {
                guard !initialized else { return }
                let defaults = LearningPreferences()
                scheduler = defaults.scheduler
                retention = defaults.retention
                expected = card
                deck = card?.deckID ?? deckID ?? library.decks.first?.id
                reference = card?.source ?? source
                if let card {
                    front = card.front
                    back = card.back
                } else if let source, environment.recall.canDetach(source), permitsProposal() {
                    let sides = proposedSides()
                    front = sides.front
                    back = sides.back
                }
                initialized = true
            }
            .sheet(isPresented: $addingDeck) { RecallDeckEditor(deck: nil) { deck = $0 } }
            .sheet(isPresented: $choosing) { RecallSourcePicker(reference: $reference) }
            .sheet(isPresented: $opening) {
                if let reference { RecallSourcePage(reference: reference) }
            }
        } else {
            Text("Karte oder Zugriff geändert. Öffne die Karte erneut.")
                .onAppear {
                    invalidated = true
                    front = ""
                    back = ""
                    expected = nil
                    reference = nil
                }
        }
    }

    private func title(for source: RecallSource) -> String? {
        switch try? environment.recall.target(for: source) {
        case .note(let id): environment.notes.note(id: id).map { NoteText.title($0.text) }
        case .book(let id, _): environment.books.book(id)?.title
        case nil: nil
        }
    }

    private func save() {
        guard initialized, !saved, let deck else { return }
        guard authorized else {
            invalidated = true
            failure = recallMessage(RecallStore.Failure.sourceUnavailable)
            return
        }
        do {
            if let expected {
                try environment.recall.editCard(expected, deckID: deck, front: front, back: back, source: reference)
            } else {
                let link = try reference.map { try RecallPrefill.reference($0, includePage: includePage) }
                try environment.recall.createCard(deckID: deck, front: front, back: back, source: link,
                                                  learning: .init(scheduler: scheduler, retentionPercent: retention))
                onCreated()
            }
            saved = true
            dismiss()
        } catch { failure = recallMessage(error) }
    }
}

private struct RecallSideEditor: View {
    let title: LocalizedStringKey
    let id: String
    @Binding var text: String
    let preview: Bool
    @State private var selection: TextSelection?
    @FocusState private var focused: Bool

    var body: some View {
        if preview {
            LearningText(text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id + ".preview")
        } else {
            HStack(alignment: .top) {
                TextField(title, text: $text, selection: $selection, axis: .vertical)
                    .focused($focused)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier(id)
                Menu {
                    Button("Fettschrift", systemImage: "bold") { apply(.bold) }
                    Button("Kursiv", systemImage: "italic") { apply(.italic) }
                    Button("Code", systemImage: "chevron.left.forwardslash.chevron.right") { apply(.code) }
                    Button("Formel im Text", systemImage: "function") { apply(.inlineMath) }
                    Button("Formelblock", systemImage: "sum") { apply(.blockMath) }
                } label: {
                    Image(systemName: "textformat").frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Formatieren")
                .accessibilityHint(Text(title))
                .accessibilityIdentifier(id + ".format")
            }
        }
    }

    private func apply(_ action: RecallCardStyle) {
        let range: Range<Int>
        if case .selection(let indices)? = selection?.indices {
            guard let lower = indices.lowerBound.samePosition(in: text),
                  let upper = indices.upperBound.samePosition(in: text) else { return }
            range = text.distance(from: text.startIndex, to: lower)..<text.distance(from: text.startIndex, to: upper)
        } else {
            range = text.count..<text.count
        }
        let edit = action.apply(to: text, selection: range)
        let count = edit.text.count
        let lower = edit.text.index(edit.text.startIndex, offsetBy: min(edit.selection.lowerBound, count))
        let upper = edit.text.index(edit.text.startIndex, offsetBy: min(edit.selection.upperBound, count))
        text = edit.text
        selection = TextSelection(range: lower..<upper)
        focused = true
    }
}

enum RecallCardStyle {
    case bold, italic, code, inlineMath, blockMath

    func apply(to text: String, selection: Range<Int>) -> MarkdownFormatting.Edit {
        let marker: String
        switch self {
        case .bold: return MarkdownFormatting.apply(.bold, to: text, selection: selection)
        case .italic: return MarkdownFormatting.apply(.italic, to: text, selection: selection)
        case .code: marker = "`"
        case .inlineMath: marker = "$"
        case .blockMath: marker = "$$"
        }
        var characters = Array(text)
        let start = min(max(selection.lowerBound, 0), characters.count)
        let end = min(max(selection.upperBound, start), characters.count)
        characters.insert(contentsOf: marker, at: end)
        characters.insert(contentsOf: marker, at: start)
        return .init(text: String(characters), selection: (start + marker.count)..<(end + marker.count))
    }
}

private struct RecallSourcePicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Binding var reference: RecallSource?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                if environment.modules.isEnabled(.recall) {
                    if environment.modules.isEnabled(.notes) {
                        Section("Notizen") {
                            ForEach(environment.notes.notes(), id: \.id) { note in
                                if let link = try? RecallSource(kind: .note, id: note.id),
                                   (try? environment.recall.target(for: link)) != nil {
                                    let title = NoteText.title(note.text)
                                    Button { select(link) } label: {
                                        if title.isEmpty { Text("Ohne Titel") } else { Text(verbatim: title) }
                                    }
                                    .accessibilityIdentifier("recall.source.note")
                                }
                            }
                        }
                    }
                    if environment.modules.isEnabled(.books) {
                        Section("Bücher") {
                            ForEach(environment.books.books) { book in
                                if let link = try? book.recallSource(), (try? environment.recall.target(for: link)) != nil {
                                    Button { select(link) } label: { Text(verbatim: book.title) }
                                        .accessibilityIdentifier("recall.source.book")
                                }
                            }
                        }
                    }
                    Text("Hier erscheinen nur zugängliche Notizen und lokale Bücher aus aktiven Modulen.")
                }
            }
            .navigationTitle("Quelle auswählen")
            .recallSheet(failure: $failure)
        }
    }

    private func select(_ link: RecallSource) {
        guard (try? environment.recall.target(for: link)) != nil else {
            failure = recallMessage(RecallStore.Failure.sourceUnavailable)
            return
        }
        reference = link
        dismiss()
    }
}

struct RecallSourcePage: View {
    @Environment(AppEnvironment.self) private var environment
    let reference: RecallSource

    var body: some View {
        switch try? environment.recall.target(for: reference) {
        case .note(let id):
            NoteEditorSheet(noteID: id)
        case .book(let id, let page):
            if let book = environment.books.book(id) {
                BookReader(book: book, day: environment.recallDay, startingAt: page, access: .recallSource)
            }
        case nil:
            Text("Quelle oder Karte nicht verfügbar")
        }
    }
}
