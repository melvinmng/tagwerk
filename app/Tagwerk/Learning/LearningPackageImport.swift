import Foundation
import TagwerkCore

extension LearningTransfer {
    /// An exact duplicate needs no write. Reject divergent identities as a unit rather than
    /// rebinding a card, its history, an exam or a document to a different local source.
    func preview(_ value: LearningPackage, digest: Data) throws -> Plan {
        try value.validate()
        let state = try State(store, includePaused: true)
        guard value.goals.isEmpty || state.goalsEnabled else { throw RecallStore.Failure.sourceUnavailable }
        var batch = Batch(version: 2, id: UUID(), created: Date(), format: "tagwerk.learning", digest: digest)
        var files: [URL: Data] = [:]
        var reused: [Media] = []
        var targets = Set<UUID>()
        let existing = state.storage.archive
        let decks = Dictionary(uniqueKeysWithValues: existing.decks.map { ($0.id, $0) })
        let cards = Dictionary(uniqueKeysWithValues: existing.cards.map { ($0.id, $0) })
        let goals = Dictionary(uniqueKeysWithValues: state.goals.map { ($0.id, $0) })
        let folders = Dictionary(grouping: state.folders.values, by: \.parentID)
        let foreign = Set(state.storage.library.cards.compactMap(\.learning?.externalID))
        for item in value.folders {
            if let row = state.folders[item.id] {
                try state.requireFolder(item.id)
                guard NoteFolderBackup(row) == item else { throw Failure.collision }
                continue
            }
            guard !(folders[item.parentID] ?? []).contains(where: { SearchText.fold($0.name) == SearchText.fold(item.name) }),
                  !state.scopes.contains(.folder(item.id)) else { throw Failure.collision }
            batch.folders.append(item)
        }
        for item in value.recall.decks {
            if let row = decks[item.id] {
                guard item == row else { throw Failure.collision }
            } else {
                guard !state.scopes.contains(.deck(item.id)) else { throw Failure.collision }
                batch.decks.append(item)
            }
        }
        for item in value.notes {
            if let row = state.notes[item.id] {
                try state.requireNote(row)
                guard NoteBackup(row) == item else { throw Failure.collision }
                targets.insert(item.id)
            } else {
                guard state.owner.editorDrafts.canPrune(item.id), !state.scopes.contains(.note(item.id))
                else { throw RecallStore.Failure.sourceUnavailable }
                batch.notes.append(item)
            }
        }
        let newNotes = Set(batch.notes.map(\.id))
        for item in value.attachments {
            var metadata = item
            metadata.data = Data()
            let media = Media(metadata: metadata, digest: CloudSnapshot.digest(item.data), size: item.data.count)
            let url = state.attachments.fileURL(for: metadata.makeRecord())
            if let row = state.media[item.id] {
                guard NoteAttachmentBackup(row) == metadata, row.byteCount == media.size, media.matches(url)
                else { throw Failure.collision }
                reused.append(media)
            } else {
                guard let owner = item.noteID, newNotes.contains(owner), files[url] == nil,
                      !FileManager.default.fileExists(atPath: url.path) else { throw Failure.collision }
                batch.media.append(media)
                files[url] = item.data
            }
        }
        for item in value.recall.cards {
            if let row = cards[item.id] {
                guard item == row else { throw Failure.collision }
            } else {
                let content = try JSONDecoder().decode(RecallCardBackup.Content.self, from: item.content)
                if let key = content.learning?.externalID, foreign.contains(key) { throw Failure.collision }
                batch.cards.append(item)
            }
        }
        var additions: [StudyGoalBackup] = []
        for item in value.goals {
            if let row = goals[item.id] {
                guard item == row else { throw Failure.collision }
            } else { additions.append(item) }
        }
        batch.goals = additions
        try StudyGoalBackup.validate(state.goals + additions)
        try preventAdoption(batch, state: state)
        _ = try batch.applying(to: existing).library()
        let total = value.notes.count + value.folders.count + value.attachments.count
            + value.recall.cards.count + value.recall.decks.count + value.goals.count
        return Plan(batch: batch, destination: try state.fingerprint(), files: files, conflicts: total - batch.count,
                    skippedCards: value.recall.cards.count - batch.cards.count,
                    skippedNotes: value.notes.count - batch.notes.count, targets: targets, reusedMedia: reused)
    }

    /// Missing targets can still have local dependants. Adding an object with their ID must
    /// never make hidden text visible, adopt orphan media, or change an existing scope.
    private func preventAdoption(_ batch: Batch, state: State) throws {
        let folders = Set(batch.folders.map(\.id))
        let notes = Set(batch.notes.map(\.id))
        let media = Set(batch.media.map(\.metadata.id))
        let decks = Set(batch.decks.map(\.id))
        for row in state.folders.values where row.parentID.map(folders.contains) == true { throw Failure.collision }
        for row in state.storage.archive.decks where row.folderID.map(folders.contains) == true { throw Failure.collision }
        for row in state.notes.values {
            guard row.folderID.map(folders.contains) != true,
                  notes.isEmpty || LearningPackage.documentLinks(row.text).isDisjoint(with: notes),
                  media.isEmpty || MarkdownText.attachmentIDs(in: row.text).isDisjoint(with: media)
            else { throw Failure.collision }
            if !decks.isEmpty, let data = row.learningData {
                let document = try JSONDecoder().decode(LearningDocument.self, from: data)
                if decks.contains(document.deckID) { throw Failure.collision }
            }
        }
        for row in state.media.values {
            guard row.noteID.map(notes.contains) != true, row.companionOfID.map(media.contains) != true
            else { throw Failure.collision }
        }
        for card in state.storage.library.cards {
            if !notes.isEmpty {
                guard LearningPackage.documentLinks(card.front).isDisjoint(with: notes),
                      LearningPackage.documentLinks(card.back).isDisjoint(with: notes) else { throw Failure.collision }
            }
            if let source = card.source, source.kind == .note, notes.contains(source.id) { throw Failure.collision }
            if let id = card.learning?.occlusion?.attachmentID, media.contains(id) { throw Failure.collision }
        }
    }
}
