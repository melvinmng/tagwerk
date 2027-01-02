import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct LearningOutlineStoreTests {
    @Test func plainNoteEditsOnlyAddCardsInSelectedFoldersAndPreserveUncertainHistory() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let notes = NoteStore(context: context)
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let books = BookLibrary(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
        ModuleController(settings: settings, context: context).setEnabled(true, for: .recall)
        let recall = RecallStore(context: context, sources: .init(notes: notes, lock: lock, books: books, settings: settings))
        let folder = try notes.createFolder(name: "Semester", parentID: nil)
        let child = try notes.createFolder(name: "Course", parentID: folder.id)
        let note = notes.createBlank(folderID: child.id)
        #expect(notes.saveEditorText("A == B", to: note))
        try recall.updateLearningDocument(note.id)
        #expect(try recall.library().cards.isEmpty)
        try notes.setLearningFolder(folder.id, paused: false)
        try recall.updateLearningDocument(note.id)
        let first = try #require(recall.library().cards.first)
        let event = RecallReview(day: PlanDay(year: 2028, month: 1, day: 1), rating: .good)
        try recall.review(first, event: event)
        #expect(notes.saveEditorText("A == B\nC <> D", to: note))
        try recall.updateLearningDocument(note.id)
        #expect(try recall.library().cards.count == 3)
        #expect(try recall.library().card(id: first.id)?.reviews == [event])
        #expect(notes.saveEditorText("A == Z\nC <> D", to: note))
        try recall.updateLearningDocument(note.id)
        #expect(LearningDocument.needsReview(note.learningData, text: note.text))
        #expect(try recall.library().cards.isEmpty)
        #expect(try RecallStorage(context).library.card(id: first.id)?.reviews == [event])
        #expect(try recall.outline(noteID: note.id).result.unresolved.count == 1)
    }

    @Test func movingAManualDeckChangesItsFolderScopeWithoutLosingReviews() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.notesModuleEnabled = true
        settings.recallModuleEnabled = true
        let notes = NoteStore(context: context)
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let books = BookLibrary(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let recall = RecallStore(context: context, sources: .init(notes: notes, lock: lock, books: books, settings: settings))
        let parent = try notes.createFolder(name: "Semester", parentID: nil)
        let child = try notes.createFolder(name: "Course", parentID: parent.id)
        let deck = try recall.createDeck(name: "Vocabulary", folderID: child.id)
        let id = try recall.createCard(deckID: deck, front: "A", back: "B")
        let day = PlanDay(year: 2028, month: 1, day: 1)
        let event = RecallReview(day: day, rating: .good)
        let original = try recall.library()
        try recall.review(#require(original.card(id: id)), event: event)
        let tree = try recall.tree(in: original, day: day)
        #expect(tree.ids(in: .folder(parent.id)) == [id])
        #expect(tree.rows(collapsed: []).last?.scope == .deck(deck))
        let expected = try #require(original.decks.first)
        try recall.updateDeck(expected, name: "Moved", folderID: parent.id)
        let after = try recall.library()
        #expect(after.card(id: id)?.reviews == [event])
        #expect(try recall.tree(in: after, day: day).ids(in: .folder(child.id)).isEmpty)
        try notes.setLearningFolder(parent.id, paused: true)
        #expect(throws: RecallStore.Failure.sourceUnavailable) {
            try recall.createDeck(name: "Hidden", folderID: child.id)
        }
    }

    @Test func identifiedEditsKeepBothHistoriesAndStaleOrLockedWritesFail() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let notes = NoteStore(context: context)
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let books = BookLibrary(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
        ModuleController(settings: settings, context: context).setEnabled(true, for: .recall)
        let recall = RecallStore(context: context, sources: .init(notes: notes, lock: lock, books: books, settings: settings))
        let note = try #require(notes.create(text: "- Biology\n  - Cell <> Unit"))
        var draft = try recall.outline(noteID: note.id)
        let task = TaskID(source: .local, rawValue: UUID().uuidString)
        draft.taskID = task
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try recall.saveOutline(draft) }
        try recall.saveOutline(draft) { $0 == task }
        let day = PlanDay(year: 2028, month: 1, day: 1)
        #expect(try recall.projectedCards([.task(task)], day: day).isEmpty)
        let resolved = try recall.projectedCards([.task(task), .note(note.id)], day: day) { $0 == task }
        #expect(resolved[.task(task)]?.count == 2)
        #expect(resolved[.task(task)] == resolved[.note(note.id)])
        let initial = try recall.library()
        #expect(initial.cards.count == 2)
        let card = try #require(initial.cards.first)
        let event = RecallReview(day: PlanDay(year: 2028, month: 1, day: 1), rating: .good)
        try recall.review(card, event: event)
        #expect(throws: RecallStore.Failure.changed) { try recall.saveOutline(draft) }
        var edited = try recall.outline(noteID: note.id)
        edited.blocks[1].text = "Cell <> Building block"
        try recall.saveOutline(edited)
        let saved = try recall.library()
        #expect(saved.cards.map(\.id) == initial.cards.map(\.id))
        #expect(saved.card(id: card.id)?.reviews == [event])
        #expect(note.text == "- Biology\n  - Cell <> Building block")
        var removal = try recall.outline(noteID: note.id)
        removal.blocks[1].text = "Cell"
        try recall.saveOutline(removal)
        #expect(try recall.library().cards.allSatisfy(\.suspended))
        #expect(try recall.library().card(id: card.id)?.reviews == [event])
        let pending = try recall.outline(noteID: note.id)
        note.isLocked = true
        try context.save()
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try recall.saveOutline(pending) }
        #expect(try recall.library(forWidget: true).cards.isEmpty)
    }
}
