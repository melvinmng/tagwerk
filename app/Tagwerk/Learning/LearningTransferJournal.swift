import Foundation
import SwiftData
import TagwerkCore

extension LearningTransfer {
    struct Entry: Identifiable {
        let id: UUID
        let date: Date
    }

    /// Keep the full safety copy in the existing local recovery store. Never fall back to
    /// unencrypted bytes or write the import journal into a user-selected sync folder.
    static func local(_ environment: AppEnvironment) -> Self {
        var transfer = Self(store: environment.recall,
             journal: URL.applicationSupportDirectory.appending(path: "LearningImports", directoryHint: .isDirectory),
             copies: BackupService.safetyCopyDirectory,
             key: { environment.settings.backupEncryptionEnabled ? BackupKeyStore().material() : nil },
             makeSafetyCopy: {
            let data = try environment.backup.makeSafetyCopyData()
            guard BackupCrypto.isEncrypted(data), try environment.backup.inspectFile(data).entities.recall != nil
            else { throw Failure.safetyCopy }
            return data
        })
        transfer.allowsExternalSource = { source in
            guard let title = StudySources(environment: environment).title(source), LearningPackage.safe(title)
            else { return false }
            if case .book(let id, _) = source {
                return BookPDF.allowsStudyLink(environment.books.file(id))
            }
            return true
        }
        return transfer
    }

    func history() throws -> [Entry] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: journal.path) else { return [] }
        let urls = try manager.contentsOfDirectory(at: journal, includingPropertiesForKeys: [.creationDateKey])
        return try urls.compactMap { url -> Entry? in
            guard url.pathExtension == "batch", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let date = try url.resourceValues(forKeys: [.creationDateKey]).creationDate else { return nil }
            return Entry(id: id, date: date)
        }.sorted { $0.date > $1.date }
    }

    private func receipt(_ id: UUID) -> URL { journal.appending(path: id.uuidString + ".batch") }

    private func material() throws -> BackupCrypto.KeyMaterial {
        guard let value = key(), value.key.count == BackupCrypto.keyLength,
              value.salt.count == BackupCrypto.saltLength else { throw Failure.encryption }
        return value
    }

    private func protect(_ material: BackupCrypto.KeyMaterial) throws {
        do {
            let data = try makeSafetyCopy()
            guard BackupCrypto.isEncrypted(data), BackupCrypto.header(of: data)?.salt == material.salt
            else { throw Failure.safetyCopy }
            let local = SafetyCopyStore(localDirectory: copies, hiddenDirectory: nil, now: Date.init, calendar: .tagwerk)
            let file = try local.write(data)
            guard try local.data(of: file) == data else { throw Failure.safetyCopy }
        } catch { throw Failure.safetyCopy }
    }

    private func refreshed(for batch: Batch) throws -> State {
        store.sources?.notes.flushPendingEdits()
        return try State(store, includePaused: batch.version == 2)
    }

    func commit(_ plan: Plan, digest: Data) throws {
        let batch = plan.batch
        guard digest == batch.digest, !plan.isEmpty else { throw RecallStore.Failure.changed }
        let state = try refreshed(for: batch)
        guard try state.fingerprint() == plan.destination else { throw RecallStore.Failure.changed }
        for id in plan.targets.union(batch.notes.map(\.id)) {
            if let note = state.notes[id] { try state.requireNote(note) }
            else if !state.owner.editorDrafts.canPrune(id) { throw RecallStore.Failure.sourceUnavailable }
        }
        for file in plan.reusedMedia {
            guard let row = state.media[file.metadata.id], file.matches(state.attachments.fileURL(for: row))
            else { throw RecallStore.Failure.changed }
        }
        let material = try material()
        let manager = FileManager.default
        guard !plan.mediaURLs.contains(where: { manager.fileExists(atPath: $0.path) }) else { throw Failure.collision }
        let context = store.context
        if context.hasChanges { try context.save() }
        try protect(material)
        let encrypted = try BackupCrypto.encrypt(JSONEncoder().encode(batch), with: material)
        let path = receipt(batch.id)
        try manager.createDirectory(at: journal, withIntermediateDirectories: true)
        var created: [URL] = []
        do {
            // Reserve every final pathname exclusively. An existing item, even a dangling
            // symlink, must never be overwritten or included in failure cleanup.
            for (url, bytes) in plan.files {
                try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: url, options: [.withoutOverwriting, .completeFileProtection])
                created.append(url)
                guard try Data(contentsOf: url) == bytes else { throw Failure.collision }
            }
            try encrypted.write(to: path, options: [.withoutOverwriting, .completeFileProtection])
            created.append(path)
            guard try Data(contentsOf: path) == encrypted else { throw Failure.invalidJournal }
            let next = batch.applying(to: state.storage.archive)
            try state.storage.save(next) {
                for value in batch.goals ?? [] { context.insert(value.makeRecord()) }
                for value in batch.folders { context.insert(value.makeRecord()) }
                for value in batch.notes {
                    if let row = state.notes[value.id] { replaceText(row, with: value) }
                    else { context.insert(value.makeRecord()) }
                }
                for item in batch.media {
                    let row = item.metadata.makeRecord()
                    row.byteCount = item.size
                    context.insert(row)
                }
            }
        } catch {
            for url in created.reversed() {
                let expected = url == path ? encrypted : plan.files[url]
                if let expected, (try? Data(contentsOf: url)) == expected { try? manager.removeItem(at: url) }
            }
            throw error
        }
        notify(state)
    }

    private func replaceText(_ row: NoteRecord, with value: NoteBackup) {
        row.text = value.text
        row.updatedAt = value.updatedAt
        row.importSourceID = value.importSourceID
    }

    private func notify(_ state: State) {
        state.owner.noteExternalInsert()
        state.attachments.cloudFilesDidChange()
        store.noteExternalChange()
    }

    struct UndoResult {
        let preserved: Int
        let cleanupFailed: Bool
    }

    func undo(_ id: UUID) throws -> UndoResult {
        let material = try material()
        let path = receipt(id)
        let bytes = try Data(contentsOf: path)
        let batch = try JSONDecoder().decode(Batch.self, from: BackupCrypto.decrypt(bytes, key: material.key))
        guard (batch.version == 1 && batch.goals == nil) || batch.version == 2, batch.id == id else { throw Failure.invalidJournal }
        let state = try refreshed(for: batch)
        let undo = try Reversal(batch, state: state)
        guard undo.removed > 0 else { return UndoResult(preserved: batch.count, cleanupFailed: false) }
        let context = store.context
        if context.hasChanges { try context.save() }
        try protect(material)
        try state.storage.save(undo.next) {
            for row in undo.goals { context.delete(row) }
            for row in undo.notes {
                if let prior = undo.prior[row.id] { replaceText(row, with: prior) }
                else { context.delete(row) }
            }
            for row in undo.folders { context.delete(row) }
            for (row, _, _) in undo.files { context.delete(row) }
        }
        notify(state)
        // No physical deletion before the database commit. A failed cleanup leaves an orphan,
        // never a surviving record pointing to a file we removed.
        var failed = false
        for (_, url, item) in undo.files {
            do {
                guard item.matches(url) else { throw Failure.cleanup }
                try FileManager.default.removeItem(at: url)
            } catch { failed = true }
        }
        do { try FileManager.default.removeItem(at: path) } catch { failed = true }
        return UndoResult(preserved: batch.count - undo.removed, cleanupFailed: failed)
    }
}

