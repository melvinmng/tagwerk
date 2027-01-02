import Foundation
import SwiftData
import TagwerkCore
import UniformTypeIdentifiers

/// The preview contains incoming values only. Keep a fingerprint of the destination, never a
/// second copy of unrelated or protected notes in view state.
@MainActor
struct LearningTransfer {
    enum Policy: Hashable { case skip, addNew, updateText }
    enum Failure: Error { case encryption, safetyCopy, invalidJournal, collision, cleanup }

    struct Source: Sendable {
        let input: LearningImportPreview
        let digest: Data

        init(data: Data, filename: String) throws {
            input = try LearningImport.preview(data, filename: filename)
            digest = Self.fingerprint([filename: data])
        }

        init(entries: [String: Data]) throws {
            input = try LearningImport.preview(entries: entries)
            digest = Self.fingerprint(entries)
        }

        static func fingerprint(_ entries: [String: Data]) -> Data {
            var bytes = Data()
            for name in entries.keys.sorted() {
                bytes.append(CloudSnapshot.digest(Data(name.utf8)))
                bytes.append(CloudSnapshot.digest(entries[name] ?? Data()))
            }
            return CloudSnapshot.digest(bytes)
        }
    }

    struct Media: Codable {
        let metadata: NoteAttachmentBackup
        let digest: Data
        let size: Int
    }

    /// The encrypted journal retains before images only for rows actually overwritten.
    struct Batch: Codable {
        var version = 1
        let id: UUID
        let created: Date
        let format: String
        let digest: Data
        var decks: [RecallDeckBackup] = []
        var cards: [RecallCardBackup] = []
        var priorCards: [RecallCardBackup] = []
        var notes: [NoteBackup] = []
        var priorNotes: [NoteBackup] = []
        var folders: [NoteFolderBackup] = []
        var media: [Media] = []
        var goals: [StudyGoalBackup]?

        var count: Int { decks.count + cards.count + notes.count + folders.count + media.count + (goals?.count ?? 0) }
    }

    struct Plan {
        let batch: Batch
        let destination: Data
        let files: [URL: Data]
        let conflicts: Int
        let skippedCards: Int
        let skippedNotes: Int
        let targets: Set<UUID>
        let reusedMedia: [Media]
        var id: UUID { batch.id }
        var mediaURLs: [URL] { Array(files.keys) }
        var isEmpty: Bool { batch.count == 0 }
        var updatedCards: Int { batch.priorCards.count }
        var addedCards: Int { batch.cards.count - updatedCards }
    }

    let store: RecallStore
    let journal: URL
    let copies: URL
    let key: () -> BackupCrypto.KeyMaterial?
    let makeSafetyCopy: () throws -> Data
    var allowsExternalSource: (StudySource) -> Bool = { _ in false }

    struct State {
        let storage: RecallStorage
        let notes: [UUID: NoteRecord]
        let folders: [UUID: NoteFolderRecord]
        let media: [UUID: NoteAttachmentRecord]
        let allowed: Set<UUID>
        let owner: NoteStore
        let attachments: NoteAttachmentStore
        let scopes: Set<StudyGoalScope>
        let goals: [StudyGoalBackup]
        let goalsEnabled: Bool

        @MainActor
        init(_ store: RecallStore, includePaused: Bool = false) throws {
            guard let sources = store.sources, sources.settings.recallModuleEnabled,
                  sources.settings.notesModuleEnabled != false, sources.notes.context === store.context,
                  let files = sources.notes.attachments, files.context === store.context
            else { throw RecallStore.Failure.sourceUnavailable }
            owner = sources.notes
            attachments = files
            let context = store.context
            storage = try RecallStorage(context)
            func index<T>(_ rows: [T], by id: KeyPath<T, UUID>) throws -> [UUID: T] {
                var result: [UUID: T] = [:]
                for row in rows {
                    guard result.updateValue(row, forKey: row[keyPath: id]) == nil else { throw RecallStore.Failure.changed }
                }
                return result
            }
            notes = try index(context.fetch(FetchDescriptor<NoteRecord>()), by: \.id)
            let rows = try context.fetch(FetchDescriptor<NoteFolderRecord>())
            folders = try index(rows, by: \.id)
            allowed = Set(LearningFolders.choices(rows, includePaused: includePaused).map(\.id))
            media = try index(context.fetch(FetchDescriptor<NoteAttachmentRecord>()), by: \.id)
            goals = try StudyGoalBackup.collect(in: context)
            goalsEnabled = sources.settings.studyGoalsModuleEnabled
            scopes = try Self.references(in: goals)
        }

