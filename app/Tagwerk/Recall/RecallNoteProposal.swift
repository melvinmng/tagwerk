import Foundation
import TagwerkCore

/// The sheet identity contains no note text. A stale editor cannot copy an earlier revision.
struct RecallNoteProposal: Identifiable {
    let source: RecallSource
    let id: Data

    @MainActor
    static func make(noteID: UUID, notes: NoteStore, recall: RecallStore) -> Self? {
        guard let source = try? RecallSource(kind: .note, id: noteID),
              recall.canDetach(source), case .present(let note) = notes.noteState(id: noteID),
              NoteKind(rawValue: note.kindRaw) != nil, !note.isLocked, !notes.isPrivate(note),
              !ChatRegistry.containsCredential(note.text), let sides = RecallPrefill.note(note.text),
              !ChatRegistry.containsCredential(sides.front), !ChatRegistry.containsCredential(sides.back)
        else { return nil }
        return Self(source: source, id: CloudSnapshot.digest(Data(note.text.utf8)))
    }

    @MainActor
    func isCurrent(notes: NoteStore, recall: RecallStore) -> Bool {
        guard recall.canDetach(source), case .present(let note) = notes.noteState(id: source.id),
              NoteKind(rawValue: note.kindRaw) != nil, !note.isLocked, !notes.isPrivate(note) else { return false }
        return id == CloudSnapshot.digest(Data(note.text.utf8))
    }
}
