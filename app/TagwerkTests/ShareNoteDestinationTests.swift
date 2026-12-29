import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

@MainActor
struct ShareNoteDestinationTests {
    private let container: ModelContainer
    private let store: NoteStore
    private let lock: NoteLock

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = NoteStore(context: container.mainContext)
        let settings = try AppSettings.current(in: container.mainContext)
        lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
    }

    @Test func newShareDefaultsToRootAndCreatesNothingUntilSave() throws {
        var destination = ShareNoteDestination(importedNoteID: nil)
        #expect(destination == .draft(folderID: nil))
        #expect(store.count == 0)
        let saved = destination.prepareNote(text: "  Text  ", in: store, lock: lock)
        let note = try #require(saved)
        #expect(note.folderID == nil && note.text == "Text")
        #expect(destination == .saved(noteID: note.id))
    }

    @Test func pickerExcludesPrivateAndRoutineBranchesEvenWhenUnlocked() async throws {
        #expect(await lock.setEnabled(true))
        #expect(await lock.setLocksPrivateFolders(true))
        #expect(lock.isUnlocked)
        var allowed = Set<UUID>()
        for role in NoteFolderRole.allCases {
            let folder = store.ensureSystemFolder(role, name: role.rawValue)
            if role == .brainDump || role == .recipes { allowed.insert(folder.id) }
            else {
                // Older data can have children under system folders.
                store.context.insert(NoteFolderRecord(name: "Child", parentID: folder.id))
                store.save()
            }
        }
        let parent = try store.createFolder(name: "Study")
        let child = try store.createFolder(name: "Archive", parentID: parent.id)
        allowed.formUnion([parent.id, child.id])
        let folders = ShareNoteDestination.allowedFolders(store.folders().map(\.info))
        #expect(Set(folders.map(\.id)) == allowed)
        #expect(ShareNoteDestination.folderPath(for: child.id, in: store) == "Study › Archive")
    }

    @Test func deletedFolderRequiresAnExplicitNewChoice() throws {
        let folder = try store.createFolder(name: "Archive")
        let id = folder.id
        var destination = ShareNoteDestination.draft(folderID: id)
        try store.deleteFolder(id)
        let replacement = try store.createFolder(name: "Archive")
        let rejected = destination.prepareNote(text: "Draft", in: store, lock: lock)
        #expect(rejected == nil && store.count == 0)
        #expect(destination == .draft(folderID: id))
        #expect(ShareNoteDestination.folderPath(for: id, in: store) == nil)
        destination = .draft(folderID: replacement.id)
        let saved = destination.prepareNote(text: "Draft", in: store, lock: lock)
        #expect(saved?.folderID == replacement.id && saved?.text == "Draft")
    }

    @Test func changedAncestryHidesThePathAndBlocksSaving() throws {
        let parent = try store.createFolder(name: "Study")
        let child = try store.createFolder(name: "Archive", parentID: parent.id)
        var destination = ShareNoteDestination.draft(folderID: child.id)
        for role in [NoteFolderRole.journal, .bibleStudy, .dreamLog, .morningRoutine, .eveningRoutine] {
            parent.roleRaw = role.rawValue
            store.save()
            #expect(ShareNoteDestination.folderPath(for: child.id, in: store) == nil)
            let result = destination.prepareNote(text: "Draft", in: store, lock: lock)
            #expect(result == nil && store.count == 0 && destination.isDraft)
        }
    }

    @Test func retriesKeepTheSameNoteAndNeverReplaceEditedText() throws {
        let parent = try store.createFolder(name: "Study")
        let child = try store.createFolder(name: "Archive", parentID: parent.id)
        var destination = ShareNoteDestination.draft(folderID: child.id)
        let saved = destination.prepareNote(text: "Link", in: store, lock: lock)
        let note = try #require(saved)
        #expect(note.folderID == child.id)
        store.updateText(note.id, text: "Edited")
        let retry = destination.prepareNote(text: "Link", in: store, lock: lock)
        #expect(retry?.id == note.id && retry?.text == "Edited")
        var resumed = ShareNoteDestination(importedNoteID: note.id)
        let reopened = resumed.prepareNote(text: "Link", in: store, lock: lock)
        #expect(reopened?.id == note.id && reopened?.folderID == child.id)
        #expect(store.count == 1)
    }

    @Test func retryCannotBypassTheLockOrRecreateATrashedNote() async throws {
        let note = try #require(store.create(text: "Existing"))
        var destination = ShareNoteDestination(importedNoteID: note.id)
        store.setLocked([note.id], true)
        #expect(await lock.setEnabled(true))
        lock.lockNow()
        let locked = destination.prepareNote(text: "Draft", in: store, lock: lock)
        #expect(locked == nil && store.count == 1)
        #expect(await lock.unlock(reason: "Test"))
        store.trash(note.id)
        let trashed = destination.prepareNote(text: "Draft", in: store, lock: lock)
        #expect(trashed == nil && store.count == 0 && store.trashedCount == 1)
        #expect(destination == .saved(noteID: note.id))
    }
}