        static func references(in goals: [StudyGoalBackup]) throws -> Set<StudyGoalScope> {
            var references = Set<StudyGoalScope>()
            for value in goals {
                let goal = try value.archive().goal
                references.formUnion(goal.scopes ?? [])
                for unit in goal.units {
                    for case .note(let id) in unit.sources { references.insert(.note(id)) }
                }
            }
            return references
        }

        func requireFolder(_ id: UUID?) throws {
            if let id, !allowed.contains(id) { throw RecallStore.Failure.sourceUnavailable }
        }

        @MainActor
        func requireNote(_ note: NoteRecord) throws {
            try requireFolder(note.folderID)
            guard note.kindRaw == NoteKind.free.rawValue, note.deletedAt == nil, !note.isLocked,
                  owner.editorDrafts.canPrune(note.id) else { throw RecallStore.Failure.sourceUnavailable }
        }

        @MainActor
        func fingerprint() throws -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            var data = Data()
            func add<Value: Encodable>(_ value: Value) throws {
                data.append(CloudSnapshot.digest(try encoder.encode(value)))
            }
            try add(goalsEnabled)
            try add(goals.map { CloudSnapshot.digest($0.payload) })
            for row in storage.archive.decks.sorted(by: { $0.id < $1.id }) { try add(row) }
            for row in storage.archive.cards.sorted(by: { $0.id < $1.id }) { try add(row) }
            for id in notes.keys.sorted() { if let row = notes[id] { try add(NoteBackup(row)) } }
            for id in folders.keys.sorted() { if let row = folders[id] { try add(NoteFolderBackup(row)) } }
            for id in media.keys.sorted() {
                if let row = media[id] {
                    try add(NoteAttachmentBackup(row))
                    try add(row.byteCount)
                }
            }
            return CloudSnapshot.digest(data)
        }
    }

    func preview(_ source: Source, policy: Policy = .skip) throws -> Plan {
        let state = try State(store)
        let planner = Planner(state, source: source, policy: policy)
        return try planner.build()
    }
}

