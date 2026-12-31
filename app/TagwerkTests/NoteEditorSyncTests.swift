import Foundation
import SwiftData
import Testing
import TagwerkCore
import UniformTypeIdentifiers
@testable import Tagwerk

struct NoteEditorSyncTests {
    @Test func resolution_ownSaveKeeps() {
        // The user typed on after the last save: the stored text is still the saved one.
        #expect(NoteEditorSync.resolution(local: "Rezept mit mehr", lastSaved: "Rezept", stored: "Rezept", isTrashed: false) == .keep)
        // The editor saved just now and updated its own record of it.
        #expect(NoteEditorSync.resolution(local: "Rezept", lastSaved: "Rezept", stored: "Rezept", isTrashed: false) == .keep)
    }

    @Test func resolution_externalChangeAdopts() {
        #expect(NoteEditorSync.resolution(local: "Recipe", lastSaved: "Recipe", stored: "Rezept", isTrashed: false) == .adopt("Rezept"))
        // Both editors arrived at the same text. Advance the baseline without another write.
        #expect(NoteEditorSync.resolution(local: "Rezept", lastSaved: "Recipe", stored: "Rezept", isTrashed: false) == .adopt("Rezept"))
        // Also a change to an empty text.
        #expect(NoteEditorSync.resolution(local: "Recipe", lastSaved: "Recipe", stored: "", isTrashed: false) == .adopt(""))
    }

    @Test func resolution_divergentEditsConflictEvenWhenOneSideIsEmpty() {
        #expect(NoteEditorSync.resolution(local: "Recipe mit Rest", lastSaved: "Recipe", stored: "Rezept", isTrashed: false) == .conflict)
        #expect(NoteEditorSync.resolution(local: "", lastSaved: "Recipe", stored: "Rezept", isTrashed: false) == .conflict)
        #expect(NoteEditorSync.resolution(local: "Local", lastSaved: "Recipe", stored: "", isTrashed: false) == .conflict)
    }

    @Test func resolution_trashedCloses() {
        #expect(NoteEditorSync.resolution(local: "a", lastSaved: "a", stored: "a", isTrashed: true) == .close)
        #expect(NoteEditorSync.resolution(local: "a", lastSaved: "a", stored: "b", isTrashed: true) == .close)
    }

    @Test func resolution_missingNoteCloses() {
        #expect(NoteEditorSync.resolution(local: "a", lastSaved: "a", stored: nil, isTrashed: false) == .close)
    }

    /// A button of the formatting bar writes through `saveText()`: the stored text is what the page stored itself, so the
    /// store's change does not come back as "adopt".
    @MainActor @Test func formattingAction_isOwnSave() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = NoteStore(context: container.mainContext)
        let note = try #require(store.create(text: "Milch"))
        let edit = MarkdownFormatting.apply(.checkbox, to: "Milch", selection: 5..<5)
        #expect(edit.text == "- [ ] Milch")
        store.updateText(note.id, text: edit.text)
        let stored = store.note(id: note.id)?.text
        #expect(NoteEditorSync.resolution(local: edit.text, lastSaved: edit.text, stored: stored, isTrashed: false) == .keep)
        // The user types on before the delayed save: still the page's own text.
        #expect(NoteEditorSync.resolution(local: edit.text + " 2", lastSaved: edit.text, stored: stored, isTrashed: false) == .keep)
    }
}

