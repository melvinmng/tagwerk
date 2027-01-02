import Foundation

/// One editor's working text and the last version it actually read or saved.
struct NoteEditorSync {
    var text = ""
    private(set) var lastSaved = ""
    private(set) var conflict: Conflict?

    struct Conflict: Hashable {
        let local: String
        let stored: String
    }

    enum Resolution: Equatable {
        case keep
        case adopt(String)
        case conflict
        case close
    }

    static func resolution(local: String, lastSaved: String, stored: String?, isTrashed: Bool) -> Resolution {
        guard let stored, !isTrashed else { return .close }
        if stored == lastSaved { return .keep }
        if local == lastSaved || local == stored { return .adopt(stored) }
        return .conflict
    }

    enum Action {
        case refresh
        case save
        case useDraft(Conflict)
        case useStored(Conflict)
    }

    enum Status: Equatable {
        case ready, pending, concealed, close, failed
    }

    /// Check the live record in the same main-actor turn as the write. A flush or a dismissal can precede
    /// SwiftUI's revision notification. Only an explicit choice may replace a divergent stored version.
    @MainActor
    mutating func synchronize(_ action: Action, noteID: UUID, store: NoteStore, lock: NoteLock) -> Status {
        let note: NoteRecord
        switch store.noteState(id: noteID) {
        case .absent: return .close
        case .unreadable(let error):
            NotesNavigationLog.noteUnreadable(noteID: noteID, error: String(describing: error))
            retainDraft(noteID, in: store)
            return .failed
        case .present(let record): note = record
        }
        guard note.deletedAt == nil else {
            retainDraft(noteID, in: store)
            return .close
        }
        guard !lock.isConcealed(note, in: store) else {
            retainDraft(noteID, in: store)
            self = NoteEditorSync()
            return .concealed
        }

        guard store.editorDrafts.prepare(noteID) else {
            retainDraft(noteID, in: store)
            return .failed
        }
        let stored = note.text
        if let conflict {
            // Another editor may already have resolved this draft. A new external version requires a fresh choice.
            if stored == conflict.stored, store.editorDrafts.draft(for: noteID, preferring: conflict.local) == conflict.local {
                switch action {
                case .useDraft(let reviewed) where reviewed == conflict:
                    guard store.saveEditorText(conflict.local, to: note) else { return .failed }
                    guard store.editorDrafts.remove(conflict.local, for: noteID) else { return .failed }
                case .useStored(let reviewed) where reviewed == conflict:
                    guard store.editorDrafts.remove(conflict.local, for: noteID) else { return .failed }
                default: break
                }
            }
        } else {
            switch Self.resolution(local: text, lastSaved: lastSaved, stored: stored, isTrashed: false) {
            case .keep:
                if text != stored {
                    guard case .save = action else { return .ready }
                    guard store.saveEditorText(text, to: note) else {
                        retainDraft(noteID, in: store)
                        conflict = Conflict(local: text, stored: stored)
                        return .failed
                    }
                }
            case .conflict: retainDraft(noteID, in: store)
            case .adopt: break
            case .close: return .close
            }
        }

        lastSaved = note.text
        guard store.editorDrafts.remove(lastSaved, for: noteID) else { return .failed }
        conflict = store.editorDrafts.draft(for: noteID, preferring: text).map { Conflict(local: $0, stored: lastSaved) }
        text = conflict?.local ?? lastSaved
        return conflict == nil ? .ready : .pending
    }

    @MainActor
    private func retainDraft(_ id: UUID, in store: NoteStore) {
        if conflict == nil, text != lastSaved { store.editorDrafts.retain(text, for: id) }
    }
}
