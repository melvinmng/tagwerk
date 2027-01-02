import Foundation
import TagwerkCore

extension LearningTransfer {
    struct ExportPreview {
        let format: LearningPackage.Format
        let digest: Data
        let folders: Int
        let notes: Int
        let decks: Int
        let cards: Int
        let reviews: Int
        let goals: Int
        let media: Int
        let excluded: Bool
    }

    func exportPreview(_ format: LearningPackage.Format) throws -> ExportPreview {
        let value = try package()
        let data = try value.encode(as: format)
        let reviews = try value.recall.library().cards.reduce(0) { $0 + $1.reviews.count }
        return ExportPreview(format: format, digest: CloudSnapshot.digest(data), folders: value.folders.count,
            notes: value.notes.count, decks: value.recall.decks.count, cards: value.recall.cards.count,
            reviews: reviews, goals: value.goals.count, media: value.attachments.count, excluded: value.excluded)
    }

    /// The folder picker can outlive a permission change. Never retain export bytes across it.
    func exportData(_ preview: ExportPreview) throws -> Data {
        let data = try package().encode(as: preview.format)
        guard CloudSnapshot.digest(data) == preview.digest else { throw RecallStore.Failure.changed }
        return data
    }

    func package() throws -> LearningPackage {
        store.sources?.notes.flushPendingEdits()
        let state = try State(store, includePaused: true)
        let lookup = RecallSources.Lookup(store.sources, exporting: true)
        var value = LearningPackage()
        let rows = Array(state.folders.values)
        let choices = LearningFolders.choices(rows, includePaused: true)
        var allowed = Set<UUID>()
        var enrolled = Set<UUID>()
        var ordered: [NoteFolderBackup] = []
        let goals = state.goalsEnabled ? state.goals : []
        if goals.count != state.goals.count { value.excluded = true }
        var wantedNotes = Set<UUID>()
        var wantedFolders = Set<UUID>()
        for item in goals {
            let goal = try item.archive().goal
            for scope in goal.scopes ?? [] {
                switch scope {
                case .folder(let id): wantedFolders.insert(id)
                case .note(let id): wantedNotes.insert(id)
                default: break
                }
            }
            for unit in goal.units {
                for case .note(let id) in unit.sources { wantedNotes.insert(id) }
            }
        }
        for choice in choices {
            guard let row = state.folders[choice.id], row.parentID.map(allowed.contains) ?? true,
                  LearningPackage.safe(row.name) else { continue }
            allowed.insert(row.id)
            ordered.append(NoteFolderBackup(row))
            if choice.marked || wantedFolders.contains(row.id) || row.parentID.map(enrolled.contains) == true {
                enrolled.insert(row.id)
            }
        }
        if rows.contains(where: { $0.learningData != nil && !allowed.contains($0.id) }) { value.excluded = true }
        for card in state.storage.library.cards {
            if let source = card.source, source.kind == .note { wantedNotes.insert(source.id) }
        }
        let media = Dictionary(grouping: state.media.values, by: \.noteID)
        var remaining = LearningArchive.Limits().maximumInputBytes
        var includedNotes = Set<UUID>()
        for row in state.notes.values.sorted(by: { $0.id < $1.id }) {
            guard wantedNotes.contains(row.id) || row.learningData != nil ||
                    row.folderID.map(enrolled.contains) == true || row.importSourceID?.hasPrefix("learning:") == true
            else { continue }
            guard row.folderID.map(allowed.contains) ?? true, LearningPackage.safeNote(NoteBackup(row)),
                  state.owner.editorDrafts.canPrune(row.id),
                  try lookup.target(RecallSource(kind: .note, id: row.id)) != nil else {
                value.excluded = true
                continue
            }
            if let key = row.bookKey {
                let id = String(key.dropFirst("pdf/".count))
                guard let book = store.sources?.books.book(id), book.noteID == row.id,
                      try lookup.target(book.recallSource()) != nil else {
                    value.excluded = true
                    continue
                }
            }
            if let data = row.learningData {
                let document = try LearningPackage.checked(LearningDocument.self, data)
                if let task = document.taskID, !allowsExternalSource(.task(task)) || !LearningPackage.safe(task.rawValue) {
                    value.excluded = true
                    continue
                }
                if let source = document.pdfSource, try lookup.target(source) == nil {
                    value.excluded = true
                    continue
                }
            }
            var attachments: [NoteAttachmentBackup] = []
            for file in media[row.id] ?? [] {
                guard file.byteCount >= 0, file.byteCount <= remaining,
                      file.byteCount <= NoteAttachmentStore.maximumFileBytes else { throw LearningArchive.ReadError.limitExceeded }
                let url = state.attachments.fileURL(for: file)
                let bytes = try LearningTransferFiles.single(url)
                guard bytes.count == file.byteCount else { throw LearningPackage.Failure.integrity }
                remaining -= bytes.count
                attachments.append(NoteAttachmentBackup(file, data: bytes))
            }
            guard attachments.allSatisfy({ LearningPackage.safeFile($0) }) else {
                value.excluded = true
                continue
            }
            includedNotes.insert(row.id)
            value.notes.append(NoteBackup(row))
            value.attachments.append(contentsOf: attachments)
        }
        // An internal link may contain a copied label. Exclude the whole referring document
        // rather than rewriting the markup under its stable outline and review identities.
        var parents: [UUID: [UUID]] = [:]
        for note in value.notes {
            for id in LearningPackage.documentLinks(note.text) { parents[id, default: []].append(note.id) }
        }
        var unavailable = parents.keys.filter { !includedNotes.contains($0) }
        while let id = unavailable.popLast() {
            for owner in parents[id] ?? [] where includedNotes.remove(owner) != nil { unavailable.append(owner) }
        }
        if includedNotes.count != value.notes.count {
            value.excluded = true
            value.notes.removeAll { !includedNotes.contains($0.id) }
            value.attachments.removeAll { $0.noteID.map(includedNotes.contains) != true }
        }
        value.attachments.sort { $0.id < $1.id }
        var decks = Set<UUID>()
        for deck in state.storage.archive.decks.sorted(by: { $0.id < $1.id }) {
            guard deck.folderID.map(allowed.contains) ?? true, LearningPackage.safe(deck.name) else {
                value.excluded = true
                continue
            }
            decks.insert(deck.id)
            value.recall.decks.append(deck)
        }
        for item in state.storage.archive.cards.sorted(by: { $0.id < $1.id }) {
            guard decks.contains(item.deckID), let card = state.storage.library.card(id: item.id),
                  try LearningPackage.safeFields(item.content, notes: includedNotes) else { value.excluded = true; continue }
            if let source = card.source {
                if source.kind == .note {
                    guard includedNotes.contains(source.id) else { value.excluded = true; continue }
                } else if try lookup.target(source) == nil {
                    value.excluded = true
                    continue
                }
            }
            value.recall.cards.append(item)
        }
        for goal in goals {
            guard try LearningPackage.goalAllowed(goal, notes: includedNotes, folders: enrolled, decks: decks,
                                                  external: allowsExternalSource)
            else { value.excluded = true; continue }
            value.goals.append(goal)
        }
        // Unmarked ancestors are structural. Do not copy their unrelated notes or siblings.
        var used = enrolled
        used.formUnion(value.notes.compactMap(\.folderID))
        used.formUnion(value.recall.decks.compactMap(\.folderID))
        for folder in ordered.reversed() where used.contains(folder.id) {
            if let parent = folder.parentID { used.insert(parent) }
        }
        value.folders = ordered.filter { used.contains($0.id) }
        try value.validate()
        return value
    }
}
