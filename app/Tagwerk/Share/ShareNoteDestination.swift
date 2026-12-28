import Foundation
import TagwerkCore

/// Only a draft has a folder choice. After creation, all attachment retries follow the note by ID.
enum ShareNoteDestination: Equatable {
    case draft(folderID: UUID?)
    case saved(noteID: UUID)

    init(importedNoteID: UUID?) {
        if let importedNoteID { self = .saved(noteID: importedNoteID) }
        else { self = .draft(folderID: nil) }
    }

    var isDraft: Bool {
        if case .draft = self { return true }
        return false
    }

    /// Walk from the root so a missing parent, a cycle or an excluded ancestor cannot expose a path.
    static func allowedFolders(_ folders: [NoteFolderInfo]) -> [NoteFolderInfo] {
        let children = Dictionary(grouping: folders, by: \.parentID)
        var pending = children[nil] ?? []
        var allowed: [NoteFolderInfo] = []
        while let folder = pending.popLast() {
            guard folder.role?.isPrivate != true, folder.role?.acceptsOwnNotes != false else { continue }
            allowed.append(folder)
            pending.append(contentsOf: children[folder.id] ?? [])
        }
        return allowed
    }

    @MainActor
    static func folderPath(for id: UUID?, in store: NoteStore) -> String? {
        guard let id else { return String(localized: "Notizen") }
        let folders = allowedFolders(store.folders().map(\.info))
        guard let folder = folders.first(where: { $0.id == id }) else { return nil }
        return NoteFolderPickerSheet.path(folder, in: Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0) }))
    }

    @MainActor
    mutating func prepareNote(text: String, in store: NoteStore, lock: NoteLock) -> NoteRecord? {
        switch self {
        case .draft(let folderID):
            if let folderID {
                let folders = Self.allowedFolders(store.folders().map(\.info))
                guard folders.contains(where: { $0.id == folderID }) else { return nil }
            }
            guard let note = store.create(text: text, folderID: folderID) else { return nil }
            self = .saved(noteID: note.id)
            return note
        case .saved(let noteID):
            guard let note = store.note(id: noteID), note.deletedAt == nil,
                  !lock.isConcealed(note, in: store) else { return nil }
            return note
        }
    }
}
