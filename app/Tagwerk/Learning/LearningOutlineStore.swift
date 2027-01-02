import Foundation
import SwiftData
import TagwerkCore

/// The note retains only line identities and a revision digest. Markdown remains the source of truth.
struct LearningDocument: Codable {
    struct Line: Codable {
        let id: UUID
        let gaps: [Int: UUID]
    }

    var version = 1
    let digest: Data
    let deckID: UUID
    let lines: [Line]
    let folded: [UUID]
    var pdfSource: RecallSource? = nil
    var taskID: TaskID? = nil

    /// Stale text is a supported state. Never apply the old offsets to a new revision.
    func validIdentity(for text: String) -> Bool {
        let ids = Set(lines.map(\.id))
        guard version == 1, digest.count == 32, ids.count == lines.count,
              Set(folded).count == folded.count, ids.isSuperset(of: folded),
              taskID?.rawValue.isEmpty != true else { return false }
        if let source = pdfSource, source.kind != .book || source.page == nil { return false }
        var anchors = Set<UUID>()
        for line in lines {
            for (position, id) in line.gaps {
                guard position >= 0, anchors.insert(id).inserted else { return false }
            }
        }
        guard CloudSnapshot.digest(Data(text.utf8)) == digest else { return true }
        let blocks = LearningOutline.blocks(markdown: text)
        guard blocks.count == lines.count else { return false }
        return zip(blocks, lines).allSatisfy { block, line in
            let length = block.text.utf16.count
            return line.gaps.keys.allSatisfy { $0 < length }
        }
    }

    static func needsReview(_ metadata: Data?, text: String) -> Bool {
        guard let metadata else { return false }
        guard let value = try? JSONDecoder().decode(Self.self, from: metadata), value.version == 1 else { return true }
        return value.digest != CloudSnapshot.digest(Data(text.utf8))
    }

    func restore(in blocks: inout [LearningBlock], text: String) throws -> Bool {
        guard version == 1, Set(lines.map(\.id)).count == lines.count else { throw RecallStore.Failure.changed }
        guard CloudSnapshot.digest(Data(text.utf8)) == digest else { return false }
        guard lines.count == blocks.count else { throw RecallStore.Failure.changed }
        var anchors = Set<UUID>()
        for index in lines.indices {
            let line = lines[index]
            for (position, id) in line.gaps {
                guard position >= 0, position < blocks[index].text.utf16.count, anchors.insert(id).inserted
                else { throw RecallStore.Failure.changed }
            }
            blocks[index].restoreIdentity(line.id, gaps: line.gaps)
        }
        return true
    }
}

struct LearningOutlineDraft {
    enum Decision: Hashable { case fresh, attach(UUID) }

    let source: RecallSource
    let original: String
    let metadata: Data?
    let previous: [LearningBinding]
    let paused: Set<UUID>
    let deckID: UUID
    let mode: LearningOutline.Mode
    var blocks: [LearningBlock]
    var folded: Set<UUID>
    var pendingImages: [UUID: Data] = [:]
    var decisions: [Int: Decision] = [:]
    var taskID: TaskID? = nil

    var hasContent: Bool {
        blocks.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var result: LearningReconciliation {
        let current = previous.filter { !paused.contains($0.cardID) }
        let match = LearningOutline.reconcile(blocks, previous: current, mode: mode)
        guard !paused.isEmpty || !match.suspended.isEmpty else { return match }
        let known = Set(current.map(\.cardID))
        let new = match.active.filter { !known.contains($0.cardID) }
        return LearningReconciliation(active: match.active.filter { known.contains($0.cardID) },
            suspended: match.suspended, unresolved: match.unresolved + new.map(\.prompt))
    }

    func candidates(for match: LearningReconciliation) -> [LearningBinding] {
        previous.filter { paused.contains($0.cardID) } + match.suspended
    }

    func resolved(using match: LearningReconciliation? = nil) throws -> (active: [LearningBinding], suspended: [LearningBinding]) {
        let result = match ?? self.result
        var active = result.active
        let candidates = candidates(for: result)
        var available = Set(candidates.map(\.cardID))
        for (index, prompt) in result.unresolved.enumerated() {
            switch decisions[index] {
            case .fresh: active.append(LearningBinding(prompt: prompt))
            case .attach(let id):
                guard available.remove(id) != nil else { throw RecallStore.Failure.changed }
                active.append(LearningBinding(cardID: id, prompt: prompt))
            case nil: throw RecallStore.Failure.changed
            }
        }
        return (active, candidates.filter { available.contains($0.cardID) })
    }
}

extension RecallStore {
    private func outlineNote(_ source: RecallSource) throws -> NoteRecord {
        guard let sources, canDetach(source), case .present(let note) = sources.notes.noteState(id: source.id),
              note.kind == .free, !note.isLocked, !sources.notes.isPrivate(note),
              !ChatRegistry.containsCredential(note.text) else { throw Failure.sourceUnavailable }
        return note
    }