/// Exercise the same main-actor operations as revision changes, delayed saves, flushes and reentry.
@MainActor
struct NoteEditorSessionTests {
    let container: ModelContainer
    let store: NoteStore
    let note: NoteRecord
    let authenticator = FakeDeviceOwnerAuthenticator()
    let lock: NoteLock

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        settings.noteLockEnabled = true
        lock = NoteLock(settings: settings, authenticator: authenticator)
        let notes = NoteStore(context: container.mainContext)
        store = notes
        note = try #require(notes.create(text: "Original"))
        lock.attach(to: store)
    }

    private func open() -> NoteEditorSync {
        var editor = NoteEditorSync()
        _ = editor.synchronize(.refresh, noteID: note.id, store: store, lock: lock)
        return editor
    }

    @Test func flushBeforeRevisionAndReentryKeepBothVersionsUntilChoice() throws {
        var editor = open()
        editor.text = "Local"
        store.updateText(note.id, text: "External")
        let revision = store.revision
        let flushID = UUID()
        store.registerFlush(id: flushID, noteID: note.id) {
            _ = editor.synchronize(.save, noteID: note.id, store: store, lock: lock)
        }
        store.flushPendingEdits()
        store.unregisterFlush(id: flushID)
        let conflict = try #require(editor.conflict)
        #expect(conflict.local == "Local" && conflict.stored == "External")
        _ = editor.synchronize(.save, noteID: note.id, store: store, lock: lock)
        var reopened = open()
        #expect(reopened.conflict == conflict)
        _ = reopened.synchronize(.useStored(conflict), noteID: note.id, store: store, lock: lock)
        // A stale editor cannot resurrect the rejected draft.
        _ = editor.synchronize(.useDraft(conflict), noteID: note.id, store: store, lock: lock)
        #expect(open().conflict == nil && editor.text == "External")
        #expect(note.text == "External" && store.revision == revision && store.count == 1)
    }

    @Test func concurrentEditorsRequireReviewOfTheLatestStoredText() throws {
        var first = open(), second = open()
        first.text = "First"
        second.text = "Second"
        _ = first.synchronize(.save, noteID: note.id, store: store, lock: lock)
        _ = second.synchronize(.refresh, noteID: note.id, store: store, lock: lock)
        let stale = try #require(second.conflict)
        first.text = "Updated"
        _ = first.synchronize(.save, noteID: note.id, store: store, lock: lock)
        _ = second.synchronize(.useDraft(stale), noteID: note.id, store: store, lock: lock)
        let current = try #require(second.conflict)
        #expect(current.stored == "Updated" && current.local == "Second" && note.text == "Updated")
        _ = second.synchronize(.useStored(stale), noteID: note.id, store: store, lock: lock)
        #expect(second.conflict == current)
        _ = second.synchronize(.useDraft(current), noteID: note.id, store: store, lock: lock)
        #expect(note.text == "Second" && second.lastSaved == "Second" && open().conflict == nil)
    }

    @Test func relockConcealsBothVersionsAndRejectsLateChoiceWithoutPrompting() async throws {
        store.setLocked([note.id], true)
        #expect(await lock.unlock(reason: "Test"))
        var editor = open()
        editor.text = "Private draft"
        store.updateText(note.id, text: "Private update")
        _ = editor.synchronize(.refresh, noteID: note.id, store: store, lock: lock)
        let conflict = try #require(editor.conflict)
        lock.lockNow()
        let revision = store.revision
        _ = editor.synchronize(.useDraft(conflict), noteID: note.id, store: store, lock: lock)
        #expect(editor.conflict == nil && editor.text.isEmpty && editor.lastSaved.isEmpty)
        #expect(open().conflict == nil && !lock.isUnlocked && authenticator.prompts == 1)
        #expect(store.revision == revision && note.isLocked && note.text == "Private update")
        #expect(await lock.unlock(reason: "Test"))
        var reopened = open()
        #expect(reopened.conflict == conflict)
        _ = reopened.synchronize(.useDraft(conflict), noteID: note.id, store: store, lock: lock)
        #expect(note.text == "Private draft" && note.isLocked && store.count == 1)
    }

    @Test func lockBeforeRevisionRetainsUnsavedTextWithoutWritingIt() async throws {
        var editor = open()
        editor.text = "Local"
        store.updateText(note.id, text: "External")
        store.setLocked([note.id], true)
        let revision = store.revision
        let result = editor.synchronize(.save, noteID: note.id, store: store, lock: lock)
        #expect(result == .concealed && editor.text.isEmpty && editor.conflict == nil)
        #expect(authenticator.prompts == 0 && note.text == "External" && store.revision == revision)
        #expect(await lock.unlock(reason: "Test"))
        #expect(open().conflict == NoteEditorSync.Conflict(local: "Local", stored: "External"))
    }

    @Test func separateDraftsSurviveTrashAndRestoreWithoutResurrectingTheNote() throws {
        var first = open(), second = open()
        first.text = "First"
        second.text = "Second"
        store.updateText(note.id, text: "External")
        _ = first.synchronize(.save, noteID: note.id, store: store, lock: lock)
        _ = second.synchronize(.save, noteID: note.id, store: store, lock: lock)
        #expect(first.conflict?.local == "First" && second.conflict?.local == "Second")
        store.trash(note.id)
        let result = first.synchronize(.save, noteID: note.id, store: store, lock: lock)
        #expect(result == .close && note.deletedAt != nil && note.text == "External")
        store.restore(note.id)
        var reopened = open()
        let conflict = try #require(reopened.conflict)
        #expect(conflict.local == "First")
        _ = reopened.synchronize(.useStored(conflict), noteID: note.id, store: store, lock: lock)
        #expect(reopened.conflict?.local == "Second" && note.text == "External")
    }

    @Test func emptyStoredVersionAndAttachmentSurviveClosingUntilResolved() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let attachments = NoteAttachmentStore(context: container.mainContext, directory: directory)
        let notes = NoteStore(context: container.mainContext, attachments: attachments)
        let data = Data("Example".utf8)
        let file = try attachments.addData(data, fileName: "Example.txt", type: .plainText, role: .plain, to: note.id)
        var editor = open()
        editor.text = MarkdownText.reference(for: file.id, name: "Example.txt", isImage: false)
        let otherEditor = UUID()
        notes.registerFlush(id: otherEditor, noteID: note.id) {}
        notes.updateText(note.id, text: "")
        notes.finishEditing(note.id)
        #expect(notes.count == 1 && attachments.data(for: file.id) == data)
        notes.unregisterFlush(id: otherEditor)
        _ = editor.synchronize(.save, noteID: note.id, store: notes, lock: lock)
        notes.finishEditing(note.id)
        #expect(notes.count == 1 && attachments.data(for: file.id) == data)
        var reopened = NoteEditorSync()
        _ = reopened.synchronize(.refresh, noteID: note.id, store: notes, lock: lock)
        let conflict = try #require(reopened.conflict)
        #expect(conflict.stored.isEmpty && conflict.local == editor.text)
        _ = reopened.synchronize(.useDraft(conflict), noteID: note.id, store: notes, lock: lock)
        notes.finishEditing(note.id)
        #expect(note.text == editor.text && attachments.data(for: file.id) == data)
    }

    @Test func protectedDraftSurvivesStoreReplacementUntilExplicitResolution() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        store.setLocked([note.id], true)
        #expect(await lock.unlock(reason: "Test"))
        var editor = open()
        editor.text = "Local"
        store.updateText(note.id, text: "External")
        let writer = NoteStore(context: container.mainContext, draftDirectory: directory)
        _ = editor.synchronize(.save, noteID: note.id, store: writer, lock: lock)
        let conflict = try #require(editor.conflict)
        let flags = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(flags.isExcludedFromBackup == true)
        lock.lockNow()
        let reader = NoteStore(context: container.mainContext, draftDirectory: directory)
        var reopened = NoteEditorSync()
        _ = reopened.synchronize(.refresh, noteID: note.id, store: reader, lock: lock)
        #expect(reopened.conflict == nil && reopened.text.isEmpty && note.isLocked)
        #expect(await lock.unlock(reason: "Test"))
        _ = reopened.synchronize(.refresh, noteID: note.id, store: reader, lock: lock)
        #expect(reopened.conflict == conflict)
        _ = reopened.synchronize(.useStored(conflict), noteID: note.id, store: reader, lock: lock)
        #expect(note.text == "External" && note.isLocked)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test func unreadableArchiveIsNeverReplacedOrPruned() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: note.id.uuidString)
        let bytes = Data("invalid".utf8)
        try bytes.write(to: url)
        let drafts = NoteEditorDrafts(directory: directory)
        drafts.retain("Local", for: note.id)
        #expect(!drafts.canPrune(note.id))
        #expect(try Data(contentsOf: url) == bytes)
        try JSONEncoder().encode(["Earlier"]).write(to: url)
        #expect(drafts.prepare(note.id))
        #expect(try JSONDecoder().decode([String].self, from: Data(contentsOf: url)) == ["Earlier", "Local"])
    }

    @Test func failedChoiceRestoresTheRecordAndKeepsTheConflict() throws {
        let failing = NoteStore(context: container.mainContext, saveContext: { _ in throw CocoaError(.fileWriteUnknown) })
        var editor = open()
        editor.text = "Draft"
        store.updateText(note.id, text: "External")
        let timestamp = note.updatedAt
        _ = editor.synchronize(.refresh, noteID: note.id, store: failing, lock: lock)
        let conflict = try #require(editor.conflict)
        let result = editor.synchronize(.useDraft(conflict), noteID: note.id, store: failing, lock: lock)
        #expect(result == .failed && editor.conflict == conflict)
        #expect(note.text == "External" && note.updatedAt == timestamp && failing.revision == 0)
    }
}
