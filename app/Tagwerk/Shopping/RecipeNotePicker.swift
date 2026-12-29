import SwiftUI
import TagwerkCore

/// The notes that can be the source of "Rezept hinzufügen": the notes of the folder "Rezepte" first, and any other note
/// of the user on request. Private notes (journal, Bible Study, Dream Log, and anything lying in such a folder) never
/// appear: a note is only ever sent to ChatGPT when the user picked it, and these are never offered.
enum RecipeNoteSource {
    struct Entry: Identifiable, Equatable {
        let id: UUID
        let title: String
        /// A recipe note with an ingredient section: it is read on the device.
        let isStructured: Bool
    }

    /// The notes of the folder "Rezepte", newest first.
    @MainActor
    static func recipeNotes(in store: NoteStore) -> [Entry] {
        guard let folder = store.folder(role: .recipes) else { return [] }
        return entries(store.notes(.folder(folder.id)), store: store)
    }

    /// All other notes the user may pick, newest first.
    @MainActor
    static func otherNotes(in store: NoteStore) -> [Entry] {
        let recipesFolderID = store.folder(role: .recipes)?.id
        return entries(store.notes(.all).filter { $0.folderID == nil || $0.folderID != recipesFolderID }, store: store)
    }

    static func matching(_ entries: [Entry], titleQuery: String) -> [Entry] {
        let query = SearchText.fold(titleQuery.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !query.isEmpty else { return entries }
        return entries.filter { SearchText.fold($0.title).contains(query) }
    }

    /// Whether a note may be offered: a free note with text that does not lie in a private folder.
    @MainActor
    static func isOffered(_ note: NoteRecord, store: NoteStore) -> Bool {
        guard note.kind == .free, note.deletedAt == nil,
              !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !store.isPrivate(note)
    }

    @MainActor
    private static func entries(_ notes: [NoteRecord], store: NoteStore) -> [Entry] {
        notes.filter { isOffered($0, store: store) }
            .sorted { $0.createdAt > $1.createdAt }
            .map { Entry(id: $0.id, title: NoteText.title($0.text).isEmpty ? String(localized: "Ohne Titel") : NoteText.title($0.text),
                         isStructured: RecipeNote.parse($0.text) != nil) }
    }
}

/// The part of the input form for the source "Notiz". The sheet with the other notes belongs to the form
/// (`RecipeOtherNotesSheet`), not to this section.
struct RecipeNoteSection: View {
    let store: NoteStore
    @Binding var selectedID: UUID?
    @Binding var showsOthers: Bool

    var body: some View {
        let recipes = RecipeNoteSource.recipeNotes(in: store)
        let selected = selectedID.flatMap { entry(for: $0) }
        Section {
            if let selected {
                RecipeNoteRow(entry: selected, isOn: true) { selectedID = selected.id }
            }
            Button { showsOthers = true } label: {
                FormActionLabel("Andere Notiz wählen …", systemImage: "note.text")
            }
            RecipeNoteSearchResults(entries: recipes, selectedID: selected?.id, selectionIsPinned: true,
                                    emptyMessage: "Im Ordner „Rezepte“ ist noch keine Notiz.",
                                    searchID: AccessibilityID.Shopping.recipeFolderSearch) { selectedID = $0 }
        } header: {
            Text("Notiz")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Eine Notiz mit den Abschnitten „Zutaten“ und „Zubereitung“ liest Tagwerk auf dem iPhone. Jede andere Notiz liest ChatGPT, nachdem du „Zutaten holen“ getippt hast.")
                .foregroundStyle(.secondaryText)
        }
    }

    private func entry(for id: UUID) -> RecipeNoteSource.Entry? {
        guard let note = store.note(id: id), RecipeNoteSource.isOffered(note, store: store) else { return nil }
        return RecipeNoteSource.Entry(id: id, title: NoteText.title(note.text), isStructured: RecipeNote.parse(note.text) != nil)
    }
}

private struct RecipeNoteRow: View {
    let entry: RecipeNoteSource.Entry
    let isOn: Bool
    let onPick: () -> Void

    var body: some View {
        Button(action: onPick) {
            HStack(spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondaryText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    WrappingTextLabel(text: entry.title)
                    HStack(spacing: 5) {
                        Image(systemName: entry.isStructured ? "iphone" : "sparkles")
                            .font(.caption)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .accessibilityHidden(true)
                        WrappingTextLabel(text: entry.isStructured ? String(localized: "Auf dem iPhone") : String(localized: "Mit ChatGPT"),
                                          style: .caption1, color: UIColor(Color.secondaryText))
                    }
                    .foregroundStyle(.secondaryText)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(entry.title))
        .accessibilityValue(entry.isStructured ? Text("Auf dem iPhone") : Text("wird mit ChatGPT gelesen"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// "Andere Notiz wählen …": every note the user may pick, as a sheet of the input form.
struct RecipeOtherNotesSheet: View {
    let store: NoteStore
    @Binding var selectedID: UUID?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = RecipeNoteSource.otherNotes(in: store)
        NavigationStack {
            List {
                RecipeNoteSearchResults(entries: entries, selectedID: selectedID, emptyMessage: "Keine Notizen vorhanden.",
                                        searchID: AccessibilityID.Shopping.recipeOtherNotesSearch) {
                    selectedID = $0
                    dismiss()
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Andere Notiz wählen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } } }
        }
    }
}

private struct RecipeNoteSearchResults: View {
    let entries: [RecipeNoteSource.Entry]
    let selectedID: UUID?
    var selectionIsPinned = false
    let emptyMessage: LocalizedStringKey
    let searchID: String
    let onPick: (UUID) -> Void

    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        let matches = RecipeNoteSource.matching(entries, titleQuery: query)
        searchField
        if entries.isEmpty {
            Text(emptyMessage).foregroundStyle(.secondaryText)
        } else if matches.isEmpty {
            Text("Keine Notizen gefunden.").foregroundStyle(.secondaryText)
        }
        ForEach(matches.filter { !selectionIsPinned || $0.id != selectedID }) { entry in
            RecipeNoteRow(entry: entry, isOn: selectedID == entry.id) {
                isSearchFocused = false
                onPick(entry.id)
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.secondaryText)
                .accessibilityHidden(true)
            TextField("Notiztitel suchen", text: $query,
                      prompt: Text("Notiztitel suchen").foregroundStyle(.secondaryText))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($isSearchFocused)
                .submitLabel(.search)
                .onSubmit { isSearchFocused = false }
                .frame(minHeight: 44)
                .accessibilityAddTraits(.isSearchField)
                .accessibilityIdentifier(searchID)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suche leeren")
            }
        }
    }
}
