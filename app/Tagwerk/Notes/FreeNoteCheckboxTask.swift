import Foundation
import TagwerkCore

/// Kept in the editor for comparison only. An index and a title cannot distinguish two identical lines
/// when one is removed, or detect changes to the check mark or the Markdown behind a title.
struct FreeNoteCheckboxSource: Equatable {
    let noteID: UUID
    fileprivate let original: String

    @MainActor
    func isCurrent(in store: NoteStore, editorText: String) -> Bool {
        // A temporary unlock permits reading, never promoting a locked note to a task.
        guard case .present(let note) = store.noteState(id: noteID),
              note.kindRaw == NoteKind.free.rawValue, note.deletedAt == nil,
              !note.isLocked, !store.isPrivate(note) else { return false }
        if let folderID = note.folderID, store.folder(id: folderID) == nil { return false }
        return note.text == original && editorText == original
    }

    @MainActor
    static func titleError(_ title: String) -> String? {
        guard ChatRegistry.containsCredential(title) else { return nil }
        return String(localized: "Entferne mögliche Zugangsdaten aus dem Aufgabentitel.")
    }
}

extension NoteStore {
    /// Only the visible title goes to the task form. Check the source as well as the decoded title,
    /// since markup can hide a credential or split it across several text runs.
    func freeNoteCheckboxDraft(noteID: UUID, editorText: String, index: Int) -> CheckboxTaskDraft? {
        let source = FreeNoteCheckboxSource(noteID: noteID, original: editorText)
        guard source.isCurrent(in: self, editorText: editorText),
              let title = MarkdownText.newTaskTitle(at: index, in: editorText),
              !ChatRegistry.containsCredential(editorText), FreeNoteCheckboxSource.titleError(title) == nil,
              !title.localizedCaseInsensitiveContains(MarkdownText.attachmentScheme + ":") else { return nil }
        return CheckboxTaskDraft(index: index, title: title, freeNote: source)
    }
}
