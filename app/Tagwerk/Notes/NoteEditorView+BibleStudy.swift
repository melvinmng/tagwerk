import SwiftUI
import TagwerkCore

/// A checkbox line that is about to become a task.
struct CheckboxTaskDraft: Identifiable, Equatable {
    /// Position among all checkboxes of the note (`MarkdownText.checkboxTitle(at:in:)`).
    let index: Int
    let title: String
    var freeNote: FreeNoteCheckboxSource?
    var id: Int { index }
}

extension NoteEditorView {
    /// Long presses on the box (`tagwerk-toggle:<index>`) and on its text (`tagwerk-edit:<line>`) share the same action.
    func pageMenu(for url: URL) -> UIMenu? {
        if let menu = attachmentMenu(for: url) { return menu }
        if store.note(id: noteID)?.kind == .free {
            guard let index = checkboxIndex(of: url),
                  let item = store.freeNoteCheckboxDraft(noteID: noteID, editorText: text, index: index) else { return nil }
            return UIMenu(children: [UIAction(title: String(localized: "Als Aufgabe anlegen"), image: UIImage(systemName: "plus.circle")) { _ in
                if isCurrentCheckboxTask(item) { checkboxTask = item }
            }])
        }
        guard store.note(id: noteID)?.kind == .bibleStudy, let index = checkboxIndex(of: url),
              let title = MarkdownText.checkboxTitle(at: index, in: text) else { return nil }
        var actions: [UIAction] = []
        if !hasTaskMarker(at: index) {
            actions.append(UIAction(title: String(localized: "Als Aufgabe anlegen"), image: UIImage(systemName: "plus.circle")) { _ in
                checkboxTask = CheckboxTaskDraft(index: index, title: title)
            })
        }
        let isChecked = MarkdownText.isCheckboxChecked(at: index, in: text) ?? false
        actions.append(UIAction(title: isChecked ? String(localized: "Haken entfernen") : String(localized: "Abhaken"),
                                image: UIImage(systemName: isChecked ? "circle" : "checkmark.circle")) { _ in
            toggleCheckbox(index)
        })
        return UIMenu(children: actions)
    }

    /// The checkbox line at the cursor as a task draft ("Als Aufgabe" of the bar above the keyboard, #307); `nil` while the cursor
    /// stands in no checkbox line, in a line that is a task already, or without a cursor.
    func checkboxDraftAtCursor() -> CheckboxTaskDraft? {
        guard case .selection(let range)? = selection?.indices else { return nil }
        let offset = text.distance(from: text.startIndex, to: range.lowerBound)
        let line = text.prefix(offset).filter(\.isNewline).count + 1
        guard let index = MarkdownText.checkboxIndex(atLine: line, in: text), !hasTaskMarker(at: index),
              let title = MarkdownText.checkboxTitle(at: index, in: text), !title.isEmpty else { return nil }
        return CheckboxTaskDraft(index: index, title: title)
    }

    /// "Als Aufgabe" of the bar: saves the text first, so the line the draft points at is the one in the store, and asks for the task.
    func createTaskAtCursor() {
        guard let draft = checkboxDraftAtCursor() else { return }
        saveText()
        checkboxTask = draft
    }

    func isCurrentCheckboxTask(_ draft: CheckboxTaskDraft) -> Bool {
        guard isLoaded, !wasDeleted else { return false }
        if let source = draft.freeNote {
            return source.noteID == noteID && source.isCurrent(in: store, editorText: text)
        }
        return store.note(id: noteID)?.kind == .bibleStudy && MarkdownText.checkboxTitle(at: draft.index, in: text) == draft.title
    }

    /// A successful write may return after the note was edited, locked or deleted.
    func markCheckboxAsTask(_ draft: CheckboxTaskDraft) {
        guard isCurrentCheckboxTask(draft) else { return }
        text = MarkdownText.markingCheckboxAsTask(at: draft.index, in: text, marker: String(localized: "→ Aufgabe"))
        saveText()
    }

    private func checkboxIndex(of url: URL) -> Int? {
        if url.scheme?.lowercased() == NoteHTMLRenderer.toggleScheme {
            return Int(url.absoluteString.dropFirst(NoteHTMLRenderer.toggleScheme.count + 1))
        }
        if let line = NoteEditTarget.parse(url.absoluteString)?.line { return MarkdownText.checkboxIndex(atLine: line, in: text) }
        return nil
    }

    /// Whether marking the line would change nothing, because it already ends with the marker.
    private func hasTaskMarker(at index: Int) -> Bool {
        MarkdownText.markingCheckboxAsTask(at: index, in: text) == text
    }
}

/// "Als Aufgabe anlegen" on a checkbox line: first the hint that the title leaves the note, then the sheet "Neue Aufgabe"
/// with the title. Nothing is created without the sheet's own button, and the line is marked only after the task exists.
struct CheckboxTaskModifier: ViewModifier {
    @Binding var draft: CheckboxTaskDraft?
    let model: TaskListModel
    let isCurrent: (CheckboxTaskDraft) -> Bool
    let onCreated: (CheckboxTaskDraft) -> Void
    @State private var creating: CheckboxTaskDraft?
    @State private var didCreate = false

    func body(content: Content) -> some View {
        content
            .alert("Als Aufgabe anlegen", isPresented: Binding(get: { draft != nil }, set: { if !$0 { draft = nil } }), presenting: draft) { item in
                Button("Weiter") {
                    guard isCurrent(item) else { return }
                    didCreate = false
                    creating = item
                }
                Button("Abbrechen", role: .cancel) {}
            } message: { item in
                if item.freeNote != nil {
                    Text("Nur der Text dieser Zeile wird als Aufgabentitel übernommen. Du kannst ihn vor dem Speichern ändern.")
                } else {
                    Text("Der Titel wird eine normale Aufgabe und ist dann nicht mehr privat (Erinnerungen, Assistent).")
                }
            }
            .sheet(item: $creating) { item in
                NewTaskSheet(model: model, prefilledTitle: item.title, onCreated: {
                    didCreate = true
                    onCreated(item)
                }, validateCreation: { title in
                    guard isCurrent(item) else { return String(localized: "Die Notiz wurde inzwischen geändert.") }
                    return item.freeNote == nil ? nil : FreeNoteCheckboxSource.titleError(title)
                })
                .onChange(of: isCurrent(item), initial: true) { _, valid in
                    if !valid && !didCreate { creating = nil }
                }
            }
    }
}

extension View {
    func checkboxTask(_ draft: Binding<CheckboxTaskDraft?>, model: TaskListModel, isCurrent: @escaping (CheckboxTaskDraft) -> Bool,
                      onCreated: @escaping (CheckboxTaskDraft) -> Void) -> some View {
        modifier(CheckboxTaskModifier(draft: draft, model: model, isCurrent: isCurrent, onCreated: onCreated))
    }
}
