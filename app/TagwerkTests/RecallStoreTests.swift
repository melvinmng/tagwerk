import Foundation
import SwiftData
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct RecallStoreTests {
    let day = PlanDay(year: 2028, month: 2, day: 29)

    @Test func mixedVersionsSurviveEditsAndInvalidMetadataCannotReplaceCards() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let store = RecallStore(context: context)
        var legacy = RecallLibrary()
        let deck = try legacy.addDeck(name: "Existing")
        let old = try legacy.addCard(deckID: deck, front: "A", back: "B")
        try store.importArchive(RecallExchange.encode(legacy, as: .json), as: .json)
        let new = try store.createCard(deckID: deck, front: "C", back: "D")
        let initial = try store.library()
        let first = try #require(initial.card(id: old))
        let second = try #require(initial.card(id: new))
        #expect(first.learning == nil)
        #expect(second.learning?.scheduler == .fsrs6)
        try store.review(first, event: .init(day: day, rating: .easy))
        try store.review(second, event: .init(day: day, rating: .good))
        let updated = try #require(try store.library().card(id: new))
        try store.editCard(updated, deckID: deck, front: "Updated", back: "D", source: nil)
        let saved = try RecallStorage(context)
        #expect(saved.archive.version == 2)
        #expect(saved.library.card(id: old)?.schedule?.intervalDays == 1)
        #expect(saved.library.card(id: new)?.fsrsState == updated.fsrsState)
        #expect(saved.library.card(id: new)?.reviews == updated.reviews)
        var damaged = saved.archive
        damaged.version = 1
        #expect(throws: RecallLibraryError.invalidLearningData) { try saved.save(damaged) }
        #expect(try store.library() == saved.library)
    }

    @Test func upgradeAndReopenPreserveTasksDecksAndReviewIdentity() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "library.store")
        try autoreleasepool {
            let schema = Schema(ModelContainerFactory.modelTypes.filter { $0 != RecallDeckRecord.self && $0 != RecallCardRecord.self })
            let config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
            let previous = try ModelContainer(for: schema, configurations: config)
            previous.mainContext.insert(LocalTask(title: "Migration sample"))
            try previous.mainContext.save()
        }
        let event = RecallReview(day: day, rating: .easy)
        let saved = try autoreleasepool {
            let upgraded = try ModelContainerFactory.make(url: url)
            let store = RecallStore(context: upgraded.mainContext)
            #expect(try store.library() == RecallLibrary())
            let deck = try store.createDeck(name: "Planets")
            let id = try store.createCard(deckID: deck, front: "Red planet?", back: "Mars")
            let card = try #require(try store.library().card(id: id))
            try store.review(card, event: event)
            return try store.library()
        }
        let reopened = try ModelContainerFactory.make(url: url)
        let store = RecallStore(context: reopened.mainContext)
        #expect(try reopened.mainContext.fetch(FetchDescriptor<LocalTask>()).map(\.title) == ["Migration sample"])
        #expect(try store.library() == saved)
        let reviewed = try #require(saved.cards.first)
        #expect(throws: RecallLibraryError.duplicateReview(event.id)) { try store.review(reviewed, event: event) }
    }

    @Test func editsMovesDueSelectionDoubleTapAndCascadeUseCurrentValues() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = RecallStore(context: container.mainContext)
        let first = try store.createDeck(name: "Words")
        let second = try store.createDeck(name: "Words")
        let deck = try #require(try store.library().decks.first)
        try store.renameDeck(deck, name: "Revised")
        #expect(throws: RecallStore.Failure.changed) { try store.renameDeck(deck, name: "Stale") }
        let id = try store.createCard(deckID: first, front: "One", back: "1")
        let otherID = try store.createCard(deckID: second, front: "Two", back: "2")
        let card = try #require(try store.dueCards(on: day, deckID: first).first)
        let event = RecallReview(day: day, rating: .easy)
        let schedule = try store.review(card, event: event)
        let revision = store.revision
        #expect(throws: RecallStore.Failure.changed) { try store.review(card, event: RecallReview(day: day, rating: .hard)) }
        let other = try #require(try store.library().card(id: otherID))
        #expect(throws: RecallLibraryError.duplicateReview(event.id)) { try store.review(other, event: event) }
        #expect(throws: RecallLibraryError.emptySide) {
            try store.editCard(other, deckID: first, front: " ", back: "2", source: nil)
        }
        #expect(store.revision == revision)
        #expect(try store.dueCards(on: day) == [other])
        let updated = try #require(try store.library().card(id: id))
        try store.editCard(updated, deckID: second, front: "First", back: "1", source: nil)
        let moved = try #require(try store.library().card(id: id))
        #expect(moved.schedule == schedule && moved.reviews == [event])
        #expect(try store.dueCards(on: schedule.dueDay, deckID: second) == [moved, other])
        #expect(throws: RecallStore.Failure.changed) { try store.deleteCard(updated) }
        let target = try #require(try store.library().decks.last)
        #expect(throws: RecallStore.Failure.changed) { try store.deleteDeck(target, cards: [other]) }
        try store.deleteCard(other)
        try store.deleteDeck(target, cards: [moved])
        #expect(try store.library().decks.map(\.id) == [first])
        #expect(try store.library().cards.isEmpty)
    }

    @Test(arguments: RecallExchange.Format.allCases)
    func exchangeAppendsInOrderAndRejectsDuplicateOrDamagedInput(format: RecallExchange.Format) throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = RecallStore(context: container.mainContext)
        var incoming = RecallLibrary()
        let deck = try incoming.addDeck(name: "Synthetic")
        try incoming.addDeck(name: "Empty")
        let id = try incoming.addCard(deckID: deck, front: "A, B\nC", back: "D")
        try incoming.review(cardID: id, event: RecallReview(day: day, rating: .hard))
        let data = try RecallExchange.encode(incoming, as: format)
        try store.importArchive(data, as: format)
        #expect(try RecallExchange.decode(store.exportArchive(as: format), as: format) == incoming)
        #expect(throws: RecallLibraryError.duplicateDeck(deck)) { try store.importArchive(data, as: format) }
        #expect(throws: (any Error).self) { try store.importArchive(Data([0xff]), as: format) }
        #expect(try store.library() == incoming)
        let plain = try store.importSides(Data("North >> N\n".utf8), as: .remNote, deckName: "Compass")
        #expect(try store.exportSides(deckID: plain, as: .anki) == Data("North\tN\n".utf8))
        #expect(try store.library().decks.map(\.id) == incoming.decks.map(\.id) + [plain])
    }

    @Test func importedUnresolvedReferenceSurvivesWithoutExposingOrDroppingContent() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = RecallStore(context: container.mainContext)
        var incoming = RecallLibrary()
        let deck = try incoming.addDeck(name: "Sources")
        let source = try RecallSource(kind: .book, id: UUID(), page: 4)
        try incoming.addCard(deckID: deck, front: "Unavailable", back: "Hidden", source: source)
        let visible = try incoming.addCard(deckID: deck, front: "Accessible", back: "Local")
        try store.importArchive(RecallExchange.encode(incoming, as: .json), as: .json)
        #expect(try store.library().cards.map(\.id) == [visible])
        #expect(try store.dueCards(on: day).map(\.id) == [visible])
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.exportArchive(as: .markdown) }
        let current = try store.library()
        let displayed = try #require(current.decks.first)
        #expect(throws: RecallStore.Failure.changed) { try store.deleteDeck(displayed, cards: current.cards) }
        #expect(try RecallStorage(container.mainContext).library == incoming)
    }

    enum NoteSourceIssue: CaseIterable {
        case duplicateNote, unknownKind, missingLeaf, missingAncestor, duplicateAncestor, cycle, unknownRole, privateAncestor
    }

    @Test(arguments: NoteSourceIssue.allCases)
    func invalidNoteIdentityOrAncestryBlocksLookupStudyAndEveryPlaintextExport(issue: NoteSourceIssue) throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let notes = NoteStore(context: context)
        let settings = try AppSettings.current(in: context)
        settings.noteLockEnabled = true
        settings.noteLockPrivateFolders = true
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        settings.recallModuleEnabled = true
        settings.notesModuleEnabled = true
        let sources = RecallSources(notes: notes, lock: lock, books: BookLibrary(folder: folder), settings: settings)
        let store = RecallStore(context: context, sources: sources)
        let parent = NoteFolderRecord(name: "Parent")
        let leaf = NoteFolderRecord(name: "Leaf", parentID: parent.id)
        let note = NoteRecord(text: "Original")
        note.folderID = leaf.id
        context.insert(parent)
        context.insert(leaf)
        context.insert(note)
        try context.save()
        let source = try RecallSource(kind: .note, id: note.id)
        let deck = try store.createDeck(name: "Synthetic")
        let id = try store.createCard(deckID: deck, front: "Question", back: "Answer", source: source)
        let card = try #require(try store.library().card(id: id))
        #expect(try store.target(for: source) == .note(note.id))
        #expect(try !store.exportArchive(as: .json).isEmpty)

        // Change the underlying records after a successful read, bypassing the NoteStore cache.
        switch issue {
        case .duplicateNote:
            let duplicate = NoteRecord(text: "Other")
            duplicate.id = note.id
            context.insert(duplicate)
        case .unknownKind: note.kindRaw = "unrecognized"
        case .missingLeaf: note.folderID = UUID()
        case .missingAncestor: parent.parentID = UUID()
        case .duplicateAncestor:
            let duplicate = NoteFolderRecord(name: "Other")
            duplicate.id = parent.id
            context.insert(duplicate)
        case .cycle: parent.parentID = leaf.id
        case .unknownRole: parent.roleRaw = "unrecognized"
        case .privateAncestor: parent.roleRaw = NoteFolderRole.journal.rawValue
        }
        try context.save()
        #expect(try store.target(for: source) == nil)
        #expect(try store.library().card(id: id) == nil)
        #expect(try store.dueCards(on: day).isEmpty)
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.review(card, event: RecallReview(day: day, rating: .easy)) }
        for format in RecallExchange.Format.allCases {
            #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.exportArchive(as: format) }
        }
        for format in RecallStudyText.allCases {
            #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.exportSides(deckID: deck, as: format) }
        }
        #expect(try RecallStorage(context).library.card(id: id) == card)
    }

    @Test func noteSessionTrashPrivateFoldersAndBookIdentityAreCheckedAtUse() async throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let books = BookLibrary(folder: folder)
        let notes = NoteStore(context: context)
        let settings = try AppSettings.current(in: context)
        settings.noteLockEnabled = true
        settings.noteLockPrivateFolders = true
        let lock = NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator())
        let store = RecallStore(context: context, sources: RecallSources(notes: notes, lock: lock, books: books, settings: settings))
        let modules = ModuleController(settings: settings, context: context)
        #expect(!modules.isEnabled(.recall))
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.library() }
        modules.setEnabled(true, for: .recall)
        let note = try #require(notes.create(text: "Unrelated note content"))
        let proposal = try #require(RecallNoteProposal.make(noteID: note.id, notes: notes, recall: store))
        #expect(proposal.isCurrent(notes: notes, recall: store))
        notes.updateText(note.id, text: "Revised")
        #expect(!proposal.isCurrent(notes: notes, recall: store))
        notes.updateText(note.id, text: "Unrelated note content")
        let source = try RecallSource(kind: .note, id: note.id)
        let deck = try store.createDeck(name: "Synthetic")
        let id = try store.createCard(deckID: deck, front: "Front", back: "Back", source: source)
        let card = try #require(try store.library().card(id: id))
        #expect(try store.exportArchive(as: .json).range(of: Data(note.text.utf8)) == nil)
        modules.setEnabled(false, for: .notes)
        #expect(!proposal.isCurrent(notes: notes, recall: store))
        #expect(try store.target(for: source) == nil)
        #expect(try store.library().cards.isEmpty)
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.exportSides(deckID: deck, as: .anki) }
        modules.setEnabled(true, for: .notes)
        modules.setEnabled(false, for: .recall)
        #expect(!proposal.isCurrent(notes: notes, recall: store))
        #expect(modules.hasData(for: .recall))
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.exportArchive(as: .json) }
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.deleteCard(card) }
        modules.setEnabled(true, for: .recall)
        #expect(try store.library().card(id: id) == card)
        notes.setLocked([note.id], true)
        #expect(try store.target(for: source) == nil)
        #expect(try store.dueCards(on: day).isEmpty)
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.review(card, event: RecallReview(day: day, rating: .easy)) }
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.exportSides(deckID: deck, as: .anki) }
        #expect(await lock.unlock(reason: "Test"))
        #expect(try store.target(for: source) == .note(note.id))
        #expect(try store.library().cards == [card])
        #expect(try store.library(forWidget: true).cards.isEmpty)
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.exportArchive(as: .csv) }
        #expect(!store.canDetach(source))
        #expect(!proposal.isCurrent(notes: notes, recall: store))
        #expect(RecallNoteProposal.make(noteID: note.id, notes: notes, recall: store) == nil)
        let sensitive = try #require(notes.create(text: "Password: sample"))
        #expect(RecallNoteProposal.make(noteID: sensitive.id, notes: notes, recall: store) == nil)
        let privateNote = try #require(notes.create(text: "Private", kind: .dream))
        #expect(RecallNoteProposal.make(noteID: privateNote.id, notes: notes, recall: store) == nil)
        #expect(throws: RecallStore.Failure.sourceUnavailable) {
            try store.editCard(card, deckID: deck, front: card.front, back: card.back, source: nil)
        }
        lock.lockNow()
        let journal = try #require(notes.create(text: "Private", kind: .journal, dayKey: "2028-02-29"))
        #expect(try store.target(for: RecallSource(kind: .note, id: journal.id)) == nil)
        notes.setLocked([note.id], false)
        notes.trash(note.id)
        #expect(try store.target(for: source) == nil)
        let file = books.temporary()
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        try renderer.writePDF(to: file) { pdf in
            for _ in 1...8 { pdf.beginPage() }
        }
        let book = ReadingBook(id: try BookPDF.digest(file), title: "Test", pages: 8, last: 8,
                               chapters: [.init(title: "Start", start: 1)], position: .init(read: 0, next: day))
        try books.install(book, copy: file)
        let link = try book.recallSource(page: 8)
        #expect(try store.target(for: link) == nil)
        let excerpt = BookExcerpt(book: book, pages: 8...8)
        #expect(excerpt.cardSource(books: books, recall: store) == nil)
        modules.setEnabled(true, for: .books)
        #expect(excerpt.cardSource(books: books, recall: store) == link)
        let wrongPage = BookExcerpt(book: book, pages: 9...9)
        #expect(wrongPage.cardSource(books: books, recall: store) == nil)
        modules.setEnabled(false, for: .recall)
        #expect(excerpt.cardSource(books: books, recall: store) == nil)
        modules.setEnabled(true, for: .recall)
        try books.saveUpdate(book) { $0.title = "Renamed" }
        #expect(excerpt.cardSource(books: books, recall: store) == nil)
        #expect(try store.target(for: link) == .book(id: book.id, page: 8))
        try store.createCard(deckID: deck, front: "Test", back: "Example", source: link)
        #expect(try store.library().cards.map(\.source) == [link])
        #expect(try store.library(forWidget: true).cards.map(\.source) == [link])
        #expect(throws: RecallLibraryError.invalidPage) { try book.recallSource(page: 9) }
        #expect(try store.target(for: RecallSource(kind: .book, id: book.recallID, page: 9)) == nil)
        modules.setEnabled(false, for: .books)
        #expect(try store.dueCards(on: day).isEmpty)
        #expect(try store.library(forWidget: true).cards.isEmpty)
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try store.exportArchive(as: .csv) }
        modules.setEnabled(true, for: .books)
        try FileManager.default.removeItem(at: books.file(book.id))
        #expect(try store.target(for: link) == nil)
        #expect(try store.dueCards(on: day).isEmpty)
    }

    @Test(arguments: RecallFileFormat.allCases)
    func previewRejectsDriftAndImportNeverReplacesExistingData(format: RecallFileFormat) throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let store = RecallStore(context: container.mainContext)
        let deck = try store.createDeck(name: "Original")
        try store.createCard(deckID: deck, front: "Red", back: "Mars")
        let data = try store.transferData(format: format, deckID: deck)
        let other = try ModelContainerFactory.make(inMemory: true)
        let destination = RecallStore(context: other.mainContext)
        let preview = try destination.previewImport(data, format: format, name: "Copy")
        #expect(preview.count == 1)
        #expect(preview.sample == "Red → Mars")
        #expect(try destination.library().decks.isEmpty)
        #expect(throws: RecallStore.Failure.changed) {
            try destination.confirmImport(data + Data([10]), preview: preview)
        }
        try destination.confirmImport(data, preview: preview)
        if format.archive != nil {
            #expect(throws: RecallLibraryError.duplicateDeck(deck)) {
                try destination.previewImport(data, format: format, name: "Copy")
            }
            #expect(throws: RecallLibraryError.duplicateDeck(deck)) {
                try destination.confirmImport(data, preview: preview)
            }
        }
        #expect(try destination.library().cards.map(\.front) == ["Red"])
    }
}
