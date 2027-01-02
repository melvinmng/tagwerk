import Foundation
import TagwerkCore

enum RecallCloud {
    private static let deckPrefix = RecallDeckBackup.modelName + "/"
    private static let cardPrefix = RecallCardBackup.modelName + "/"

    static func validateKeys(in rows: CloudRows) throws {
        guard rows[RecallDeckBackup.modelName] == nil, rows[RecallCardBackup.modelName] == nil else {
            throw CloudFailure.invalidData
        }
    }

    /// Check both inputs and the final graph before publishing. A malformed remote row must
    /// never become a valid deletion or get re-published alongside an unrelated local edit.
    static func library(in rows: CloudRows) throws -> RecallLibrary {
        try validateKeys(in: rows)
        var archive = RecallArchive()
        let decoder = JSONDecoder()
        do {
            for (key, data) in rows {
                if key.hasPrefix(deckPrefix) {
                    let deck = try decoder.decode(RecallDeckBackup.self, from: data)
                    guard key == deckPrefix + deck.id.uuidString else { throw CloudFailure.invalidData }
                    archive.decks.append(deck)
                } else if key.hasPrefix(cardPrefix) {
                    let card = try decoder.decode(RecallCardBackup.self, from: data)
                    guard key == cardPrefix + card.id.uuidString else { throw CloudFailure.invalidData }
                    archive.cards.append(card)
                }
            }
            return try archive.library()
        } catch RecallArchive.Failure.unsupportedVersion(let version) where version > 1 {
            throw CloudFailure.newerVersion
        } catch { throw CloudFailure.invalidData }
    }

    /// A deck deletion competes with edits and insertions anywhere in that deck.
    /// Include unchanged children in the choice so keeping the deck restores it in full.
    static func linkedConflicts(local: CloudRows, remote: CloudRows, baseline: CloudRows?) throws -> Set<String> {
        let here = try library(in: local)
        let there = try library(in: remote)
        var conflicts = Set<String>()

        func checkDeletions(_ surviving: RecallLibrary, rows: CloudRows, other: CloudRows) {
            guard let baseline else { return }
            let children = Dictionary(grouping: surviving.cards, by: \.deckID)
            for deck in surviving.decks {
                let key = deckPrefix + deck.id.uuidString
                guard baseline[key] != nil, other[key] == nil else { continue }
                let keys = [key] + (children[deck.id] ?? []).map { cardPrefix + $0.id.uuidString }
                if keys.contains(where: { rows[$0].map(CloudSnapshot.digest) != baseline[$0] }) {
                    conflicts.formUnion(keys)
                }
            }
        }
        checkDeletions(here, rows: local, other: remote)
        checkDeletions(there, rows: remote, other: local)

        if let baseline {
            conflicts.formUnion(try sourceDeletions(here, rows: local, other: remote, baseline: baseline))
            conflicts.formUnion(try sourceDeletions(there, rows: remote, other: local, baseline: baseline))
        }

        // Independent imports cannot assign the same review to different cards.
        var owners: [UUID: UUID] = [:]
        for card in here.cards {
            for event in card.reviews { owners[event.id] = card.id }
        }
        for card in there.cards {
            for event in card.reviews {
                if let owner = owners[event.id], owner != card.id {
                    let keys = [cardPrefix + owner.uuidString, cardPrefix + card.id.uuidString]
                    // Once the choice has been published, an unchanged peer adopts both rows.
                    if let baseline, keys.allSatisfy({ local[$0].map(CloudSnapshot.digest) == baseline[$0] })
                        || keys.allSatisfy({ remote[$0].map(CloudSnapshot.digest) == baseline[$0] }) {
                        continue
                    }
                    conflicts.formUnion(keys)
                }
            }
        }
        return conflicts
    }
}

