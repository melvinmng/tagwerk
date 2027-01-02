import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct LearningOutlineStoreTests {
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
        let draft = try recall.outline(noteID: note.id)
        try recall.saveOutline(draft)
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