    func outline(noteID: UUID) throws -> LearningOutlineDraft {
        let source = try RecallSource(kind: .note, id: noteID)
        let note = try outlineNote(source)
        let cards = try RecallStorage(context).library.cards.filter { $0.source == source && $0.learning?.prompt != nil }
        let previous = cards.compactMap { card in
            card.learning?.prompt.map { LearningBinding(cardID: card.id, prompt: $0) }
        }
        var blocks = LearningOutline.blocks(markdown: note.text)
        let document = try note.learningData.map { try JSONDecoder().decode(LearningDocument.self, from: $0) }
        let identified = try document?.restore(in: &blocks, text: note.text) ?? previous.isEmpty
        return LearningOutlineDraft(source: source, original: note.text, metadata: note.learningData,
            previous: previous, paused: Set(cards.filter(\.suspended).map(\.id)), deckID: document?.deckID ?? cards.first?.deckID ?? UUID(),
            mode: identified ? .identified : .external, blocks: blocks, folded: Set(document?.folded ?? []), taskID: document?.taskID)
    }

    /// Only run after an explicit edit in Notes, once the final text is committed.
    /// Ambiguous replacements stay hidden from practice until the user resolves them.
    func updateLearningDocument(_ id: UUID) throws {
        guard let sources, sources.settings.recallModuleEnabled, sources.settings.notesModuleEnabled != false,
              let note = sources.notes.note(id: id), note.kindRaw == NoteKind.free.rawValue,
              !note.isLocked, !sources.notes.isPrivate(note), !note.text.isEmpty else { return }
        if note.learningData == nil {
            guard let folderID = note.folderID else { return }
            let choices = LearningFolders.choices(sources.notes.folders())
            let enrolled = NoteFolderRules.subtreeIDs(of: choices.filter(\.marked).map(\.id),
                                                       in: choices.map { $0.node.folder })
            guard enrolled.contains(folderID) else { return }
        } else if !LearningDocument.needsReview(note.learningData, text: note.text) { return }
        var draft = try outline(noteID: id)
        guard LearningOutline.canExpand(draft.blocks) else { throw LearningArchive.ReadError.limitExceeded }
        let result = draft.result
        guard draft.hasContent, draft.paused.isEmpty, result.suspended.isEmpty,
              !result.active.isEmpty || !result.unresolved.isEmpty else { return }
        // Every old card was matched exactly once. Only additions remain.
        for index in result.unresolved.indices { draft.decisions[index] = .fresh }
        try saveOutline(draft)
    }