extension RecallCloud {
    /// A review still belongs to the card even if the user confirms removal of its source.
    /// Keep the source choice separate so the normal event union runs for either choice.
    private static func sourceDeletions(_ library: RecallLibrary, rows: CloudRows, other: CloudRows,
                                        baseline: CloudRows) throws -> Set<String> {
        let decoder = JSONDecoder()
        let folderPrefix = NoteFolderBackup.modelName + "/"
        let notePrefix = NoteBackup.modelName + "/"
        var notes = Set<UUID>()
        var decks = Set<UUID>()
        for card in library.cards {
            let key = cardPrefix + card.id.uuidString
            guard let data = rows[key], data != other[key], CloudSnapshot.digest(data) != baseline[key] else { continue }
            decks.insert(card.deckID)
            if let source = card.source, source.kind == .note { notes.insert(source.id) }
        }
        var pending = library.decks.compactMap { decks.contains($0.id) ? $0.folderID : nil }
        var conflicts = Set<String>()
        var removedNotes = Set<UUID>()
        for id in notes {
            let key = notePrefix + id.uuidString
            guard let data = rows[key] else { continue }
            let note = try decoder.decode(NoteBackup.self, from: data)
            guard note.deletedAt == nil else { continue }
            if let folder = note.folderID { pending.append(folder) }
            guard let previous = baseline[key], other[key].map(CloudSnapshot.digest) != previous else { continue }
            if let peer = other[key], try decoder.decode(NoteBackup.self, from: peer).deletedAt == nil { continue }
            conflicts.insert(key)
            removedNotes.insert(id)
        }

        // Folder removal also trashes its notes. Restore the removed branch and its files
        // together, including unchanged siblings, without recursion or a depth limit.
        var visited = Set<UUID>()
        while let id = pending.popLast() {
            let key = folderPrefix + id.uuidString
            guard visited.insert(id).inserted, let data = rows[key] else { continue }
            if baseline[key] != nil, other[key] == nil { conflicts.insert(key) }
            if let parent = try decoder.decode(NoteFolderBackup.self, from: data).parentID { pending.append(parent) }
        }
        guard !conflicts.isEmpty else { return [] }
        if conflicts.contains(where: { $0.hasPrefix(folderPrefix) }) {
            var children: [UUID: [UUID]] = [:]
            for (key, data) in rows where key.hasPrefix(folderPrefix) && baseline[key] != nil && other[key] == nil {
                let folder = try decoder.decode(NoteFolderBackup.self, from: data)
                if let parent = folder.parentID { children[parent, default: []].append(folder.id) }
                if conflicts.contains(key) { pending.append(folder.id) }
            }
            var removed = Set<UUID>()
            while let id = pending.popLast() {
                guard removed.insert(id).inserted else { continue }
                conflicts.insert(folderPrefix + id.uuidString)
                pending.append(contentsOf: children[id] ?? [])
            }
            for (key, data) in rows where key.hasPrefix(notePrefix) && data != other[key] {
                let note = try decoder.decode(NoteBackup.self, from: data)
                guard note.deletedAt == nil, let folder = note.folderID, removed.contains(folder) else { continue }
                if let peer = other[key], try decoder.decode(NoteBackup.self, from: peer).deletedAt == nil { continue }
                conflicts.insert(key)
                removedNotes.insert(note.id)
            }
        }
        for (key, data) in rows where key.hasPrefix(NoteAttachmentBackup.modelName + "/") && other[key] == nil {
            if let owner = try decoder.decode(NoteAttachmentBackup.self, from: data).noteID, removedNotes.contains(owner) {
                conflicts.insert(key)
            }
        }
        return conflicts
    }

    /// Preserve both event sequences. Shared events are anchors, not sorting candidates.
    /// Independent same-day tails use timestamps and UUIDs as a deterministic tie breaker.
    static func union(_ left: [RecallReview], _ right: [RecallReview]) throws -> [RecallReview] {
        let common = Set(left.map(\.id)).intersection(right.map(\.id))
        var a = left[...]
        var b = right[...]
        var result: [RecallReview] = []
        while let x = a.first, let y = b.first {
            if x.id == y.id {
                guard x == y else { throw CloudFailure.invalidData }
                result.append(a.removeFirst())
                b.removeFirst()
                continue
            }
            let sharedX = common.contains(x.id)
            let sharedY = common.contains(y.id)
            guard !sharedX || !sharedY else { throw CloudFailure.invalidData }
            let precedes = (x.day, x.reviewedAtMilliseconds ?? Int.min, x.id.uuidString)
                < (y.day, y.reviewedAtMilliseconds ?? Int.min, y.id.uuidString)
            if sharedY || (!sharedX && precedes) { result.append(a.removeFirst()) }
            else { result.append(b.removeFirst()) }
        }
        result.append(contentsOf: a)
        result.append(contentsOf: b)
        return result
    }

    /// Only a card known to the common checkpoint can receive history from another device.
    /// A reused ID in two unrelated imports is never sufficient evidence.
    static func reconcileReviews(local: CloudRows, remote: CloudRows, baseline: CloudRows?,
                                 linked: Set<String>) throws -> (local: CloudRows, remote: CloudRows) {
        guard let baseline else { return (local, remote) }
        var here = local
        var there = remote
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for (key, data) in local where key.hasPrefix(cardPrefix) && !linked.contains(key) {
            guard let base = baseline[key], let other = remote[key], data != other,
                  CloudSnapshot.digest(data) != base, CloudSnapshot.digest(other) != base else { continue }
            let a = try decoder.decode(RecallCardBackup.self, from: data)
            let b = try decoder.decode(RecallCardBackup.self, from: other)
            let x = try decoder.decode(RecallCardBackup.Content.self, from: a.content)
            let y = try decoder.decode(RecallCardBackup.Content.self, from: b.content)
            guard x.reviews != y.reviews else { continue }
            let history = try union(x.reviews, y.reviews)
            func encoded(_ row: RecallCardBackup, _ value: RecallCardBackup.Content) throws -> Data {
                try encoder.encode(RecallCardBackup(id: row.id, position: row.position, deckID: row.deckID,
                    front: value.front, back: value.back, source: value.source, reviews: history, learning: value.learning))
            }
            if history != x.reviews { here[key] = try encoded(a, x) }
            if history != y.reviews { there[key] = try encoded(b, y) }
        }
        return (here, there)
    }
}
