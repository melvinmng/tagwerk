import Foundation
import TagwerkCore

/// Decides whether an attachment import that waited for something (a photo download, the clipboard, the PDF of a scan) may
/// still write into the note editor after it finished.
///
/// While the import waits, the page can lock the note, close, or remove the note because it was empty. The page then holds
/// no text any more (`isLoaded == false`): a reference written into that empty text would be saved over the whole note.
@MainActor
enum NoteImportGate {
    /// - Parameters:
    ///   - isLoaded: the page holds the stored text of the note.
    ///   - wasDeleted: the page closed itself because the note is gone.
    ///   - isCancelled: the import was cancelled (the page disappeared or the note was locked).
    static func mayWrite(noteID: UUID, store: NoteStore, lock: NoteLock, isLoaded: Bool, wasDeleted: Bool,
                         isCancelled: Bool = Task.isCancelled) -> Bool {
        guard !isCancelled, isLoaded, !wasDeleted, let note = store.note(id: noteID), note.deletedAt == nil else { return false }
        return !lock.isConcealed(note, in: store)
    }
}

/// The running attachment imports of one editor page, so the page can cancel them when it goes away or the note is locked.
@MainActor
final class NoteImportTasks {
    private var running: [UUID: Task<Void, Never>] = [:]

    var isRunning: Bool { !running.isEmpty }

    /// Runs the import; it removes itself from the list when it is done.
    func start(_ operation: @escaping @MainActor () async -> Void) {
        let id = UUID()
        running[id] = Task { @MainActor [weak self] in
            await operation()
            self?.running[id] = nil
        }
    }

    /// Cancels every running import. An import checks `Task.isCancelled` after each wait and writes nothing then.
    func cancelAll() {
        let tasks = running.values
        running.removeAll()
        for task in tasks { task.cancel() }
    }
}
