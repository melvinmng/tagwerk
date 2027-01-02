import Foundation
import SwiftData
import Testing
import TagwerkCore
@testable import Tagwerk

extension NoteStore {
    /// Test helper: the live morning and evening notes.
    func thoughtNotes() -> [NoteRecord] { notes().filter { $0.kind == .morning || $0.kind == .evening } }
}

@MainActor
struct NoteStoreTests {
    @Test func destinationPathsDistinguishFoldersWithTheSameName() {
        let home = NoteFolderInfo(id: UUID(), name: "Privat")
        let work = NoteFolderInfo(id: UUID(), name: "Arbeit")
        let folders = [home.id: home, work.id: work]
        let first = NoteFolderInfo(id: UUID(), name: "Archiv", parentID: home.id)
        let second = NoteFolderInfo(id: UUID(), name: "Archiv", parentID: work.id)
        #expect(NoteFolderSearch.path(first, in: folders) == "Privat › Archiv")
        #expect(NoteFolderSearch.path(second, in: folders) == "Arbeit › Archiv")
    }

    final class Clock { var now = testNow() }
    let container: ModelContainer
    let clock = Clock()
    let store: NoteStore

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        let clock = self.clock
        store = NoteStore(context: container.mainContext, now: { clock.now })
    }

    private func advance(_ seconds: TimeInterval = 60) { clock.now = clock.now.addingTimeInterval(seconds) }

    @Test func create_trims_andIgnoresEmpty() throws {
        #expect(store.create(text: "  \n ") == nil)
        #expect(store.count == 0)
        let note = try #require(store.create(text: " a "))
        #expect(note.text == "a" && note.kindRaw == "free" && note.dayKey == nil && !note.wasDictated && !note.isPinned)
        #expect(note.createdAt == clock.now && note.updatedAt == clock.now && note.processedAt == nil)
        #expect(store.count == 1 && store.note(id: note.id)?.text == "a")
        #expect(store.create(text: "diktiert", wasDictated: true)?.wasDictated == true)
    }

    @Test func notes_pinnedFirst_thenByUpdatedAtDescending() throws {
        let a = try #require(store.create(text: "a")); advance()
        let b = try #require(store.create(text: "b")); advance()
        let c = try #require(store.create(text: "c"))
        #expect(store.notes().map(\.text) == ["c", "b", "a"])
        store.setPinned(a.id, true)
        #expect(store.notes().map(\.text) == ["a", "c", "b"])
        #expect(store.latest?.id == c.id)
        _ = b
    }

    @Test func notes_ascendingReversesWithinPinnedAndUnpinned() throws {
        let a = try #require(store.create(text: "a")); advance()
        let b = try #require(store.create(text: "b")); advance()
        let c = try #require(store.create(text: "c")); advance()
        let d = try #require(store.create(text: "d"))
        store.setPinned(b.id, true)
        store.setPinned(d.id, true)
        #expect(store.notes(sortedBy: .created).map(\.text) == ["d", "b", "c", "a"])
        // Oldest first: still pinned first, but each block turned around.
        #expect(store.notes(sortedBy: .created, ascending: true).map(\.text) == ["b", "d", "a", "c"])
        #expect(store.notes(sortedBy: .title, ascending: true).map(\.text) == ["d", "b", "c", "a"])
        _ = (a, c)
    }

    @Test func updateText_changesUpdatedAtOnlyForNewText() throws {
        let note = try #require(store.create(text: "a"))
        let created = note.updatedAt
        advance()
        store.updateText(note.id, text: "a")
        #expect(note.updatedAt == created)
        store.updateText(note.id, text: "b")
        #expect(note.text == "b" && note.updatedAt == clock.now && note.createdAt == created)
    }

    @Test func setPinned_keepsUpdatedAt() throws {
        let note = try #require(store.create(text: "a"))
        let created = note.updatedAt
        advance()
        store.setPinned(note.id, true)
        #expect(note.isPinned && note.updatedAt == created)
    }

    @Test func filter_ownAndAll() throws {
        #expect(store.thoughtNotes().isEmpty)
        let a = try #require(store.create(text: "a")); advance()
        let b = try #require(store.create(text: "b", kind: .morning, dayKey: "2026-11-18")); advance()
        let c = try #require(store.create(text: "c", kind: .evening, dayKey: "2026-11-18"))
        #expect(store.thoughtNotes().map(\.id) == [c.id, b.id])
        #expect(store.notes(.own).map(\.id) == [a.id])
        #expect(store.notes(.all).count == 3)
        #expect(!store.thoughtNotes().isEmpty)
        #expect(store.note(kind: .morning, dayKey: "2026-11-18")?.id == b.id)
        #expect(store.note(kind: .morning, dayKey: "2026-11-19") == nil)
    }

    @Test func create_thoughtForSameKindAndDay_updatesExisting() throws {
        let first = try #require(store.create(text: "erst", kind: .evening, dayKey: "2026-11-18"))
        advance()
        let second = try #require(store.create(text: "dann", kind: .evening, dayKey: "2026-11-18"))
        #expect(store.count == 1 && first.id == second.id && second.text == "dann" && second.updatedAt == clock.now)
        _ = store.create(text: "anderer Tag", kind: .evening, dayKey: "2026-11-19")
        _ = store.create(text: "andere Art", kind: .morning, dayKey: "2026-11-18")
        #expect(store.count == 3)
    }

    @Test func markProcessed_andDelete() throws {
        let note = try #require(store.create(text: "a"))
        store.markProcessed(note.id, at: clock.now)
        #expect(note.processedAt == clock.now)
        store.delete(note.id)
        #expect(store.count == 0 && store.note(id: note.id) == nil)
    }

    @Test func deleteIfEmpty_removesOnlyEmptyNotes() throws {
        let kept = try #require(store.create(text: "a"))
        let emptied = try #require(store.create(text: "b"))
        store.updateText(emptied.id, text: "  \n")
        store.deleteIfEmpty(kept.id)
        store.deleteIfEmpty(emptied.id)
        #expect(store.notes().map(\.id) == [kept.id])
    }

    @Test func unknownKindRaw_readsAsFree() throws {
        let note = try #require(store.create(text: "a"))
        note.kindRaw = "weekly"
        #expect(note.kind == .free)
        #expect(store.notes(.own).count == 1 && store.thoughtNotes().isEmpty)
    }

    @Test func writes_bumpRevision() throws {
        let before = store.revision
        let note = try #require(store.create(text: "a"))
        store.setPinned(note.id, true)
        #expect(store.revision == before + 2)
    }

    @Test func schema_containsNoteRecord() {
        #expect(ModelContainerFactory.schema.entities.contains { $0.name == "NoteRecord" })
    }

    // MARK: Folders and trash (#152)

    @Test func createFolder_ordersTrimsAndValidates() throws {
        let first = try store.createFolder(name: " Arbeit ")
        let second = try store.createFolder(name: "Haus")
        #expect(first.name == "Arbeit" && first.order == 0 && second.order == 1)
        #expect(throws: NoteFolderRules.NameError.duplicate) { try store.createFolder(name: "arbeit") }
        #expect(throws: NoteFolderRules.NameError.empty) { try store.createFolder(name: "  ") }
        let child = try store.createFolder(name: "Arbeit", parentID: first.id)
        #expect(child.parentID == first.id)
        #expect(store.folderTree().map(\.folder.name) == ["Arbeit", "Haus"])
    }

    @Test func createFolder_supportsDeepNesting() throws {
        var ids: [UUID] = []
        for depth in 1...16 {
            ids.append(try store.createFolder(name: "Level \(depth)", parentID: ids.last).id)
        }
        #expect(throws: NoteFolderRules.MoveError.unknownFolder) {
            try store.createFolder(name: "Missing parent", parentID: UUID())
        }

        let tree = store.folderTree().flatMap(\.flattened)
        #expect(tree.map(\.id) == ids)
        #expect(tree.map(\.depth) == Array(1...16))
        let folders = Dictionary(uniqueKeysWithValues: tree.map { ($0.id, $0.folder) })
        let leaf = try #require(tree.last)
        #expect(NoteFolderSearch.path(leaf.folder, in: folders) == (1...16).map { "Level \($0)" }.joined(separator: " › "))
    }

    @Test func moveFolder_preservesDeepSubtreeAndNotes() throws {
        let root = try store.createFolder(name: "Root")
        var target = root
        for depth in 2...12 {
            target = try store.createFolder(name: "Level \(depth)", parentID: target.id)
        }
        let source = try store.createFolder(name: "Source")
        let child = try store.createFolder(name: "Child", parentID: source.id)
        let leaf = try store.createFolder(name: "Leaf", parentID: child.id)
        let note = try #require(store.create(text: "Deep note", folderID: leaf.id))

        try store.moveFolder(source.id, to: target.id)
        #expect(throws: NoteFolderRules.MoveError.cycle) { try store.moveFolder(source.id, to: leaf.id) }
        #expect(throws: NoteFolderRules.MoveError.cycle) { try store.moveFolder(source.id, to: source.id) }
        #expect(store.folder(id: source.id)?.parentID == target.id)
        #expect(store.folder(id: child.id)?.parentID == source.id)
        #expect(store.folder(id: leaf.id)?.parentID == child.id)
        #expect(store.folderTree().flatMap(\.flattened).first { $0.id == leaf.id }?.depth == 15)
        #expect(store.folderCounts()[source.id] == 1 && store.folderCounts()[root.id] == 1)

        try store.moveFolder(leaf.id, to: nil)
        #expect(store.folderTree().first { $0.id == leaf.id }?.depth == 1)
        #expect(store.notes(.folder(leaf.id)).map(\.id) == [note.id])
    }

    @Test func storedPrivateCycleRemainsPrivateAndOrphansRemainReachable() throws {
        let journal = store.ensureJournalFolder()
        let cycle = NoteFolderRecord(name: "Cycle", parentID: journal.id)
        let child = NoteFolderRecord(name: "Child", parentID: cycle.id)
        let orphan = NoteFolderRecord(name: "Orphan", parentID: UUID())
        let sibling = NoteFolderRecord(name: "Sibling", order: 1)
        for folder in [cycle, child, orphan, sibling] { container.mainContext.insert(folder) }
        journal.parentID = cycle.id
        try container.mainContext.save()
        store.noteExternalInsert()

        let note = try #require(store.create(text: "Protected", folderID: child.id))
        #expect(store.folderTree().map(\.id) == [orphan.id, sibling.id])
        #expect(store.privateFolderIDs() == [journal.id, cycle.id, child.id])
        #expect(store.folderCounts()[child.id] == nil)
        #expect(throws: NoteFolderRules.MoveError.cycle) { try store.moveFolder(child.id, to: orphan.id) }
        #expect(throws: NoteFolderRules.MoveError.systemFolder) { try store.deleteFolder(cycle.id) }
        #expect(store.note(id: note.id)?.folderID == child.id)
        #expect(store.folder(id: journal.id) != nil)
    }

    @Test func renameAndMoveFolder() throws {
        let work = try store.createFolder(name: "Arbeit")
        let home = try store.createFolder(name: "Haus")
        try store.renameFolder(home.id, to: "Zuhause")
        #expect(store.folder(id: home.id)?.name == "Zuhause")
        try store.moveFolder(home.id, to: work.id)
        #expect(store.folder(id: home.id)?.parentID == work.id)
        #expect(throws: NoteFolderRules.MoveError.cycle) { try store.moveFolder(work.id, to: home.id) }
        // A name that exists on the new level blocks the move.
        _ = try store.createFolder(name: "Zuhause")
        #expect(throws: NoteFolderRules.NameError.duplicate) { try store.moveFolder(home.id, to: nil) }
    }

    @Test func create_inFolder_andMoveNotes() throws {
        let folder = try store.createFolder(name: "Ideen")
        let inside = try #require(store.create(text: "drin", folderID: folder.id))
        let loose = try #require(store.create(text: "lose"))
        let thought = try #require(store.create(text: "Gedanke", kind: .evening, dayKey: "2026-11-18", folderID: folder.id))
        // A thought note lands in the fixed folder of its kind, whatever folder was passed.
        #expect(thought.folderID == store.folder(role: .eveningRoutine)?.id)
        #expect(store.notes(.folder(folder.id)).map(\.id) == [inside.id])
        #expect(store.notes(.own).map(\.id) == [loose.id])
        store.move(noteIDs: [loose.id, thought.id], to: folder.id)
        #expect(Set(store.notes(.folder(folder.id)).map(\.id)) == [inside.id, loose.id])
        #expect(thought.folderID == store.folder(role: .eveningRoutine)?.id)
        store.move(noteIDs: [loose.id], to: nil)
        #expect(store.notes(.own).map(\.id) == [loose.id])
        // An unknown folder leaves the note where it is.
        store.move(noteIDs: [loose.id], to: UUID())
        #expect(loose.folderID == nil)
    }

    @Test func moveOpenNote_rejectsUnavailableDestinationsAndTrashedNotes() throws {
        let settings = try AppSettings.current(in: container.mainContext)
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let source = try store.createFolder(name: "Vorhanden")
        let note = try #require(store.create(text: "Text", folderID: source.id))
        let deletedTarget = try store.createFolder(name: "Archiv").id
        try store.deleteFolder(deletedTarget)
        let routineTarget = store.ensureSystemFolder(.morningRoutine, name: "Tagesstart").id

        var savedDraft = false
        for target in [deletedTarget, routineTarget, source.id] {
            store.moveOpenNote(note.id, to: target, lock: lock) { savedDraft = true }
            #expect(!savedDraft && note.folderID == source.id)
        }

        store.trash(note.id)
        #expect(!store.canMoveOpenNote(note, lock: lock))
        store.moveOpenNote(note.id, to: nil, lock: lock) { savedDraft = true }
        #expect(!savedDraft && note.folderID == source.id && note.deletedAt != nil)
    }

    @Test(arguments: NoteKind.allCases.filter { $0 != .free })
    func moveOpenNote_requiresFreeNote(kind: NoteKind) throws {
        let settings = try AppSettings.current(in: container.mainContext)
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let destination = try store.createFolder(name: "Archiv")
        let note = try #require(store.create(text: "Text", kind: kind, dayKey: "2026-11-18"))
        let originalFolder = note.folderID

        #expect(!store.canMoveOpenNote(note, lock: lock))
        var savedDraft = false
        store.moveOpenNote(note.id, to: destination.id, lock: lock) { savedDraft = true }
        #expect(!savedDraft && note.folderID == originalFolder)
    }

    @Test func counts_includeSubfolders() throws {
        let work = try store.createFolder(name: "Arbeit")
        let plans = try store.createFolder(name: "Pläne", parentID: work.id)
        _ = store.create(text: "a", folderID: work.id)
        _ = store.create(text: "b", folderID: plans.id)
        let trashed = try #require(store.create(text: "c", folderID: plans.id))
        store.trash(trashed.id)
        let counts = store.folderCounts()
        #expect(counts[work.id] == 2 && counts[plans.id] == 1)
    }

    @Test func trash_hidesNote_restoreKeepsFolder() throws {
        let folder = try store.createFolder(name: "Ideen")
        let note = try #require(store.create(text: "a", folderID: folder.id))
        store.setPinned(note.id, true)
        store.trash(note.id)
        #expect(store.notes().isEmpty && store.count == 0 && store.trashedCount == 1)
        #expect(store.notes(.trash).map(\.id) == [note.id] && note.deletedAt == clock.now && !note.isPinned)
        #expect(store.notes(.folder(folder.id)).isEmpty && store.latest == nil)
        store.restore(note.id)
        #expect(note.deletedAt == nil && note.folderID == folder.id && store.count == 1)
    }

    @Test func undoTrash_restoresOnlyTheSelectionWithItsPinsAndLocks() throws {
        var announcements: [String] = []
        let undo = UndoCenter(timersEnabled: { false }, announce: { announcements.append($0) })
        let first = try #require(store.create(text: "Private details"))
        let second = try #require(store.create(text: "A different note"))
        let earlier = try #require(store.create(text: "Already in trash"))
        first.isLocked = true
        store.setPinned(first.id, true)
        store.trash(earlier.id)
        store.trash([first.id, second.id, first.id, earlier.id], undo: undo)
        #expect(store.trashedCount == 3)
        #expect(!first.isPinned)
        #expect(announcements.count == 1)
        #expect(undo.notice?.title == "2 Notizen")
        #expect(!announcements.joined().contains(first.text))
        undo.perform()
        #expect(undo.notice == nil)
        #expect(first.deletedAt == nil && first.isPinned && first.isLocked)
        #expect(second.deletedAt == nil && !second.isPinned)
        #expect(earlier.deletedAt != nil)
    }

    @Test func undoTrash_doesNotUndoLaterChangesOrPermanentDeletion() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let restored = try #require(store.create(text: "Restored by hand"))
        let removed = try #require(store.create(text: "Deleted for good")).id
        store.trash([restored.id, removed], undo: undo)
        store.restore(restored.id)
        store.setPinned(restored.id, true)
        store.delete(removed)
        undo.perform()
        #expect(restored.isPinned)
        #expect(store.note(id: removed) == nil)
    }

    @Test func undoFolderDeletion_rebuildsTheTreeWithoutOverwritingANewFolder() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let parent = try store.createFolder(name: "Work").id
        let child = try store.createFolder(name: "Research", parentID: parent).id
        let note = try #require(store.create(text: "Outline", folderID: child))
        store.setPinned(note.id, true)
        try store.deleteFolder(parent, undo: undo)
        #expect(store.folders().isEmpty && store.trashedCount == 1)
        #expect(undo.notice?.title == "Ordner")
        let replacement = try store.createFolder(name: "Work")
        undo.perform()
        #expect(store.folder(id: parent)?.name == "Work (2)")
        #expect(store.folder(id: child)?.parentID == parent)
        #expect(replacement.name == "Work")
        #expect(note.deletedAt == nil && note.folderID == child && note.isPinned)
    }

    @Test func undoDeepFolderDeletionReservesNamesPerParent() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let root = try store.createFolder(name: "Résumé").id
        var parent = root
        for _ in 0..<32 { parent = try store.createFolder(name: "Résumé", parentID: parent).id }
        try store.deleteFolder(root, undo: undo)
        _ = try store.createFolder(name: "resume")
        _ = try store.createFolder(name: "RESUME (2)")
        undo.perform()
        #expect(store.folder(id: root)?.name == "Résumé (3)")
        #expect(store.folder(id: parent)?.name == "Résumé")
        #expect(store.folders().count == 35)
    }

    @Test func undoEmptyFolder_preservesItsPositionAndCreationDate() throws {
        let undo = UndoCenter(timersEnabled: { false }, announce: { _ in })
        let root = try store.createFolder(name: "Home").id
        let child = try store.createFolder(name: "Ideas", parentID: root)
        let id = child.id, createdAt = child.createdAt, order = child.order
        try store.deleteFolder(id, undo: undo)
        advance()
        undo.perform()
        let restored = try #require(store.folder(id: id))
        #expect(restored.parentID == root && restored.order == order && restored.createdAt == createdAt)
    }

    @Test func restore_withoutOldFolder_landsInStandardFolder() throws {
        let folder = try store.createFolder(name: "Ideen")
        let note = try #require(store.create(text: "a", folderID: folder.id))
        store.trash(note.id)
        try store.deleteFolder(folder.id)
        store.restore(note.id)
        #expect(note.folderID == nil && store.notes(.own).map(\.id) == [note.id])
    }

    @Test func deleteFolder_sendsNotesOfSubtreeToTrash() throws {
        let work = try store.createFolder(name: "Arbeit")
        let plans = try store.createFolder(name: "Pläne", parentID: work.id)
        let other = try store.createFolder(name: "Haus")
        let a = try #require(store.create(text: "a", folderID: work.id))
        let b = try #require(store.create(text: "b", folderID: plans.id))
        let c = try #require(store.create(text: "c", folderID: other.id))
        #expect(store.notesAffectedByDeleting(folder: work.id) == 2)
        try store.deleteFolder(work.id)
        #expect(store.folder(id: work.id) == nil && store.folder(id: plans.id) == nil && store.folder(id: other.id) != nil)
        #expect(Set(store.notes(.trash).map(\.id)) == [a.id, b.id])
        #expect(store.notes(.folder(other.id)).map(\.id) == [c.id])
    }

    @Test func systemFolder_cannotBeDeletedOrMoved() throws {
        let system = store.ensureSystemFolder(.journal, name: "Tagebuch mit Gott")
        #expect(store.ensureSystemFolder(.journal, name: "Anders").id == system.id)
        #expect(throws: NoteFolderRules.MoveError.systemFolder) { try store.deleteFolder(system.id) }
        let other = try store.createFolder(name: "Haus")
        #expect(throws: NoteFolderRules.MoveError.systemFolder) { try store.moveFolder(system.id, to: other.id) }
        #expect(throws: NoteFolderRules.MoveError.systemFolder) { try store.moveFolder(other.id, to: system.id) }
        #expect(throws: NoteFolderRules.MoveError.systemFolder) { try store.createFolder(name: "Unter", parentID: system.id) }
        try store.renameFolder(system.id, to: "Mein Tagebuch")
        #expect(store.folder(role: .journal)?.name == "Mein Tagebuch")
    }

    // MARK: Fixed folders (P5)

    @Test func ensureDefaultFolders_createsFiveFoldersOnce() {
        store.ensureDefaultFolders()
        store.ensureDefaultFolders()
        let roles = store.folders().compactMap(\.role)
        #expect(roles.count == 5 && Set(roles) == [.brainDump, .morningRoutine, .eveningRoutine, .dreamLog, .recipes])
        #expect(store.folder(role: .recipes)?.name == "Rezepte")
        #expect(store.folder(role: .brainDump)?.name == "Brain Dump")
        #expect(store.folder(role: .morningRoutine)?.name == "Tagesstart")
        #expect(store.folder(role: .eveningRoutine)?.name == "Tagesabschluss")
        #expect(store.folder(role: .dreamLog)?.name == "Dream Log")
        let orders = NoteStore.defaultFolderRoles.compactMap { store.folder(role: $0)?.order }
        #expect(orders == orders.sorted() && Set(orders).count == 5)
    }

    @Test func ensureDefaultFolders_keepsRenamedFolder() throws {
        store.ensureDefaultFolders()
        let id = try #require(store.folder(role: .brainDump)?.id)
        try store.renameFolder(id, to: "Kopf leeren")
        store.ensureDefaultFolders()
        #expect(store.folder(role: .brainDump)?.name == "Kopf leeren" && store.folders().count == 5)
    }

    @Test func resetFolderName_restoresDefault() throws {
        store.ensureDefaultFolders()
        let folder = try #require(store.folder(role: .morningRoutine))
        #expect(!NoteStore.isRenamed(folder))
        try store.renameFolder(folder.id, to: "Morgen")
        #expect(NoteStore.isRenamed(folder))
        try store.resetFolderName(folder.id)
        #expect(folder.name == "Tagesstart" && !NoteStore.isRenamed(folder))
        // Resetting an unchanged name changes nothing and writes nothing.
        let revision = store.revision
        try store.resetFolderName(folder.id)
        #expect(store.revision == revision)
    }

    @Test func resetFolderName_onOwnFolder_throwsSystemFolderError() throws {
        let own = try store.createFolder(name: "Arbeit")
        #expect(throws: NoteStore.FolderResetError.notASystemFolder) { try store.resetFolderName(own.id) }
        #expect(!NoteStore.isRenamed(own))
        #expect(own.name == "Arbeit")
    }

    @Test func resetFolderName_whenAnotherFolderUsesTheName_throwsDuplicate() throws {
        store.ensureDefaultFolders()
        let folder = try #require(store.folder(role: .brainDump))
        try store.renameFolder(folder.id, to: "Kopf leeren")
        try store.createFolder(name: "Brain Dump")
        #expect(throws: NoteFolderRules.NameError.duplicate) { try store.resetFolderName(folder.id) }
        #expect(folder.name == "Kopf leeren")
    }

    @Test func ensureDefaultFolders_createsRecipesOnce_keepsRename() throws {
        // A user of an older version has the four folders already; the recipes folder is added without a migration.
        for role in [NoteFolderRole.brainDump, .morningRoutine, .eveningRoutine, .dreamLog] {
            store.ensureSystemFolder(role, name: NoteStore.defaultFolderName(for: role))
        }
        #expect(store.folder(role: .recipes) == nil)
        store.ensureDefaultFolders()
        store.ensureDefaultFolders()
        #expect(store.folders().filter { $0.role == .recipes }.count == 1)
        let id = try #require(store.folder(role: .recipes)?.id)
        try store.renameFolder(id, to: "Kochbuch")
        store.ensureDefaultFolders()
        #expect(store.folder(role: .recipes)?.name == "Kochbuch" && store.folders().count == 5)
    }

    @Test func ensureDefaultFolders_withoutChanges_doesNotWrite() {
        store.ensureDefaultFolders()
        let revision = store.revision
        store.ensureDefaultFolders()
        #expect(store.revision == revision)
    }

    /// Notes written before the fixed folders existed (or restored without them) have no folder yet.
    private func legacyNote(kind: NoteKind, dayKey: String, text: String, folderID: UUID? = nil) -> NoteRecord {
        let record = NoteRecord(text: text, kind: kind, dayKey: dayKey, now: clock.now)
        record.folderID = folderID
        container.mainContext.insert(record)
        store.save()
        return record
    }

    @Test func sortRoutineNotes_movesExistingThoughtNotesIntoTheirFolders() {
        let morning = legacyNote(kind: .morning, dayKey: "2026-11-18", text: "m")
        let evening = legacyNote(kind: .evening, dayKey: "2026-11-18", text: "e")
        let dream = legacyNote(kind: .dream, dayKey: "2026-11-18", text: "d")
        store.ensureDefaultFolders()
        #expect(morning.folderID == store.folder(role: .morningRoutine)?.id)
        #expect(evening.folderID == store.folder(role: .eveningRoutine)?.id)
        #expect(dream.folderID == store.folder(role: .dreamLog)?.id)
    }

    @Test func sortRoutineNotes_repairsDanglingFolderID_andCoversTheTrash() {
        let dangling = legacyNote(kind: .morning, dayKey: "2026-11-18", text: "m", folderID: UUID())
        let trashed = legacyNote(kind: .evening, dayKey: "2026-11-17", text: "e")
        store.trash(trashed.id)
        store.ensureDefaultFolders()
        #expect(dangling.folderID == store.folder(role: .morningRoutine)?.id)
        #expect(trashed.folderID == store.folder(role: .eveningRoutine)?.id && trashed.deletedAt != nil)
    }

    @Test func sortRoutineNotes_leavesFreeJournalAndBibleStudyNotesAlone() throws {
        let work = try store.createFolder(name: "Arbeit")
        let free = try #require(store.create(text: "frei", folderID: work.id))
        let loose = try #require(store.create(text: "lose"))
        let journal = try #require(store.create(text: "Eintrag", kind: .journal, dayKey: "2026-11-18"))
        let bible = try #require(store.create(text: "Studie", kind: .bibleStudy, dayKey: "2026-11-18", folderID: work.id))
        let journalFolder = journal.folderID
        store.ensureDefaultFolders()
        #expect(free.folderID == work.id && loose.folderID == nil && bible.folderID == work.id)
        #expect(journal.folderID == journalFolder)
    }

    @Test func saveThought_landsInTheRoutineFolder() throws {
        let morning = try #require(store.saveThought("Gedanke", kind: .morning, dayKey: "2026-11-18", wasDictated: false))
        let dream = try #require(store.saveThought("Traum", kind: .dream, dayKey: "2026-11-18", wasDictated: false))
        #expect(morning.folderID == store.folder(role: .morningRoutine)?.id)
        #expect(dream.folderID == store.folder(role: .dreamLog)?.id)
        #expect(store.notes(.folder(try #require(store.folder(role: .morningRoutine)?.id))).map(\.id) == [morning.id])
    }

    @Test func move_intoRoutineFolders_isRefused() throws {
        store.ensureDefaultFolders()
        let note = try #require(store.create(text: "frei"))
        for role in [NoteFolderRole.morningRoutine, .eveningRoutine, .dreamLog] {
            store.move(noteIDs: [note.id], to: store.folder(role: role)?.id)
            #expect(note.folderID == nil, "moved into \(role)")
        }
    }

    @Test func move_intoBrainDump_works() throws {
        store.ensureDefaultFolders()
        let note = try #require(store.create(text: "frei"))
        let brainDump = try #require(store.folder(role: .brainDump))
        store.move(noteIDs: [note.id], to: brainDump.id)
        #expect(note.folderID == brainDump.id && store.notes(.folder(brainDump.id)).map(\.id) == [note.id])
    }

    @Test func deleteFolder_fixedFolders_throwSystemFolder() throws {
        store.ensureDefaultFolders()
        for role in NoteStore.defaultFolderRoles {
            let id = try #require(store.folder(role: role)?.id)
            #expect(throws: NoteFolderRules.MoveError.systemFolder) { try store.deleteFolder(id) }
        }
    }

    @Test func purgeExpired_removesNotesAfterThirtyDays() throws {
        let calendar = testCalendar()
        let old = try #require(store.create(text: "alt"))
        let recent = try #require(store.create(text: "neu"))
        store.trash(old.id)
        clock.now = calendar.date(byAdding: .day, value: 20, to: clock.now)!
        store.trash(recent.id)
        clock.now = calendar.date(byAdding: .day, value: 11, to: clock.now)!
        #expect(store.purgeExpired(calendar: calendar) == 1)
        #expect(store.note(id: old.id) == nil && store.note(id: recent.id) != nil)
        #expect(store.purgeExpired(calendar: calendar) == 0)
    }

    @Test func filteredTrashSelection_countsAndDeletesOnlyVisibleSelectedNotes() throws {
        let lock = NoteLock(settings: try AppSettings.current(in: container.mainContext), authenticator: FakeDeviceOwnerAuthenticator())
        let visible = try #require(store.create(text: "Visible"))
        let visibleID = visible.id
        let hidden = try #require(store.create(text: "Hidden"))
        let unselected = try #require(store.create(text: "Unselected"))
        store.trash([visibleID, hidden.id, unselected.id], undo: nil)
        let selection: Set<UUID> = [visibleID, hidden.id]
        let deletion = try #require(NoteTrashDeletion(notes: [visible, unselected], scope: .selected(selection), isSearching: true))
        #expect(deletion.title == "1 Notiz endgültig löschen?")
        #expect(store.deleteFromTrash(deletion, lock: lock) == [visibleID])
        #expect(Set(store.notes(.trash).map(\.id)) == [hidden.id, unselected.id])
    }

    @Test func deleteFromTrash_removesOnlyConfirmedEntriesStillInTheTrash() throws {
        let lock = NoteLock(settings: try AppSettings.current(in: container.mainContext), authenticator: FakeDeviceOwnerAuthenticator())
        let kept = try #require(store.create(text: "Live"))
        let restored = try #require(store.create(text: "Restored"))
        let retrash = try #require(store.create(text: "Trashed again"))
        let goneID = try #require(store.create(text: "Remove")).id
        store.trash([restored.id, retrash.id, goneID], undo: nil)
        let deletion = try #require(NoteTrashDeletion(notes: store.notes(.trash), scope: .all, isSearching: false))

        let added = try #require(store.create(text: "Added later"))
        store.trash(added.id)
        store.restore(restored.id)
        store.restore(retrash.id)
        advance()
        store.trash(retrash.id)

        #expect(store.deleteFromTrash(deletion, lock: lock) == [goneID])
        #expect(store.note(id: goneID) == nil)
        #expect(Set(store.notes().map(\.id)) == [kept.id, restored.id])
        #expect(Set(store.notes(.trash).map(\.id)) == [added.id, retrash.id])
        let revision = store.revision
        #expect(store.deleteFromTrash(deletion, lock: lock).isEmpty)
        #expect(store.revision == revision)
    }

    @Test func trashedThought_doesNotBlockANewOneForTheSameDay() throws {
        let first = try #require(store.create(text: "erst", kind: .evening, dayKey: "2026-11-18"))
        store.trash(first.id)
        #expect(store.note(kind: .evening, dayKey: "2026-11-18") == nil)
        let second = try #require(store.create(text: "neu", kind: .evening, dayKey: "2026-11-18"))
        #expect(second.id != first.id && store.thoughtNotes().map(\.id) == [second.id])
    }

    @Test func sortingExtractsTitlesOnlyOnceAndOnlyWhenNeeded() throws {
        let b = try #require(store.create(text: "Banane"))
        advance()
        let a = try #require(store.create(text: "Apfel"))
        advance()
        let c = try #require(store.create(text: "Clementine"))
        store.setPinned(c.id, true)
        let notes = [a, b, c]
        var titles: [String] = []
        func sort(_ order: NoteSortOrder, reversed: Bool = false) -> [UUID] {
            NoteStore.sorted(notes, by: order, ascending: reversed) { text in
                titles.append(text)
                return NoteText.title(text)
            }.map(\.id)
        }
        #expect(sort(.created) == [c.id, a.id, b.id])
        #expect(sort(.modified, reversed: true) == [c.id, b.id, a.id])
        #expect(titles.isEmpty)
        #expect(sort(.title) == [c.id, a.id, b.id])
        #expect(titles == notes.map(\.text))
        titles.removeAll()
        #expect(sort(.title, reversed: true) == [c.id, b.id, a.id])
        #expect(titles.count == notes.count)
    }

    @Test func sorting_byCreatedAndTitle() throws {
        let b = try #require(store.create(text: "Banane")); advance()
        let a = try #require(store.create(text: "Apfel")); advance()
        store.updateText(b.id, text: "Banane 2")
        #expect(store.notes(sortedBy: .modified).map(\.id) == [b.id, a.id])
        #expect(store.notes(sortedBy: .created).map(\.id) == [a.id, b.id])
        #expect(store.notes(sortedBy: .title).map(\.id) == [a.id, b.id])
        store.setPinned(b.id, true)
        #expect(store.notes(sortedBy: .created).map(\.id) == [b.id, a.id])
    }

    @Test func schema_containsNoteFolderRecord() {
        #expect(ModelContainerFactory.schema.entities.contains { $0.name == "NoteFolderRecord" })
    }

    // MARK: Duplicating

    @Test func duplicate_preservesRecipeMarkdownAndResetsNoteState() throws {
        let recipes = store.ensureSystemFolder(.recipes, name: "Rezepte")
        let recipe = try #require(store.create(text: "Curry", wasDictated: true, folderID: recipes.id))
        let text = "# Curry\n\n## Zutaten\n- 250 g Reis\n\n## Zubereitung\n1. Reis kochen.\n"
        store.updateText(recipe.id, text: text)
        store.setPinned(recipe.id, true)
        store.markProcessed(recipe.id, at: clock.now)
        let date = recipe.updatedAt
        advance()
        #expect(store.canDuplicate(recipe))
        let copy = try #require(store.duplicate(recipe.id))
        #expect(copy.id != recipe.id && copy.text == text && copy.folderID == recipes.id)
        #expect(RecipeNote.parse(copy.text) != nil)
        #expect(!copy.isPinned && !copy.wasDictated && copy.processedAt == nil && copy.createdAt == clock.now)
        store.updateText(copy.id, text: "Variante")
        #expect(recipe.text == text && recipe.updatedAt == date && recipe.isPinned && recipe.wasDictated)
        #expect(store.notes(.folder(recipes.id)).count == 2)
    }

    @Test func duplicate_rechecksTheLockEvenInAnOpenSession() throws {
        let note = try #require(store.create(text: "Idee"))
        #expect(store.canDuplicate(note))
        store.setLocked([note.id], true)
        #expect(!store.canDuplicate(note) && store.duplicate(note.id) == nil)
        store.lockHoldsBack = { _ in false }
        #expect(!store.isPrivate(note))
        #expect(!store.canDuplicate(note) && store.duplicate(note.id) == nil)
        #expect(store.duplicate(note.id, text: note.text) == nil)
        #expect(store.count == 1)
    }

    @Test func duplicate_excludesSpecialEntriesPrivateSubfoldersTrashAndEmptyNotes() throws {
        let journal = store.ensureJournalFolder()
        // A restored hierarchy can contain a child the folder picker would not let us create today.
        let child = NoteFolderRecord(name: "Archiv", parentID: journal.id)
        container.mainContext.insert(child)
        let morning = store.ensureSystemFolder(.morningRoutine, name: "Tagesstart")
        let trashed = try #require(store.create(text: "Gelöscht"))
        store.trash(trashed.id)
        var excluded = [trashed, store.createBlank()]
        for folder in [journal, child, morning] {
            excluded.append(try #require(store.create(text: "Gedanke", folderID: folder.id)))
        }
        for kind in NoteKind.allCases where kind != .free {
            excluded.append(try #require(store.create(text: "Eintrag", kind: kind)))
        }
        for note in excluded {
            #expect(!store.canDuplicate(note))
            #expect(store.duplicate(note.id) == nil)
        }
        #expect(store.allNotes().count == excluded.count)
    }

    @Test func duplicate_withoutAttachmentStoreRejectsReferences() throws {
        let note = try #require(store.create(text: MarkdownText.reference(for: UUID(), name: "Foto", isImage: true)))
        #expect(store.duplicate(note.id) == nil && store.count == 1)
    }

    @Test func duplicate_withoutAttachmentStore_keepsTextAndFolder() throws {
        let folder = try store.createFolder(name: "Rezepte")
        let original = try #require(store.create(text: "Alt", folderID: folder.id))
        advance()
        let copy = try #require(store.duplicate(original.id, text: "\n  Neu mit Rand \n"))
        #expect(copy.text == "Neu mit Rand" && copy.folderID == folder.id && copy.kind == .free)
        #expect(copy.createdAt == clock.now && original.text == "Alt")
        #expect(store.count == 2)
    }

    @Test func duplicate_emptyTextPrivateOrTrashedNote_createsNothing() throws {
        let note = try #require(store.create(text: "Alt"))
        #expect(store.duplicate(note.id, text: "  \n") == nil)
        #expect(store.duplicate(UUID(), text: "Text") == nil)
        let journal = store.ensureJournalFolder()
        let entry = try #require(store.create(text: "Tagebuch", kind: .journal, dayKey: "2026-11-20"))
        #expect(store.duplicate(entry.id, text: "Kopie") == nil)
        let inJournalFolder = try #require(store.create(text: "Frei im Tagebuch-Ordner", folderID: journal.id))
        #expect(store.duplicate(inJournalFolder.id, text: "Kopie") == nil)
        store.trash(note.id)
        #expect(store.duplicate(note.id, text: "Kopie") == nil)
        #expect(store.count == 2)
    }

    // MARK: Lookup that tells a missing note from an unreadable store (#305)

    @Test func noteState_presentTrashedAndAbsent() throws {
        let note = try #require(store.create(text: "Gedanke"))
        guard case .present(let found) = store.noteState(id: note.id) else { Issue.record("expected a present note"); return }
        #expect(found.id == note.id)
        store.trash(note.id)
        guard case .present(let trashed) = store.noteState(id: note.id) else { Issue.record("a trashed note is still present"); return }
        #expect(trashed.deletedAt != nil)
        store.delete(note.id)
        guard case .absent = store.noteState(id: note.id) else { Issue.record("a deleted note is absent"); return }
        guard case .absent = store.noteState(id: UUID()) else { Issue.record("an unknown id is absent"); return }
    }

    @Test func noteState_seesANoteThatIsNotSavedYet() {
        let record = NoteRecord(text: "Neu", now: clock.now)
        container.mainContext.insert(record)
        guard case .present = store.noteState(id: record.id) else { Issue.record("a pending insert is present"); return }
    }

    // MARK: Read cache (#310)

    @Test func reads_comeFromTheCacheUntilSomethingSaves() throws {
        let note = try #require(store.create(text: "Gedanke"))
        _ = store.notes(); _ = store.folders(); _ = store.sessions()
        let notesBefore = store.notesCache.fetchCount, foldersBefore = store.foldersCache.fetchCount
        for _ in 0..<5 { _ = store.notes(); _ = store.note(id: note.id); _ = store.folders(); _ = store.sessions(); _ = store.count }
        #expect(store.notesCache.fetchCount == notesBefore, "repeated reads must not fetch again")
        #expect(store.foldersCache.fetchCount == foldersBefore)
        store.updateText(note.id, text: "Geändert")
        #expect(store.notes().first?.text == "Geändert")
        #expect(store.notesCache.fetchCount == notesBefore + 1, "a save invalidates the cache once")
        _ = store.notes()
        #expect(store.notesCache.fetchCount == notesBefore + 1)
    }

    @Test func cache_seesInsertsAndDeletesThatAreNotSavedYet() throws {
        let kept = try #require(store.create(text: "Bleibt"))
        _ = store.notes()
        let pending = NoteRecord(text: "Noch nicht gespeichert", now: clock.now)
        container.mainContext.insert(pending)
        #expect(Set(store.notes().map(\.id)) == [kept.id, pending.id], "an unsaved insert is listed")
        container.mainContext.delete(pending)
        #expect(store.notes().map(\.id) == [kept.id], "an unsaved delete is not listed")
        try container.mainContext.save()
        #expect(store.notes().map(\.id) == [kept.id])
    }

    @Test func cache_followsAWriteThatBypassesTheStore() throws {
        _ = try #require(store.create(text: "Eins"))
        _ = store.notes(); _ = store.folders()
        // Like the backup restore: records go straight into the context, which is saved without `NoteStore.save()`.
        let restored = NoteRecord(text: "Zurückgespielt", now: clock.now)
        let folder = NoteFolderRecord(name: "Zurückgespielter Ordner", parentID: nil, order: 0, now: clock.now)
        container.mainContext.insert(restored)
        container.mainContext.insert(folder)
        try container.mainContext.save()
        #expect(store.notes().contains { $0.id == restored.id }, "the cache follows the save of the context")
        #expect(store.folders().contains { $0.id == folder.id })
    }

    @Test func cache_followsFoldersAndSessions() throws {
        _ = store.folders(); _ = store.sessions()
        let folder = try store.createFolder(name: "Ideen")
        #expect(store.folders().contains { $0.id == folder.id })
        let romans = try #require(BibleBooks.book(number: 45))
        let started = store.startSession(book: romans, passage: BiblePassage(start: BibleReference(chapter: 3, verse: 21), end: nil),
                                         dayKey: "2026-11-20", dateText: "20.11.2026", locale: Locale(identifier: "de_DE"))
        #expect(store.openSession(noteID: started.note.id)?.id == started.session.id)
        store.completeSession(started.session.id)
        #expect(store.openSession(noteID: started.note.id) == nil, "the completed session is read from the store, not from the cache")
    }

    // MARK: Habit revision (#310)

    @Test func habitRevision_ignoresTheAutosaveOfFreeAndBibleStudyNotes() throws {
        let free = try #require(store.create(text: "Gedanke"))
        let romans = try #require(BibleBooks.book(number: 45))
        let bible = store.openBibleNote(book: romans, locale: Locale(identifier: "de_DE"))
        let revision = store.revision, habits = store.habitRevision
        store.updateText(free.id, text: "Gedanke mehr")
        store.updateText(bible.id, text: bible.text + "\nNeue Zeile")
        #expect(store.revision == revision + 2, "views still follow every write")
        #expect(store.habitRevision == habits, "the habits do not read the text of these notes")
    }

    @Test func habitRevision_followsJournalTextSessionsAndOtherWrites() throws {
        let entry = store.openJournalEntry(dayKey: "2026-11-20", locale: Locale(identifier: "de_DE"))
        var habits = store.habitRevision
        store.updateText(entry.id, text: entry.text + "\nHeute geschrieben")
        #expect(store.habitRevision == habits + 1, "writing into the journal entry ticks the habit")
        #expect(store.journalDays(in: PlanDay(dayKey: "2026-11-20")!...PlanDay(dayKey: "2026-11-20")!).count == 1)
        habits = store.habitRevision
        let romans = try #require(BibleBooks.book(number: 45))
        let started = store.startSession(book: romans, passage: nil, freeText: "3,21", dayKey: "2026-11-20", dateText: "20.11.2026",
                                         locale: Locale(identifier: "de_DE"))
        #expect(store.habitRevision > habits, "a started session is written")
        habits = store.habitRevision
        store.completeSession(started.session.id)
        #expect(store.habitRevision > habits, "a completed session ticks the Bible Study habit")
    }
}
