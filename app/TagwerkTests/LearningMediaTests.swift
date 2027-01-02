import Foundation
import SwiftData
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct LearningMediaTests {
    @Test func pdfCropUsesPixelsAndRetainsPageAnchorAcrossSerialization() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 50), format: format).image { canvas in
            UIColor.blue.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 100, height: 50))
        }
        let area = RecallOcclusion.Mask(left: 2_500, top: 0, right: 7_500, bottom: 5_000)
        let crop = try #require(LearningPDF.crop(image, area: area))
        #expect(crop.cgImage?.width == 100)
        #expect(crop.cgImage?.height == 50)
        #expect(LearningPDF.crop(image, area: .init(left: -1, top: 0, right: 20, bottom: 50)) == nil)
        let source = try RecallSource(kind: .book, id: UUID(), page: 47)
        let document = LearningDocument(digest: Data(), deckID: UUID(), lines: [], folded: [], pdfSource: source)
        let data = try JSONEncoder().encode(document)
        #expect(try JSONDecoder().decode(LearningDocument.self, from: data).pdfSource == source)
    }

    private struct Fixture {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let container: ModelContainer
        let store: RecallStore
        let files: NoteAttachmentStore
        let note: NoteRecord
        let record: NoteAttachmentRecord
        let selection: LearningImage
        let deck: UUID
        let items: [LearningMask] = [
            .init(rect: .init(left: 500, top: 100, right: 3_000, bottom: 1_500), front: "Left?", back: "A"),
            .init(rect: .init(left: 4_000, top: 0, right: 10_000, bottom: 10_000), front: "Right?", back: "B")
        ]

        @MainActor init() throws {
            let database = try ModelContainerFactory.make(inMemory: true)
            container = database
            let context = database.mainContext
            let settings = try AppSettings.current(in: context)
            settings.notesModuleEnabled = true
            settings.recallModuleEnabled = true
            let attachments = NoteAttachmentStore(context: context, directory: directory)
            files = attachments
            let notes = NoteStore(context: context, attachments: attachments)
            let sources = RecallSources(notes: notes,
                lock: NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator()),
                books: BookLibrary(folder: directory), settings: settings)
            let recall = RecallStore(context: context, sources: sources)
            store = recall
            let owner = try #require(notes.create(text: "Diagram"))
            note = owner
            let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 40)).image { canvas in
                UIColor.red.setFill()
                canvas.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
            }
            let file = try attachments.addImage(image, to: owner.id)
            record = file
            let foreign = try attachments.addImage(image, to: UUID())
            _ = try attachments.addImage(image, to: owner.id)
            notes.updateText(owner.id, text: "![A](attachment:\(file.id)) ![B](attachment:\(foreign.id))")
            let lookup = RecallSources.Lookup(sources)
            #expect(try lookup.images(in: owner.id).map(\.id) == [file.id])
            selection = try lookup.selectImage(noteID: owner.id, attachmentID: file.id)
            deck = try recall.createDeck(name: "Diagrams")
        }
    }

    @Test func stagedImageAppearsOnlyAfterTheOutlineIsCommitted() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let id = UUID()
        let bytes = try #require(f.files.data(for: f.record.id))
        var draft = try f.store.outline(noteID: f.note.id)
        draft.pendingImages[id] = try #require(LearningImageInput.jpeg(bytes))
        draft.blocks.append(LearningBlock(depth: 0, text: MarkdownText.reference(for: id, name: "Image", isImage: true)))
        #expect(f.files.record(id: id) == nil)
        try f.store.saveOutline(draft)
        let selected = try RecallSources.Lookup(f.store.sources).selectImage(noteID: f.note.id, attachmentID: id)
        #expect(selected.attachmentID == id)
        #expect(LearningImageInput.jpeg(Data([0, 1, 2])) == nil)
    }

    @Test func imageOnlyDocumentCreatesItsOwnDeckOnceWithoutUsingTheFirstDeck() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        let draft = try f.store.outline(noteID: f.note.id)
        try f.store.saveOutline(draft)
        let before = try f.store.library()
        #expect(!before.decks.contains { $0.id == draft.deckID })
        try f.store.saveMasks(f.items, on: f.selection, deckID: nil, hideAll: true)
        let after = try f.store.library()
        #expect(after.decks.count == before.decks.count + 1)
        #expect(after.cards.count == 2)
        #expect(after.cards.allSatisfy { $0.deckID == draft.deckID && $0.source == f.selection.source })
        #expect(after.cards.allSatisfy { $0.deckID != f.deck })
    }

    @Test func reversedDragIsClampedAndScalesWithTheImage() throws {
        let size = CGSize(width: 200, height: 100)
        let rect = try #require(RecallOcclusion.Mask(drawing: CGRect(x: 150, y: 80, width: -180, height: -30), in: size))
        #expect(rect.frame(in: CGSize(width: 400, height: 200)) == CGRect(x: 0, y: 100, width: 300, height: 60))
        #expect(RecallOcclusion.Mask(drawing: CGRect(x: 40, y: 20, width: 0, height: 12), in: size) == nil)
        #expect(!RecallOcclusion.accepts([rect, rect]))
    }

    @Test(arguments: [true, false])
    func siblingsRevealOnlyTheirTargetAndRoundTrip(hideAll: Bool) throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try f.store.saveMasks(f.items, on: f.selection, deckID: f.deck, hideAll: hideAll)
        let first = try #require(try f.store.library().cards.first)
        let other = try f.store.createCard(deckID: f.deck, front: "Separate", back: "C")
        let library = try f.store.library()
        #expect(library.cards.map(\.front) == ["Left?", "Right?", "Separate"])
        #expect(library.cards.map(\.back) == ["A", "B", "C"])
        for (index, card) in library.cards.prefix(2).enumerated() {
            let value = try #require(card.learning?.occlusion)
            #expect(value.targetID == f.items[index].id)
            #expect(value.covered(revealed: false).count == (hideAll ? 2 : 1))
            #expect(value.covered(revealed: true).count == (hideAll ? 1 : 0))
            #expect(!value.covered(revealed: true).contains { $0.id == value.targetID })
        }
        let day = PlanDay(year: 2028, month: 1, day: 1)
        var session = RecallSession()
        session.record(first, event: RecallReview(day: day, rating: .good))
        #expect(session.next(in: library, on: day, deckID: nil)?.id == other)
        for format in RecallExchange.Format.allCases {
            let archive = try f.store.exportArchive(as: format)
            #expect(try RecallExchange.decode(archive, as: format) == library)
        }
        #expect(throws: RecallStore.Failure.sourceUnavailable) {
            try f.store.editCard(first, deckID: f.deck, front: "Detached", back: "A", source: nil)
        }
    }

    enum Change: CaseIterable { case locked, unlinked, deleted, reassigned, duplicate, replaced, missing, disabled, privateAncestor, companion }

    @Test(arguments: Change.allCases)
    func revokedImageCannotBeReadSavedReviewedOrExported(change: Change) throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try f.store.saveMasks(f.items, on: f.selection, deckID: f.deck, hideAll: true)
        let card = try #require(try f.store.library().cards.first)
        let context = f.container.mainContext
        switch change {
        case .locked: f.note.isLocked = true
        case .privateAncestor:
            let parent = NoteFolderRecord(name: "Private", role: .journal)
            let child = NoteFolderRecord(name: "Child", parentID: parent.id)
            context.insert(parent)
            context.insert(child)
            f.note.folderID = child.id
        case .companion: f.record.companionOfID = UUID()
        case .unlinked: f.note.text = "Removed"
        case .deleted: f.note.deletedAt = .now
        case .reassigned: f.record.noteID = UUID()
        case .duplicate:
            context.insert(NoteAttachmentRecord(id: f.record.id, noteID: f.note.id,
                fileName: "duplicate.jpg", typeIdentifier: "public.jpeg", byteCount: f.record.byteCount))
        case .replaced:
            var bytes = try #require(f.files.data(for: f.record.id))
            bytes[bytes.count / 2] ^= 1
            try f.files.replaceData(bytes, for: f.record.id)
        case .missing: try FileManager.default.removeItem(at: f.files.fileURL(for: f.record))
        case .disabled: f.store.sources?.settings.notesModuleEnabled = false
        }
        try context.save()
        #expect(try f.store.library().cards.isEmpty)
        #expect(try f.store.library(forWidget: true).cards.isEmpty)
        #expect(RecallSources.Lookup(f.store.sources).image(f.selection) == nil)
        #expect(throws: RecallStore.Failure.sourceUnavailable) {
            try f.store.saveMasks(f.items, on: f.selection, deckID: f.deck, hideAll: false)
        }
        #expect(throws: RecallStore.Failure.sourceUnavailable) {
            try f.store.review(card, event: .init(day: PlanDay(year: 2028, month: 1, day: 1), rating: .good))
        }
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.store.exportArchive(as: .json) }
        #expect(throws: RecallStore.Failure.sourceUnavailable) { try f.store.exportSides(deckID: f.deck, as: .anki) }
        #expect(try RecallStorage(context).library.cards.count == 2)
    }

    @Test func importRechecksTheAttachmentAfterPreview() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        try f.store.saveMasks(f.items, on: f.selection, deckID: f.deck, hideAll: true)
        let data = try f.store.exportArchive(as: .json)
        let library = try f.store.library()
        let deck = try #require(library.decks.first)
        try f.store.deleteDeck(deck, cards: library.cards)
        let preview = try f.store.previewImport(data, format: .json, name: "Synthetic")
        f.note.isLocked = true
        #expect(throws: RecallStore.Failure.sourceUnavailable) {
            try f.store.confirmImport(data, preview: preview)
        }
        #expect(try RecallStorage(f.container.mainContext).library.cards.isEmpty)
    }

    @Test func invalidMasksAndMissingAlternativesRejectEntireBatch() throws {
        let f = try Fixture()
        defer { try? FileManager.default.removeItem(at: f.directory) }
        var items = f.items
        items[1].rect.right = Int.max
        #expect(throws: RecallLibraryError.invalidLearningData) {
            try f.store.saveMasks(items, on: f.selection, deckID: f.deck, hideAll: true)
        }
        items = f.items
        items[1].back = "  "
        #expect(throws: RecallLibraryError.emptySide) {
            try f.store.saveMasks(items, on: f.selection, deckID: f.deck, hideAll: false)
        }
        #expect(try f.store.library().cards.isEmpty)
    }
}
