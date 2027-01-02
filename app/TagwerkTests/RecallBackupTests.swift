import Foundation
import SwiftData
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct RecallBackupTests {
    private let material = BackupCrypto.KeyMaterial(key: Data(repeating: 5, count: 32),
                                                     salt: Data(repeating: 7, count: 16), iterations: 1_000)
    private let day = PlanDay(year: 2028, month: 2, day: 29)
    private let container: ModelContainer
    private let store: RecallStore
    private let service: BackupService

    init() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        self.container = container
        let context = container.mainContext
        let store = RecallStore(context: context)
        self.store = store
        service = BackupService(context: context, settings: try AppSettings.current(in: context),
                                keyStore: .inMemory(), afterRestore: { store.noteExternalChange() })
    }

    private func populate() throws -> RecallLibrary {
        let deck = try store.createDeck(name: "Private collection")
        let id = try store.createCard(deckID: deck, front: "Synthetic front", back: "Synthetic back")
        let card = try #require(try store.library().card(id: id))
        try store.review(card, event: RecallReview(day: day, rating: .again))
        try store.createDeck(name: "Empty")
        return try store.library()
    }

    @Test func encryptedLearningBackupRestoresMasksBindingsAndReviewsAfterReopeningDiskStore() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.notesModuleEnabled = true
        settings.recallModuleEnabled = true
        let files = NoteAttachmentStore(context: context, directory: root.appending(path: "source"))
        let notes = NoteStore(context: context, attachments: files)
        let sources = RecallSources(notes: notes,
            lock: NoteLock(settings: settings, authenticator: FakeDeviceOwnerAuthenticator()),
            books: BookLibrary(folder: root.appending(path: "books")), settings: settings)
        let recall = RecallStore(context: context, sources: sources)
        let folder = try notes.createFolder(name: "Science")
        try notes.setLearningFolder(folder.id, paused: false)
        let note = notes.createBlank(folderID: folder.id)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { canvas in
            UIColor.blue.setFill()
            canvas.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        let file = try files.addImage(image, to: note.id)
        let ref = MarkdownText.reference(for: file.id, name: "Color", isImage: true)
        notes.updateText(note.id, text: "Planet == Mars\nSky {{blue}}\n" + ref)
        try recall.saveOutline(recall.outline(noteID: note.id))
        let selection = try RecallSources.Lookup(sources).selectImage(noteID: note.id, attachmentID: file.id)
        let mask = LearningMask(rect: .init(left: 500, top: 500, right: 3_000, bottom: 3_000),
                                front: "Color?", back: "Blue")
        try recall.saveMasks([mask], on: selection, deckID: nil, hideAll: true)
        let card = try #require(try recall.library().cards.first)
        try recall.review(card, event: .init(day: day, rating: .good))
        let expected = try recall.library()
        #expect(expected.cards.count == 3)
        let writer = BackupService(context: context, settings: settings, attachments: files, keyStore: .inMemory())
        try writer.enableEncryption(with: material)
        let data = try writer.makeBackupFile().data
        #expect(BackupCrypto.isEncrypted(data))

        let url = root.appending(path: "restored.store")
        let destination = root.appending(path: "images")
        do {
            let disk = try ModelContainerFactory.make(url: url)
            let target = disk.mainContext
            let reader = BackupService(context: target, settings: try AppSettings.current(in: target),
                attachments: NoteAttachmentStore(context: target, directory: destination), keyStore: .inMemory())
            try reader.enableEncryption(with: material)
            let inspection = try reader.inspectFile(data)
            var damaged = inspection
            let index = try #require(damaged.entities.notes.firstIndex { $0.id == note.id })
            damaged.entities.notes[index].learningData = Data([0])
            #expect(throws: BackupService.BackupError.damaged) { try reader.restore(damaged) }
            #expect(try target.fetch(FetchDescriptor<NoteRecord>()).isEmpty)
            try reader.restore(inspection)
        }
        let disk = try ModelContainerFactory.make(url: url)
        let restored = disk.mainContext
        let savedNote = try #require(try restored.fetch(FetchDescriptor<NoteRecord>()).first { $0.id == note.id })
        let savedFolder = try #require(try restored.fetch(FetchDescriptor<NoteFolderRecord>()).first { $0.id == folder.id })
        #expect(savedNote.learningData == note.learningData)
        #expect(savedFolder.learningData == folder.learningData)
        #expect(try RecallStorage(restored).library == expected)
        let images = NoteAttachmentStore(context: restored, directory: destination)
        let restoredBytes = try #require(images.data(for: file.id))
        #expect(restoredBytes == files.data(for: file.id))
    }

    @Test func onlyEncryptedBackupsIncludeCardsAndMissingFieldsPreserveThem() throws {
        let expected = try populate()
        let counts = service.currentCounts()
        #expect(counts.decks == 2 && counts.cards == 1)
        for plain in [try service.makeBackupFile().data, try service.makeSafetyCopyData()] {
            #expect(plain.range(of: Data("Private collection".utf8)) == nil)
            let inspection = try service.inspectFile(plain)
            #expect(inspection.entities.recall == nil)
            let rows = RestoreComparison.rows(device: counts, inspection: inspection)
            #expect(rows.contains { $0.title == "Lernstapel" && $0.file == nil && $0.device == 2 })
            #expect(rows.contains { $0.title == "Lernkarten" && $0.file == nil && $0.device == 1 })
            try service.restore(inspection)
            #expect(try store.library() == expected)
        }
        try service.enableEncryption(with: material)
        let legacy = try BackupCrypto.encrypt(service.makeBackupData(), with: material)
        try service.restore(service.inspectFile(legacy))
        #expect(try store.library() == expected)
        let encrypted = try service.makeBackupFile(includePrivate: false).data
        #expect(BackupCrypto.isEncrypted(encrypted))
        let inspection = try service.inspectFile(encrypted)
        #expect(inspection.counts.decks == 2 && inspection.counts.cards == 1)
        #expect(try service.inspectFile(service.makeSafetyCopyData()).entities.recall?.library() == expected)
        let card = try #require(expected.cards.first)
        try store.deleteCard(card)
        let rows = RestoreComparison.rows(device: service.currentCounts(), inspection: inspection)
        #expect(rows.contains { $0.title == "Lernkarten" && $0.device == 0 && $0.file == 1 })
        let before = store.revision
        try service.restore(inspection)
        #expect(store.revision != before)
        try service.restore(inspection)
        #expect(try store.library() == expected)
        let event = try #require(card.reviews.first)
        #expect(throws: RecallLibraryError.duplicateReview(event.id)) { try store.review(card, event: event) }
    }

    @Test func explicitEmptyCollectionClearsAndLateFailureRestoresEvenWithoutEncryptedSafetyCopy() throws {
        try service.enableEncryption(with: material)
        var empty = try service.inspectFile(service.makeBackupFile().data)
        let expected = try populate()
        #expect(RestoreComparison.rows(device: service.currentCounts(), inspection: empty)
            .contains { $0.title == "Lernstapel" && $0.hasFewerEntriesInBackup })
        try service.disableEncryption()
        let context = container.mainContext
        let failing = BackupService(context: context, settings: try AppSettings.current(in: context), keyStore: .inMemory(),
                                    wakePlansRestorer: { _ in throw CocoaError(.fileWriteUnknown) })
        empty.entities.wakePlans = [WakePlan(time: 420, date: Date(timeIntervalSince1970: 1_800_000_000))]
        let safety = try failing.makeSafetyCopyData()
        #expect(try failing.inspectFile(safety).entities.recall == nil)
        #expect(throws: BackupService.BackupError.wakePlansRestoreFailed) {
            try failing.restore(empty, recoveringFrom: safety)
        }
        #expect(try store.library() == expected)
        try service.restore(empty)
        #expect(try store.library() == RecallLibrary())
    }

    @Test func injectedPlaintextInvalidGraphAndFutureVersionsFailBeforeReplacement() throws {
        let expected = try populate()
        try service.enableEncryption(with: material)
        let file = try service.makeBackupFile().data
        let plain = try BackupCrypto.decrypt(file, key: material.key)
        #expect(throws: BackupService.BackupError.damaged) { try service.inspect(plain) }
        var envelope = try JSONDecoder().decode(BackupService.Envelope.self, from: plain)
        var archive = try #require(envelope.entities.recall)
        archive.version = 3
        envelope.entities.recall = archive
        let newer = try BackupCrypto.encrypt(JSONEncoder().encode(envelope), with: material)
        #expect(throws: BackupService.BackupError.newerVersion(3)) { try service.inspectFile(newer) }
        archive.version = 2
        archive.decks = []
        envelope.entities.recall = archive
        let broken = try BackupCrypto.encrypt(JSONEncoder().encode(envelope), with: material)
        #expect(throws: BackupService.BackupError.damaged) { try service.inspectFile(broken) }
        var inspection = try service.inspectFile(file)
        inspection.entities.recall = archive
        #expect(throws: BackupService.BackupError.damaged) { try service.restore(inspection) }
        #expect(try store.library() == expected)
        let row = try #require(try container.mainContext.fetch(FetchDescriptor<RecallCardRecord>()).first)
        row.content = Data([0xff])
        #expect(throws: BackupService.BackupError.writeFailed) { try service.makeBackupFile() }
        #expect(throws: BackupService.BackupError.writeFailed) { try service.makeSafetyCopyData() }
    }
}
