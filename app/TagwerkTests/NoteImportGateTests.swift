import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

/// The guard of the asynchronous attachment imports of the note editor (#BUG-1): after an `await` the page may only write
/// into the note when it is still loaded, shown and stored.
@MainActor
struct NoteImportGateTests {
    let container: ModelContainer
    let settings: AppSettings
    let authenticator = FakeDeviceOwnerAuthenticator()
    let lock: NoteLock
    let notes: NoteStore

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        settings = try AppSettings.current(in: container.mainContext)
        lock = NoteLock(settings: settings, authenticator: authenticator)
        notes = NoteStore(context: container.mainContext)
        lock.attach(to: notes)
    }

    private func mayWrite(_ id: UUID, isLoaded: Bool = true, wasDeleted: Bool = false, isCancelled: Bool = false) -> Bool {
        NoteImportGate.mayWrite(noteID: id, store: notes, lock: lock, isLoaded: isLoaded, wasDeleted: wasDeleted, isCancelled: isCancelled)
    }

    @Test func mayWrite_loadedStoredNote() throws {
        let note = try #require(notes.create(text: "Text"))
        #expect(mayWrite(note.id))
    }

    @Test func mayWrite_cancelledImportIsRefused() throws {
        let note = try #require(notes.create(text: "Text"))
        #expect(!mayWrite(note.id, isCancelled: true))
    }

    /// The page resets its text when the note is locked (`isLoaded == false`): an import that finishes then would write the
    /// reference into an empty text and replace the whole note.
    @Test func mayWrite_notLoadedPageIsRefused() throws {
        let note = try #require(notes.create(text: "Text"))
        #expect(!mayWrite(note.id, isLoaded: false))
    }

    @Test func mayWrite_deletedPageIsRefused() throws {
        let note = try #require(notes.create(text: "Text"))
        #expect(!mayWrite(note.id, wasDeleted: true))
    }

    /// The page removes an empty note when it closes; an import that finishes afterwards must not write attachment records for it.
    @Test func mayWrite_noteRemovedByDeleteIfEmptyIsRefused() {
        let id = notes.createBlank().id
        #expect(mayWrite(id))
        notes.deleteIfEmpty(id)
        #expect(!mayWrite(id))
    }

    @Test func mayWrite_trashedNoteIsRefused() throws {
        let note = try #require(notes.create(text: "Text"))
        notes.trash(note.id)
        #expect(!mayWrite(note.id))
    }

    /// A lock that took effect (`lockNow`, background) hides the note even before the page has reset itself.
    @Test func mayWrite_concealedNoteIsRefused() async throws {
        let note = try #require(notes.create(text: "Geheim"))
        #expect(await lock.setEnabled(true))
        notes.setLocked([note.id], true)
        #expect(mayWrite(note.id))
        lock.lockNow()
        #expect(lock.isConcealed(note, in: notes))
        #expect(!mayWrite(note.id))
        // After the unlock the page loads the stored text again and an import of the new appearance may write.
        #expect(await lock.unlock(reason: "Test"))
        #expect(mayWrite(note.id))
    }

    @Test func mayWrite_missingNoteIsRefused() {
        #expect(!mayWrite(UUID()))
    }
}

@MainActor
final class CancellationProbe {
    var sawCancellation: Bool?
}

@MainActor
struct NoteImportTasksTests {
    @Test func cancelAll_cancelsRunningImports() async {
        let tasks = NoteImportTasks()
        let probe = CancellationProbe()
        await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
            tasks.start {
                try? await Task.sleep(for: .seconds(60))
                probe.sawCancellation = Task.isCancelled
                finished.resume()
            }
            #expect(tasks.isRunning)
            tasks.cancelAll()
        }
        #expect(probe.sawCancellation == true)
        #expect(!tasks.isRunning)
    }

    @Test func finishedImport_leavesTheList() async {
        let tasks = NoteImportTasks()
        await withCheckedContinuation { (finished: CheckedContinuation<Void, Never>) in
            tasks.start { finished.resume() }
        }
        // The task removes itself after its body returned.
        for _ in 0..<20 where tasks.isRunning { await Task.yield() }
        #expect(!tasks.isRunning)
    }
}

@MainActor
struct NoteInsertStateDismissTests {
    @Test func dismissAll_clearsEveryPresentationButKeepsTheRevision() {
        let state = NoteInsertState()
        state.cover = .scan
        state.renaming = NoteInsertState.Renaming(id: UUID(), name: "Scan")
        state.sharing = NoteInsertState.Sharing(urls: [URL(fileURLWithPath: "/tmp/a.pdf")])
        state.revision = 3
        #expect(state.isPresenting)
        state.dismissAll()
        #expect(state.cover == nil && state.renaming == nil && state.sharing == nil)
        #expect(state.tableSession == nil && state.wideTable == nil)
        #expect(!state.isPresenting)
        #expect(state.revision == 3)
    }
}