extension LearningTransfer {
    private struct Location: Hashable {
        let parent: UUID?
        let name: String
        init(_ parent: UUID?, _ name: String) {
            self.parent = parent
            self.name = SearchText.fold(name.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    @MainActor
    private final class Planner {
        let state: State
        let input: LearningImportPreview
        let policy: Policy
        var batch: Batch
        var files: [URL: Data] = [:]
        var remaining = LearningArchive.Limits().maximumExpandedBytes
        var folders: [Location: [NoteFolderBackup]]
        var deckNames: Set<Location>
        let noteNames: Set<Location>
        var importedNames = Set<Location>()
        var targets = Set<UUID>()
        var reusedMedia: [Media] = []
        let referencedNotes: Set<UUID>
        let notesWithMedia: Set<UUID>
        var documents: [String: UUID] = [:]
        var prompts: [String: LearningPrompt] = [:]
        var conflicts = 0
        let defaults = LearningPreferences()
        var acceptedDecks = Set<UUID>()
        var skippedNotes = 0

        init(_ state: State, source: Source, policy: Policy) {
            self.state = state
            self.input = source.input
            self.policy = policy
            batch = Batch(id: UUID(), created: Date(), format: source.input.format.rawValue, digest: source.digest)
            folders = Dictionary(grouping: state.folders.values.map(NoteFolderBackup.init)) { Location($0.parentID, $0.name) }
            notesWithMedia = Set(state.media.values.compactMap(\.noteID))
            referencedNotes = Set(state.storage.library.cards.compactMap { card in
                guard let source = card.source, source.kind == .note else { return nil }
                return source.id
            })
            deckNames = Set(state.storage.archive.decks.map { Location($0.folderID, $0.name) })
            noteNames = Set(state.notes.values.compactMap { note in
                guard !note.isLocked, note.deletedAt == nil, note.kindRaw == NoteKind.free.rawValue,
                      note.folderID.map(state.allowed.contains) ?? true else { return nil }
                return Location(note.folderID, NoteText.title(note.text))
            })
        }

        func folder(_ path: ArraySlice<String>) throws -> UUID? {
            var parent: UUID?
            for part in path {
                let name = try NoteFolderRules.validatedName(part, parentID: parent, in: [])
                let location = Location(parent, name)
                if let rows = folders[location] {
                    guard rows.count == 1, let row = rows.first, row.name == name else { throw Failure.collision }
                    if state.folders[row.id] != nil { try state.requireFolder(row.id) }
                    parent = row.id
                } else {
                    let row = NoteFolderRecord(name: name, parentID: parent, now: batch.created)
                    if parent == nil { row.learningData = try JSONEncoder().encode(LearningFolder()) }
                    let value = NoteFolderBackup(row)
                    folders[location] = [value]
                    batch.folders.append(value)
                    parent = row.id
                }
            }
            return parent
        }

        func build() throws -> Plan {
            let old = state.storage.archive
            guard input.library.cards.allSatisfy({ card in
                ![card.front, card.back].contains { $0.localizedCaseInsensitiveContains("attachment:") }
            }) else { throw LearningArchive.ReadError.unsafePath }
            let decks = Dictionary(uniqueKeysWithValues: old.decks.map { ($0.id, $0) })
            let cards = Dictionary(uniqueKeysWithValues: old.cards.map { ($0.id, $0) })
            let identities = Dictionary(grouping: state.storage.library.cards) { $0.learning?.externalID }
            let existingMasks = Dictionary(grouping: state.storage.library.cards.compactMap { $0.learning?.occlusion },
                                           by: \.attachmentID)
            var attemptedImages = Set<String>()
            let incoming = Set(input.library.cards.compactMap(\.learning?.externalID))
            let incomingIDs = Set(input.library.cards.map(\.id))
            for prior in state.storage.library.cards {
                guard incomingIDs.contains(prior.id) || prior.learning?.externalID.map(incoming.contains) == true
                else { continue }
                try state.requireFolder(decks[prior.deckID]?.folderID)
                if let source = prior.source {
                    guard source.kind == .note, let row = state.notes[source.id] else { throw RecallStore.Failure.sourceUnavailable }
                    try state.requireNote(row)
                }
            }
            var deckPosition = old.decks.map(\.position).max() ?? -1
            var cardPosition = old.cards.map(\.position).max() ?? -1
            for deck in input.library.decks {
                guard let path = input.deckPaths[deck.id] else { throw LearningImport.Failure.invalidData }
                let parent = try folder(path.dropLast())
                if let prior = decks[deck.id] {
                    try state.requireFolder(prior.folderID)
                    conflicts += 1
                    guard prior.importBatchID != nil, prior.folderID == parent, policy != .skip else { continue }
                } else {
                    guard deckNames.insert(Location(parent, deck.name)).inserted else { conflicts += 1; continue }
                    guard deckPosition < Int.max - 1 else { throw RecallArchive.Failure.invalidPosition }
                    deckPosition += 1
                    batch.decks.append(.init(id: deck.id, position: deckPosition, name: deck.name,
                                             folderID: parent, importBatchID: batch.id))
                }
                acceptedDecks.insert(deck.id)
            }

            for document in input.documents {
                let title = document.path.last ?? ""
                let text = document.text + (document.back.map { "\n" + $0 } ?? "")
                let deckID = LearningImport.uuid("deck:" + document.externalID)
                let linked = input.deckPaths[deckID] != nil
                let folderID = try folder(document.path.dropLast())
                let accepted = try note(document.externalID, text: text, title: title, folderID: folderID,
                                        deckID: linked ? deckID : nil)
                if !accepted { skippedNotes += 1 }
            }

            for card in input.library.cards {
                guard let external = card.learning?.externalID, var learning = card.learning,
                      let path = input.deckPaths[card.deckID] else { throw LearningImport.Failure.invalidData }
                let previous = state.storage.library.card(id: card.id)
                if previous != nil || identities[external] != nil { conflicts += 1 }
                guard acceptedDecks.contains(card.deckID) else { continue }
                var link = input.documentIDByCard[card.id]
                if let mask = learning.occlusion {
                    guard input.format == .anki, let owner = link, let source = card.source,
                          source.id == LearningImport.uuid("note:" + owner) else { throw LearningImport.Failure.invalidData }
                    // Siblings use one immutable image. Never reinterpret an old ordinal or create a
                    // second target after the exporting application has renumbered its clozes.
                    if let previous {
                        guard policy == .updateText, previous.source == source,
                              previous.learning?.occlusion == mask else { continue }
                    } else {
                        guard identities[external] == nil else { continue }
                        if let siblings = existingMasks[mask.attachmentID],
                           siblings.contains(where: { $0.digest != mask.digest || $0.masks != mask.masks ||
                               $0.hideAll != mask.hideAll || $0.targetID == mask.targetID }) {
                            conflicts += 1
                            continue
                        }
                    }
                    if attemptedImages.insert(owner).inserted {
                        let title = "Image occlusion · " + String(source.id.uuidString.prefix(8))
                        let parent = try folder(path.dropLast())
                        if try !note(owner, text: title, title: title, folderID: parent, deckID: nil) { skippedNotes += 1 }
                    }
                } else if input.format == .anki, input.mediaPathsBySource[external] != nil {
                    link = external
                    let parent = try folder(path.dropLast())
                    if try !note(external, text: card.front + "\n" + card.back, title: card.front,
                                 folderID: parent, deckID: nil) { skippedNotes += 1 }
                }
                let source: RecallSource?
                if let link {
                    guard let id = documents[link] else { continue }
                    source = try RecallSource(kind: .note, id: id)
                } else { source = nil }
                let position: Int
                if let previous, let prior = cards[card.id] {
                    guard policy == .updateText, identities[external]?.count == 1,
                          previous.learning?.externalID == external, var local = previous.learning,
                          local.importBatchID != nil, local.prompt == nil, local.occlusion == learning.occlusion,
                          previous.source == source, previous.deckID == card.deckID,
                          previous.front != card.front || previous.back != card.back else { continue }
                    local.importBatchID = batch.id
                    learning = local
                    position = prior.position
                    batch.priorCards.append(prior)
                } else {
                    guard identities[external] == nil else { continue }
                    guard cardPosition < Int.max - 1 else { throw RecallArchive.Failure.invalidPosition }
                    cardPosition += 1
                    position = cardPosition
                    if card.reviews.isEmpty {
                        learning.scheduler = defaults.scheduler
                        learning.retentionPercent = defaults.retention
                    }
                    learning.importBatchID = batch.id
                    if input.format == .markdown {
                        guard let prompt = prompts[external] else { continue }
                        learning.prompt = prompt
                    }
                }
                batch.cards.append(try .init(id: card.id, position: position, deckID: card.deckID,
                    front: card.front, back: card.back, source: source, reviews: previous?.reviews ?? card.reviews,
                    learning: learning))
            }
            let usedDecks = Set(batch.cards.map(\.deckID))
            batch.decks.removeAll { !usedDecks.contains($0.id) }
            var usedFolders = Set(batch.notes.compactMap(\.folderID) + batch.decks.compactMap(\.folderID))
            for folder in batch.folders.reversed() where usedFolders.contains(folder.id) {
                if let parent = folder.parentID { usedFolders.insert(parent) }
            }
            batch.folders.removeAll { !usedFolders.contains($0.id) }
            _ = try batch.applying(to: old).library()
            return Plan(batch: batch, destination: try state.fingerprint(), files: files, conflicts: conflicts,
                        skippedCards: input.library.cards.count - batch.cards.count, skippedNotes: skippedNotes,
                        targets: targets, reusedMedia: reusedMedia)
        }

        func note(_ external: String, text: String, title: String, folderID: UUID?, deckID: UUID?) throws -> Bool {
            let id = LearningImport.uuid("note:" + external)
            let location = Location(folderID, String(title.prefix(NoteText.maxTitleLength)))
            let titleLocation = Location(folderID, NoteText.title(text))
            let marker = "learning:" + external + " "
            guard !text.localizedCaseInsensitiveContains(MarkdownText.attachmentScheme + ":"),
                  !text.localizedCaseInsensitiveContains(HTMLSanitizer.imageScheme + ":")
            else { throw LearningArchive.ReadError.unsafePath }
            let paths = (input.mediaPathsBySource[external] ?? []).sorted()
            var text = text
            for path in paths {
                let mediaID = LearningImport.mediaID(external, path)
                let ext = (path as NSString).pathExtension
                let type = UTType(filenameExtension: ext) ?? .data
                // A filename must not inject outline syntax or create extra prompts.
                text += "\n\n" + MarkdownText.reference(for: mediaID, name: ext.uppercased(), isImage: type.conforms(to: .image))
            }
            if let existing = state.notes[id] {
                try state.requireNote(existing)
                conflicts += 1
                guard policy != .skip, existing.folderID == folderID,
                      existing.importSourceID?.hasPrefix(marker) == true else { return false }
                for path in paths {
                    guard let row = state.media[LearningImport.mediaID(external, path)], row.noteID == id,
                          !row.isCompanion, row.roleRaw.isEmpty, row.fileName == (path as NSString).lastPathComponent,
                          row.typeIdentifier == (UTType(filenameExtension: (path as NSString).pathExtension) ?? .data).identifier,
                          let bytes = input.media[path], row.byteCount == bytes.count else { return false }
                    guard bytes.count <= remaining else { throw LearningArchive.ReadError.limitExceeded }
                    remaining -= bytes.count
                    let media = Media(metadata: NoteAttachmentBackup(row), digest: CloudSnapshot.digest(bytes), size: bytes.count)
                    guard media.matches(state.attachments.fileURL(for: row)) else { return false }
                    reusedMedia.append(media)
                }
                targets.insert(id)
                if existing.text != text {
                    guard policy == .updateText, input.format == .remNote, existing.learningData == nil,
                          input.mediaPathsBySource[external] == nil,
                          !notesWithMedia.contains(id) else { return false }
                    let before = NoteBackup(existing)
                    var after = before
                    after.text = text
                    after.updatedAt = batch.created
                    after.importSourceID = marker + batch.id.uuidString
                    batch.priorNotes.append(before)
                    batch.notes.append(after)
                }
                if input.format == .markdown, let deckID {
                    guard let data = existing.learningData else { return false }
                    try bind(text, external: external, deck: deckID, existing: data)
                }
            } else {
                guard !noteNames.contains(location), !noteNames.contains(titleLocation), !importedNames.contains(location),
                      deckID.map(acceptedDecks.contains) ?? true else {
                    conflicts += 1
                    return false
                }
                // Recreating a missing note must not expose a previously hidden card or
                // adopt detached attachments, drafts or exam references.
                guard !referencedNotes.contains(id), !notesWithMedia.contains(id), !state.scopes.contains(.note(id)),
                      state.owner.editorDrafts.canPrune(id) else { throw RecallStore.Failure.sourceUnavailable }
                importedNames.insert(location)
                let row = NoteRecord(text: text, now: batch.created)
                row.id = id
                row.folderID = folderID
                row.importSourceID = marker + batch.id.uuidString
                if input.format == .markdown, let deckID {
                    row.learningData = try bind(text, external: external, deck: deckID, existing: nil)
                }
                batch.notes.append(NoteBackup(row))
                try attach(external, to: id)
            }
            documents[external] = id
            return true
        }

        @discardableResult
        func bind(_ text: String, external: String, deck: UUID, existing: Data?) throws -> Data {
            var blocks = LearningOutline.blocks(markdown: text)
            guard LearningOutline.canExpand(blocks) else { throw LearningArchive.ReadError.limitExceeded }
            if let existing {
                let document = try JSONDecoder().decode(LearningDocument.self, from: existing)
                guard document.deckID == deck, try document.restore(in: &blocks, text: text) else { throw Failure.collision }
            } else {
                let indices = Dictionary(uniqueKeysWithValues: blocks.indices.map { (blocks[$0].id, $0) })
                for prompt in LearningOutline.parse(blocks) {
                    if let offset = prompt.gapUTF16Offset, let index = indices[prompt.blockID] {
                        blocks[index].gapIDsByUTF16Offset[offset] = UUID()
                    }
                }
            }
            for prompt in LearningOutline.parse(blocks) {
                let key = LearningImport.identity("markdown", [external, prompt.kind.rawValue, prompt.direction.rawValue,
                                                                prompt.front, prompt.back] + prompt.breadcrumb)
                prompts[key] = prompt
            }
            if let existing { return existing }
            let document = LearningDocument(digest: CloudSnapshot.digest(Data(text.utf8)), deckID: deck,
                lines: blocks.map { .init(id: $0.id, gaps: $0.gapIDsByUTF16Offset) }, folded: [])
            return try JSONEncoder().encode(document)
        }

        func attach(_ external: String, to id: UUID) throws {
            for path in (input.mediaPathsBySource[external] ?? []).sorted() {
                guard let data = input.media[path], data.count <= NoteAttachmentStore.maximumFileBytes,
                      data.count <= remaining else { throw LearningArchive.ReadError.limitExceeded }
                remaining -= data.count
                let name = (path as NSString).lastPathComponent
                let type = UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
                let row = NoteAttachmentRecord(id: LearningImport.mediaID(external, path), noteID: id, fileName: name, typeIdentifier: type.identifier,
                                               byteCount: data.count, createdAt: batch.created)
                let url = state.attachments.fileURL(for: row)
                guard state.media[row.id] == nil, files[url] == nil, !FileManager.default.fileExists(atPath: url.path)
                else { throw Failure.collision }
                files[url] = data
                batch.media.append(Media(metadata: NoteAttachmentBackup(row), digest: CloudSnapshot.digest(data), size: data.count))
            }
        }
    }
}

extension LearningTransfer.Batch {
    func applying(to archive: RecallArchive) -> RecallArchive {
        var next = archive
        next.decks.append(contentsOf: decks)
        let replaced = Set(priorCards.map(\.id))
        next.cards.removeAll { replaced.contains($0.id) }
        next.cards.append(contentsOf: cards)
        return next
    }
}
