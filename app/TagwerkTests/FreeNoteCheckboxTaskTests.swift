import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct FreeNoteCheckboxTaskTests {
    let container: ModelContainer
    let store: NoteStore

    init() throws {
        container = try ModelContainerFactory.make(inMemory: true)
        store = NoteStore(context: container.mainContext)
    }

    private func draft(_ note: NoteRecord, index: Int = 0) -> CheckboxTaskDraft? {
        store.freeNoteCheckboxDraft(noteID: note.id, editorText: note.text, index: index)
    }

    @Test func onlyTheVisibleTitleOfTheSelectedLineIsPrefilled() throws {
        let text = """
        Personal notes
        - [ ] Another task
        2. [x] **Read** [chapter one](https://example.org/details)
        Keep this paragraph in the note.
        """
        let folder = try store.createFolder(name: "Reading")
        let note = try #require(store.create(text: text, folderID: folder.id))
        let item = try #require(draft(note, index: 1))
        #expect(item.title == "Read chapter one")
        #expect(item.index == 1)
        #expect(note.text == text)
        let source = try #require(item.freeNote)
        #expect(source.isCurrent(in: store, editorText: text))
        #expect(draft(note, index: 2) == nil)
    }

    @Test func emptyHiddenMarkedAndSensitiveLinesOfferNoTask() throws {
        for text in [
            "- [ ]   ", "- [ ] &nbsp;", "- [ ] ![Image](attachment:\(UUID()))", "plain text",
            "```\n- [ ] Code\n```", "- [ ] Already done → Aufgabe", "* [x] Already done → Task",
            "- [ ] Password: example", "- [ ] Pass**word**: example", "- [ ] API&#95;key: example",
            "- [ ] Safe title\nBearer synthetic", "- [ ] attachment:\(UUID())"
        ] {
            let note = try #require(store.create(text: text))
            #expect(draft(note) == nil)
        }
    }

    @Test func editedTaskTitleIsCheckedAgainForCredentials() {
        #expect(FreeNoteCheckboxSource.titleError("Read chapter two") == nil)
        #expect(FreeNoteCheckboxSource.titleError("Password: example") != nil)
    }

    @Test func freeNoteActionExcludesOtherKinds() throws {
        for kind in NoteKind.allCases where kind != .free {
            let note = try #require(store.create(text: "- [ ] Read", kind: kind))
            #expect(draft(note) == nil)
        }
        let unknown = try #require(store.create(text: "- [ ] Read"))
        unknown.kindRaw = "unknown"
        #expect(draft(unknown) == nil)
        let orphan = try #require(store.create(text: "- [ ] Read", folderID: UUID()))
        #expect(draft(orphan) == nil)
    }

    @Test func permanentLockBlocksTheActionEvenDuringAnUnlockedSession() throws {
        let note = try #require(store.create(text: "- [ ] Read"))
        let source = try #require(draft(note)?.freeNote)
        store.setLocked([note.id], true)
        #expect(draft(note) == nil)
        store.lockHoldsBack = { _ in false }
        #expect(!store.isPrivate(note))
        #expect(draft(note) == nil)
        #expect(!source.isCurrent(in: store, editorText: note.text))
    }

    @Test func privateFoldersAndTheirDescendantsBlockBothNewAndPendingTasks() throws {
        let journal = store.ensureJournalFolder()
        let bible = store.ensureSystemFolder(.bibleStudy, name: "Study")
        let dream = store.ensureSystemFolder(.dreamLog, name: "Dreams")
        let subfolder = NoteFolderRecord(name: "Child", parentID: journal.id, order: 0)
        container.mainContext.insert(subfolder)
        store.save()
        for folder in [journal, bible, dream, subfolder] {
            let note = try #require(store.create(text: "- [ ] Read", folderID: folder.id))
            #expect(draft(note) == nil)
        }
        let moved = try #require(store.create(text: "- [ ] Read"))
        let source = try #require(draft(moved)?.freeNote)
        store.move(noteIDs: [moved.id], to: journal.id)
        #expect(!source.isCurrent(in: store, editorText: moved.text))
    }

    @Test func trashAndPermanentDeletionInvalidateTheSource() throws {
        let text = "- [ ] Read"
        let note = try #require(store.create(text: text))
        let source = try #require(draft(note)?.freeNote)
        store.trash(note.id)
        #expect(draft(note) == nil)
        #expect(!source.isCurrent(in: store, editorText: text))
        let id = note.id
        let lock = NoteLock(settings: try AppSettings.current(in: container.mainContext), authenticator: FakeDeviceOwnerAuthenticator())
        let deletion = try #require(NoteTrashDeletion(notes: [note], scope: .selected([id]), isSearching: false))
        #expect(store.deleteFromTrash(deletion, lock: lock) == [id])
        #expect(store.note(id: id) == nil)
        #expect(!source.isCurrent(in: store, editorText: text))
    }

    @Test func staleEditorAndChangedOrReplacedCheckboxNeverMatch() throws {
        let text = "- [ ] Read\n- [ ] Read"
        let note = try #require(store.create(text: text))
        let source = try #require(draft(note)?.freeNote)
        #expect(!source.isCurrent(in: store, editorText: "- [ ] Read"))
        for replacement in ["- [ ] Read", "- [x] Read\n- [ ] Read", "- [ ] **Read**\n- [ ] Read",
                            "- [ ] Read → Task\n- [ ] Read", "- [ ] Read\nPassword: example"] {
            store.updateText(note.id, text: replacement)
            #expect(!source.isCurrent(in: store, editorText: text))
            #expect(!source.isCurrent(in: store, editorText: replacement))
            #expect(store.freeNoteCheckboxDraft(noteID: note.id, editorText: text, index: 0) == nil)
            #expect(note.text == replacement)
        }
    }
}
