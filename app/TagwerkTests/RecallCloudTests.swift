import Foundation
import SwiftData
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct RecallCloudTests {
    private let day = PlanDay(year: 2028, month: 2, day: 29)

    @Test func independentVotesMergeAndConcurrentVotesRequireAFreshRedactedChoice() async throws {
        let db = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(db)
        let second = try CloudSyncTests.Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let a = RecallStore(context: first.context)
        let b = RecallStore(context: second.context)
        let deck = try a.createDeck(name: "Private deck")
        let one = try a.createCard(deckID: deck, front: "Secret question", back: "Secret answer")
        let two = try a.createCard(deckID: deck, front: "Second", back: "Answer")
        await first.sync.sync()
        let snapshot = try #require(db.snapshot)
        #expect(snapshot.version == 7)
        #expect(snapshot.rows["RecallDeckRecord/" + deck.uuidString] != nil)
        #expect(snapshot.rows["RecallCardRecord/" + one.uuidString] != nil)
        await second.sync.sync()
        let initial = try a.library()
        #expect(try b.library() == initial)
        let card = try #require(initial.card(id: one))
        let other = try #require(initial.card(id: two))
        let event = RecallReview(day: day, rating: .easy)
        try a.review(card, event: event)
        try b.review(other, event: RecallReview(day: day, rating: .hard))
        await first.sync.sync()
        await second.sync.sync()
        await first.sync.sync()
        #expect(first.sync.failure == nil && second.sync.failure == nil)
        #expect(try a.library() == b.library())
        #expect(try a.library().cards.map(\.reviews.count) == [1, 1])
        let updated = try #require(try b.library().card(id: one))
        #expect(throws: RecallLibraryError.duplicateReview(event.id)) { try b.review(updated, event: event) }
        try a.review(updated, event: RecallReview(day: day, rating: .hard))
        try b.review(updated, event: RecallReview(day: day, rating: .again))
        await first.sync.sync()
        await second.sync.sync()
        #expect(second.sync.failure == nil && second.sync.review == nil)
        await first.sync.sync()
        let current = try #require(try b.library().card(id: one))
        #expect(current.reviews.count == 3)
        #expect(current.reviews.first == event)
        #expect(try a.library() == b.library())
        try a.editCard(current, deckID: deck, front: "Remote", back: "Hidden", source: nil)
        try b.editCard(current, deckID: deck, front: "Different secret", back: "Hidden", source: nil)
        let local = try #require(try b.library().card(id: one))
        try b.review(local, event: .init(day: day, rating: .good))
        await first.sync.sync()
        await second.sync.sync()
        let conflict = try #require(second.sync.review)
        #expect(conflict.items.map(\.title) == ["Lernkarten"])
        let latest = try #require(try b.library().card(id: one))
        try b.editCard(latest, deckID: deck, front: "Newer", back: "Hidden", source: nil)
        let writes = db.writes
        await second.sync.sync(resolution: CloudResolution(review: conflict, choice: .remote))
        #expect(second.sync.failure == .conflict && db.writes == writes)
        let fresh = try #require(second.sync.review)
        #expect(!conflict.matches(fresh))
        await second.sync.sync(resolution: CloudResolution(review: fresh, choice: .remote))
        #expect(second.sync.failure == nil)
        await first.sync.sync()
        #expect(try a.library() == b.library())
        #expect(try a.library().card(id: one)?.reviews.count == 4)
        #expect(try a.library().card(id: one)?.front == "Remote")
    }

    @Test(arguments: [true, false])
    func deletionVersusInsertionKeepsTheWholeChosenDeck(keep: Bool) async throws {
        let db = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(db)
        let second = try CloudSyncTests.Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let a = RecallStore(context: first.context)
        let b = RecallStore(context: second.context)
        let id = try a.createDeck(name: "Private title")
        try a.createCard(deckID: id, front: "One", back: "1")
        await first.sync.sync()
        await second.sync.sync()
        let library = try a.library()
        try a.deleteDeck(try #require(library.decks.first), cards: library.cards)
        try b.createCard(deckID: id, front: "Two", back: "2")
        let expected = try b.library()
        await first.sync.sync()
        await second.sync.sync()
        let review = try #require(second.sync.review)
        #expect(review.items.count == 3)
        #expect(review.items.allSatisfy { $0.title == "Lernstapel" || $0.title == "Lernkarten" })
        await second.sync.sync(resolution: CloudResolution(review: review, choice: keep ? .local : .remote))
        await first.sync.sync()
        #expect(first.sync.failure == nil && second.sync.failure == nil)
        #expect(try a.library() == b.library())
        #expect(try a.library() == (keep ? expected : RecallLibrary()))
        #expect(db.snapshot?.version == 7)
    }

    @Test func savedVoteInvalidatesTheCloudCacheBeforeAnImmediateSync() async throws {
        let db = CloudSyncTests.Database()
        let device = try CloudSyncTests.Device(db)
        defer { device.cleanUp() }
        device.sync.observe(device.context)
        let store = RecallStore(context: device.context)
        let deck = try store.createDeck(name: "Synthetic")
        try store.createCard(deckID: deck, front: "Question", back: "Answer")
        await device.sync.sync()
        let card = try #require(try store.library().cards.first)
        let before = device.store.tableFetchCount
        try store.review(card, event: RecallReview(day: day, rating: .again))
        #expect(device.store.hasPendingLocalChanges)
        await device.sync.sync()
        #expect(device.store.tableFetchCount > before)
        let snapshot = try #require(db.snapshot)
        #expect(try RecallCloud.library(in: snapshot.rows) == store.library())
        device.sync.setEnabled(false)
    }

    @Test func conflictingReviewOwnersRequireOneChoiceAcrossCards() async throws {
        let db = CloudSyncTests.Database()
        let first = try CloudSyncTests.Device(db)
        let second = try CloudSyncTests.Device(db)
        defer { first.cleanUp(); second.cleanUp() }
        let a = RecallStore(context: first.context)
        let b = RecallStore(context: second.context)
        let id = try a.createDeck(name: "Shared")
        try a.createCard(deckID: id, front: "One", back: "1")
        try a.createCard(deckID: id, front: "Two", back: "2")
        await first.sync.sync()
        await second.sync.sync()
        let cards = try a.library().cards
        let event = RecallReview(day: day, rating: .hard)
        try a.review(try #require(cards.first), event: event)
        try b.review(try #require(cards.last), event: event)
        await first.sync.sync()
        await second.sync.sync()
        let review = try #require(second.sync.review)
        #expect(review.items.count == 2)
        await second.sync.sync(resolution: CloudResolution(review: review, choice: .local))
        await first.sync.sync()
        #expect(try a.library().cards.map(\.reviews.count) == [0, 1])
        #expect(try a.library() == b.library())
    }

    @Test(arguments: ["RecallDeckRecord", "RecallCardRecord"], [true, false])
    func bareKeysAbortBeforeUploadAndCheckpoint(key: String, hasBaseline: Bool) async throws {
        let db = CloudSyncTests.Database()
        let source = try CloudSyncTests.Device(db)
        let target = try CloudSyncTests.Device(db)
        defer { source.cleanUp(); target.cleanUp() }
        let writer = RecallStore(context: source.context)
        let deck = try writer.createDeck(name: "Remote")
        let card = try writer.createCard(deckID: deck, front: "One", back: "1")
        await source.sync.sync()
        if hasBaseline { await target.sync.sync() }
        let reader = RecallStore(context: target.context)
        try reader.createDeck(name: "Pending local change")
        let expected = try reader.library()
        let checkpoint = target.directory.appending(path: "checkpoint")
        let previous = hasBaseline ? try Data(contentsOf: checkpoint) : nil
        let lastSync = target.sync.lastSync
        let writes = db.writes
        var malformed = try #require(db.snapshot)
        let id = key == "RecallDeckRecord" ? deck : card
        let value = try #require(malformed.rows[key + "/" + id.uuidString])
        malformed.rows[key] = value
        db.snapshot = malformed
        #expect(throws: CloudFailure.invalidData) { try RecallCloud.library(in: malformed.rows) }
        await target.sync.sync()
        #expect(target.sync.failure == .invalidData && target.sync.review == nil)
        #expect(db.writes == writes && db.snapshot == malformed)
        #expect(target.sync.lastSync == lastSync)
        if let previous {
            #expect(try Data(contentsOf: checkpoint) == previous)
        } else {
            #expect(!FileManager.default.fileExists(atPath: checkpoint.path))
        }
        #expect(try reader.library() == expected)
    }

    @Test func malformedAndNewerRowsCannotBeAppliedOrPublished() async throws {
        let db = CloudSyncTests.Database()
        let device = try CloudSyncTests.Device(db)
        defer { device.cleanUp() }
        let store = RecallStore(context: device.context)
        let deck = try store.createDeck(name: "Local")
        try store.createCard(deckID: deck, front: "Front", back: "Back")
        let expected = try store.library()
        await device.sync.sync()
        let initial = try #require(db.snapshot)
        let writes = db.writes
        let key = "RecallDeckRecord/" + deck.uuidString
        device.settings.bufferMinutes = 23
        db.snapshot?.rows[key] = nil
        await device.sync.sync()
        #expect(device.sync.failure == .invalidData && db.writes == writes)
        db.snapshot = initial
        let data = try #require(initial.rows[key])
        var record = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        record["version"] = 3
        db.snapshot?.rows[key] = try JSONSerialization.data(withJSONObject: record)
        await device.sync.sync()
        #expect(device.sync.failure == .newerVersion && db.writes == writes)
        #expect(try store.library() == expected)
    }
}

extension RecallCloudTests {
    @Test(arguments: [true, false], [true, false])
    func removedSourceRequiresAChoiceWithoutDiscardingTheVote(removeFolder: Bool, manual: Bool) throws {
        let root = NoteFolderRecord(name: "Semester")
        let child = NoteFolderRecord(name: "Class", parentID: root.id)
        let note = NoteRecord(text: "Private subject")
        note.folderID = child.id
        let deck = RecallDeckBackup(id: UUID(), position: 0, name: "Course", folderID: manual ? child.id : nil)
        let source = manual ? nil : try RecallSource(kind: .note, id: note.id)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let card = UUID()
        func encoded(_ votes: [RecallReview]) throws -> Data {
            try encoder.encode(RecallCardBackup(id: card, position: 0, deckID: deck.id, front: "A", back: "B",
                                                source: source, reviews: votes))
        }
        let rootKey = "NoteFolderRecord/" + root.id.uuidString
        let childKey = "NoteFolderRecord/" + child.id.uuidString
        let noteKey = "NoteRecord/" + note.id.uuidString
        let cardKey = "RecallCardRecord/" + card.uuidString
        let original: CloudRows = [
            rootKey: try encoder.encode(NoteFolderBackup(root)),
            childKey: try encoder.encode(NoteFolderBackup(child)),
            noteKey: try encoder.encode(NoteBackup(note)),
            "RecallDeckRecord/" + deck.id.uuidString: try encoder.encode(deck),
            cardKey: try encoded([])
        ]
        let baseline = original.mapValues(CloudSnapshot.digest)
        var deleted = original
        if removeFolder {
            deleted[rootKey] = nil
            deleted[childKey] = nil
            note.deletedAt = .now
            deleted[noteKey] = try encoder.encode(NoteBackup(note))
        } else {
            deleted[noteKey] = nil
        }
        #expect(try RecallCloud.linkedConflicts(local: original, remote: deleted, baseline: baseline).isEmpty)
        var voted = original
        let vote = RecallReview(day: day, rating: .easy)
        voted[cardKey] = try encoded([vote])
        let keys = try RecallCloud.linkedConflicts(local: voted, remote: deleted, baseline: baseline)
        #expect(try RecallCloud.linkedConflicts(local: deleted, remote: voted, baseline: baseline) == keys)
        #expect(try RecallCloud.linkedConflicts(local: voted, remote: deleted, baseline: nil).isEmpty)
        if manual && !removeFolder {
            #expect(keys.isEmpty)
            return
        }
        #expect(keys == (removeFolder ? Set([rootKey, childKey, noteKey]) : Set([noteKey])))
        guard case .needsReview(let review) = CloudMerge.merge(local: voted, remote: deleted, baseline: baseline,
                                                               defaults: [:], linkedConflicts: keys)
        else { Issue.record("Missing conflict"); return }
        #expect(review.items.allSatisfy { !$0.title.contains("Private subject") })
        for choice in [CloudChoice.local, .remote] {
            let resolution = CloudResolution(review: review, choice: choice)
            guard case .merged(let merged) = CloudMerge.merge(local: voted, remote: deleted, baseline: baseline,
                defaults: [:], resolution: resolution, linkedConflicts: keys) else { Issue.record("Unresolved"); return }
            let expected = choice == .local ? voted : deleted
            #expect(keys.allSatisfy { merged[$0] == expected[$0] })
            #expect(try RecallCloud.library(in: merged).card(id: card)?.reviews == [vote])
        }
    }

    @Test func unionKeepsLegacyOrderAndRejectsConflictingEventIdentity() throws {
        let start = RecallReview(day: day, rating: .again)
        let end = RecallReview(day: day, rating: .hard)
        let a = RecallReview(day: day, rating: .easy, reviewedAtMilliseconds: 300)
        let b = RecallReview(day: day, rating: .good, reviewedAtMilliseconds: 200)
        #expect(try RecallCloud.union([start, a, end], [start, b, end]) == [start, b, a, end])
        #expect(try RecallCloud.union([start, b, end], [start, a, end]) == [start, b, a, end])
        #expect(throws: CloudFailure.invalidData) { try RecallCloud.union([start, end], [end, start]) }
        let corrupt = RecallReview(id: start.id, day: day, rating: .easy)
        #expect(throws: CloudFailure.invalidData) { try RecallCloud.union([start], [corrupt]) }
    }
}
