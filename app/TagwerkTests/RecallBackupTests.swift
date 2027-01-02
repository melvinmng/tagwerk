import Foundation
import SwiftData
import TagwerkCore
import Testing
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