extension LearningTransfer.Media {
    func matches(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink == false, values.fileSize == size,
              let data = try? Data(contentsOf: url) else { return false }
        return CloudSnapshot.digest(data) == digest
    }
}

extension LearningTransfer {
    /// A note and its imported prompts and attachments are one undo unit. A later review,
    /// another reference, an unresolved draft or a changed file protects the whole unit.
    @MainActor
    private struct Reversal {
        var next: RecallArchive
        var goals: [StudyGoalRecord] = []
        var notes: [NoteRecord] = []
        var folders: [NoteFolderRecord] = []
        var files: [(NoteAttachmentRecord, URL, Media)] = []
        let prior: [UUID: NoteBackup]
        var removed = 0

        init(_ batch: Batch, state: State) throws {
            next = state.storage.archive
            prior = Dictionary(uniqueKeysWithValues: batch.priorNotes.map { ($0.id, $0) })
            let oldCards = Dictionary(uniqueKeysWithValues: batch.priorCards.map { ($0.id, $0) })
            let cards = Dictionary(uniqueKeysWithValues: next.cards.map { ($0.id, $0) })
            let decks = Dictionary(uniqueKeysWithValues: next.decks.map { ($0.id, $0) })
            var scopes = state.scopes
            if let imported = batch.goals, !imported.isEmpty {
                guard state.goalsEnabled else { throw RecallStore.Failure.sourceUnavailable }
                let expected = Dictionary(uniqueKeysWithValues: imported.map { ($0.id, $0) })
                let current = try state.owner.context.fetch(FetchDescriptor<StudyGoalRecord>())
                goals = current.filter { expected[$0.id] == StudyGoalBackup($0) }
                let deleting = Set(goals.map(\.id))
                scopes = try State.references(in: state.goals.filter { !deleting.contains($0.id) })
                removed += goals.count
            }
            let roots = scopes.compactMap { scope -> UUID? in
                if case .folder(let id) = scope { return id }
                return nil
            }
            let scopedFolders = NoteFolderRules.subtreeIDs(of: roots, in: state.folders.values.map(\.info))
            var keep = Set<UUID>()
            var candidates = Set<UUID>()
            var owners: [UUID: UUID] = [:]
            let changedNotes = Set(batch.notes.map(\.id))
            for value in batch.notes {
                guard let row = state.notes[value.id] else { keep.insert(value.id); continue }
                try state.requireNote(row)
                if NoteBackup(row) != value || scopes.contains(.note(row.id)) || row.folderID.map(scopedFolders.contains) == true {
                    keep.insert(row.id)
                }
            }
            for value in batch.cards {
                let source = try JSONDecoder().decode(RecallCardBackup.Content.self, from: value.content).source
                if let source, source.kind == .note {
                    owners[value.id] = source.id
                    if let row = state.notes[source.id] { try state.requireNote(row) }
                    else { keep.insert(source.id) }
                }
                try state.requireFolder(decks[value.deckID]?.folderID)
                let used = scopes.contains(.deck(value.deckID)) || decks[value.deckID]?.folderID.map(scopedFolders.contains) == true
                if cards[value.id] == value, !used { candidates.insert(value.id) }
                else if let source, source.kind == .note { keep.insert(source.id) }
            }
            let importedFiles = Dictionary(uniqueKeysWithValues: batch.media.map { ($0.metadata.id, $0) })
            for row in state.media.values where importedFiles[row.id] == nil {
                if let owner = row.noteID, changedNotes.contains(owner) { keep.insert(owner) }
                if let parent = row.companionOfID, let owner = importedFiles[parent]?.metadata.noteID { keep.insert(owner) }
            }
            if !importedFiles.isEmpty {
                for note in state.notes.values {
                    for id in MarkdownText.attachmentIDs(in: note.text) {
                        if let owner = importedFiles[id]?.metadata.noteID, owner != note.id { keep.insert(owner) }
                    }
                }
            }
            var verified: [(NoteAttachmentRecord, URL, Media)] = []
            for item in batch.media {
                guard let id = item.metadata.noteID else { throw Failure.invalidJournal }
                guard let row = state.media[item.metadata.id], NoteAttachmentBackup(row) == item.metadata,
                      row.byteCount == item.size else { keep.insert(id); continue }
                let url = state.attachments.fileURL(for: row)
                guard item.matches(url) else { keep.insert(id); continue }
                verified.append((row, url, item))
            }
            for card in state.storage.library.cards where !candidates.contains(card.id) {
                if let source = card.source, source.kind == .note, changedNotes.contains(source.id) {
                    keep.insert(source.id)
                }
            }
            // Preserve a document if a later note or a surviving card points to it. Follow
            // chains iteratively so mutually linked imported notes can still be undone together.
            if !changedNotes.isEmpty {
                var links: [UUID: Set<UUID>] = [:]
                for row in state.notes.values {
                    let references = LearningPackage.documentLinks(row.text).intersection(changedNotes)
                    if changedNotes.contains(row.id) { links[row.id] = references }
                    else { keep.formUnion(references) }
                }
                for card in state.storage.library.cards {
                    let references = LearningPackage.documentLinks(card.front)
                        .union(LearningPackage.documentLinks(card.back)).intersection(changedNotes)
                    if !candidates.contains(card.id) { keep.formUnion(references) }
                    else if let owner = owners[card.id] { links[owner, default: []].formUnion(references) }
                }
                var pending = Array(keep)
                while let id = pending.popLast() {
                    for target in links[id] ?? [] where keep.insert(target).inserted { pending.append(target) }
                }
            }
            let reverting = candidates.filter { id in
                guard let owner = owners[id] else { return true }
                return !keep.contains(owner)
            }
            next.cards.removeAll { reverting.contains($0.id) }
            next.cards.append(contentsOf: reverting.compactMap { oldCards[$0] })
            removed += reverting.count
            let deleting = changedNotes.subtracting(keep)
            notes = deleting.compactMap { state.notes[$0] }
            files = verified.filter { entry in entry.0.noteID.map(deleting.contains) == true }
            removed += notes.count + files.count

            var usedDecks = Set(next.cards.map(\.deckID))
            var usedFolders = Set<UUID>()
            for row in state.notes.values where !deleting.contains(row.id) || prior[row.id] != nil {
                if let id = row.folderID { usedFolders.insert(id) }
                if let data = row.learningData {
                    let document = try JSONDecoder().decode(LearningDocument.self, from: data)
                    guard document.version == 1 else { throw RecallStore.Failure.changed }
                    usedDecks.insert(document.deckID)
                }
            }
            var emptyDecks = Set<UUID>()
            for value in batch.decks where decks[value.id] == value {
                try state.requireFolder(value.folderID)
                if !usedDecks.contains(value.id), !scopes.contains(.deck(value.id)),
                   value.folderID.map(scopedFolders.contains) != true { emptyDecks.insert(value.id) }
            }
            next.decks.removeAll { emptyDecks.contains($0.id) }
            removed += emptyDecks.count
            usedFolders.formUnion(next.decks.compactMap(\.folderID))
            let imported = Dictionary(uniqueKeysWithValues: batch.folders.map { ($0.id, $0) })
            for row in state.folders.values where imported[row.id] != NoteFolderBackup(row) {
                if let parent = row.parentID { usedFolders.insert(parent) }
            }
            for value in batch.folders.reversed() {
                guard let row = state.folders[value.id] else { continue }
                try state.requireFolder(row.id)
                if NoteFolderBackup(row) == value, !usedFolders.contains(row.id), !scopedFolders.contains(row.id) {
                    folders.append(row)
                } else if let parent = row.parentID { usedFolders.insert(parent) }
            }
            removed += folders.count
            _ = try next.library()
        }
    }
}