    func saveOutline(_ draft: LearningOutlineDraft, taskAvailable: (TaskID) -> Bool = { _ in false }) throws {
        let note = try outlineNote(draft.source)
        guard LearningOutline.canExpand(draft.blocks) else { throw LearningArchive.ReadError.limitExceeded }
        let text = LearningOutline.markdown(draft.blocks)
        guard draft.hasContent, note.text.utf8.elementsEqual(draft.original.utf8), note.learningData == draft.metadata,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !ChatRegistry.containsCredential(text), Set(draft.blocks.map(\.id)).count == draft.blocks.count,
              draft.blocks.allSatisfy({ !$0.text.contains(where: \.isNewline) }) else { throw Failure.changed }
        let current = try RecallStorage(context)
        let cards = current.library.cards.filter { $0.source == draft.source && $0.learning?.prompt != nil }
        let bindings = cards.compactMap { card in
            card.learning?.prompt.map { LearningBinding(cardID: card.id, prompt: $0) }
        }
        guard bindings == draft.previous, Set(cards.filter(\.suspended).map(\.id)) == draft.paused else { throw Failure.changed }
        var next = current.archive
        let resolved = try draft.resolved()
        var lines = draft.blocks
        let positions = Dictionary(uniqueKeysWithValues: lines.indices.map { (lines[$0].id, $0) })
        for binding in resolved.active {
            let prompt = binding.prompt
            if let offset = prompt.gapUTF16Offset, let index = positions[prompt.blockID] {
                lines[index].gapIDsByUTF16Offset[offset] = prompt.gapID ?? UUID()
            }
        }
        let final = LearningOutline.parse(lines)
        guard final.count == resolved.active.count else { throw Failure.changed }
        struct Key: Hashable {
            let block: UUID
            let direction: LearningPrompt.Direction
            let offset: Int?
            init(_ prompt: LearningPrompt) {
                block = prompt.blockID
                direction = prompt.direction
                offset = prompt.gapUTF16Offset
            }
        }
        let active = Dictionary(uniqueKeysWithValues: resolved.active.map { (Key($0.prompt), $0.cardID) })
        var additions = RecallLibrary()
        let existingDeck = current.library.decks.contains { $0.id == draft.deckID }
        if !final.isEmpty && !existingDeck {
            try additions.addDeck(id: draft.deckID, name: String(localized: "Karten aus Notizen"), folderID: note.folderID)
            try next.append(additions)
        }
        var position = next.cards.map(\.position).max() ?? -1
        let indices = Dictionary(uniqueKeysWithValues: next.cards.indices.map { (next.cards[$0].id, $0) })
        let defaults = LearningPreferences()
        func apply(_ prompt: LearningPrompt, id: UUID, suspended: Bool) throws {
            let old = current.library.card(id: id)
            var learning = old?.learning ?? defaults.newCard
            learning.prompt = prompt
            learning.suspended = suspended
            if let index = indices[id], let old {
                guard old.source == draft.source, old.learning?.prompt != nil else { throw Failure.changed }
                next.cards[index] = try RecallCardBackup(id: id, position: next.cards[index].position,
                    deckID: old.deckID, front: prompt.front, back: prompt.back, source: draft.source,
                    reviews: old.reviews, learning: learning)
            } else {
                guard position < Int.max - 1 else { throw Failure.changed }
                position += 1
                next.cards.append(try RecallCardBackup(id: id, position: position, deckID: draft.deckID,
                    front: prompt.front, back: prompt.back, source: draft.source, reviews: [], learning: learning))
            }
        }
        for prompt in final {
            guard let id = active[Key(prompt)] else { throw Failure.changed }
            try apply(prompt, id: id, suspended: false)
        }
        for item in resolved.suspended { try apply(item.prompt, id: item.cardID, suspended: true) }
        let stored = try draft.metadata.map { try JSONDecoder().decode(LearningDocument.self, from: $0) }
        if let id = draft.taskID, id != stored?.taskID, !taskAvailable(id) { throw Failure.sourceUnavailable }
        let document = LearningDocument(digest: CloudSnapshot.digest(Data(text.utf8)), deckID: draft.deckID,
            lines: lines.map { .init(id: $0.id, gaps: $0.gapIDsByUTF16Offset) },
            folded: draft.folded.filter { positions[$0] != nil }.sorted { $0.uuidString < $1.uuidString }, pdfSource: stored?.pdfSource, taskID: draft.taskID)
        guard document.validIdentity(for: text) else { throw Failure.changed }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(document)
        let files = sources?.notes.attachments
        var staged: [NoteAttachmentRecord] = []
        do {
            if !draft.pendingImages.isEmpty {
                guard let files, files.context === context else { throw Failure.sourceUnavailable }
                let referenced = MarkdownText.attachmentIDs(in: text)
                for (id, jpeg) in draft.pendingImages where referenced.contains(id) {
                    let record = NoteAttachmentRecord(id: id, noteID: note.id, fileName: "Image.jpg",
                                                      typeIdentifier: "public.jpeg", byteCount: jpeg.count)
                    let url = files.fileURL(for: record)
                    guard files.record(id: id) == nil, !FileManager.default.fileExists(atPath: url.path),
                          (1...NoteAttachmentStore.maximumFileBytes).contains(jpeg.count) else { throw Failure.changed }
                    try files.write(jpeg, for: record)
                    staged.append(record)
                }
            }
            try current.save(next) {
                for record in staged { context.insert(record) }
                if note.text != text { note.updatedAt = .now }
                note.text = text
                note.learningData = data
            }
        } catch {
            if let files { files.removeFiles(at: staged.map { files.fileURL(for: $0) }) }
            throw error
        }
        if !staged.isEmpty { files?.cloudFilesDidChange() }
        sources?.notes.noteExternalInsert()
        noteExternalChange()
    }
}
