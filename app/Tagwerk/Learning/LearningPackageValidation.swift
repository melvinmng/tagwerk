import Foundation
import ImageIO
import TagwerkCore
import UniformTypeIdentifiers

@MainActor
extension LearningPackage {
    static func safe(_ text: String) -> Bool {
        let value = text.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: #"[\p{Cf}\u00AD]"#, with: "", options: .regularExpression)
        return !ChatRegistry.containsCredential(value)
            && value.range(of: #"(?i)\b(?:token|secret|pin|passcode)\s*[:=]"#, options: .regularExpression) == nil
            && !value.localizedCaseInsensitiveContains(HTMLSanitizer.imageScheme + ":")
    }

    /// Check decoded strings, including prompt source markup, breadcrumbs, OCR and provenance.
    /// Decoding only the known fields would allow unreviewed content in opaque data columns.
    static func checked<T: Codable>(_ type: T.Type, _ data: Data) throws -> T {
        let value = try JSONDecoder().decode(type, from: data)
        let object = try LearningImport.json(data)
        let expected = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        guard let fields = object as? NSDictionary, fields.isEqual(expected) else { throw Failure.invalid }
        return value
    }

    static func documentLinks(_ text: String) -> Set<UUID> {
        guard text.localizedCaseInsensitiveContains("tagwerk-note:") else { return [] }
        let links = text.matches(of: /(?i)tagwerk-note:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/)
        return Set(links.compactMap { UUID(uuidString: String($0.1)) })
    }

    static func safeFields(_ data: Data, notes: Set<UUID>) throws -> Bool {
        var pending = [try JSONSerialization.jsonObject(with: data)]
        while let value = pending.popLast() {
            if let fields = value as? [String: Any] { pending.append(contentsOf: fields.values) }
            else if let list = value as? [Any] { pending.append(contentsOf: list) }
            else if let string = value as? String {
                guard safe(string), documentLinks(string).isSubset(of: notes) else { return false }
            }
        }
        return true
    }

    static func safeNote(_ note: NoteBackup) -> Bool {
        if let key = note.bookKey {
            let id = CloudSnapshot.digest(Data(key.utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
            guard id == note.id, key.range(of: #"^pdf/[a-f0-9]{64}$"#, options: .regularExpression) != nil
            else { return false }
        }
        return note.kindRaw == NoteKind.free.rawValue && note.isLocked == false && note.deletedAt == nil
            && note.dayKey == nil && note.derivedActionCount >= 0
            && safe(note.text) && safe(note.importSourceID ?? "")
    }

    static func safeFile(_ file: NoteAttachmentBackup) -> Bool {
        guard safe(file.fileName), safe(file.recognizedText ?? ""), safe(file.typeIdentifier),
              LearningImport.validPath(file.fileName), !file.fileName.contains("/"),
              !["key", "pem", "p12", "pfx", "mobileprovision", "env", "kdbx"].contains(
                (file.fileName as NSString).pathExtension.lowercased()) else { return false }
        if let text = String(data: file.data, encoding: .utf8) { return safe(text) }
        if file.data.starts(with: [0xff, 0xfe]) || file.data.starts(with: [0xfe, 0xff]) {
            guard let text = String(data: file.data, encoding: .utf16) else { return false }
            return safe(text)
        }
        return true
    }

    static func goalAllowed(_ value: StudyGoalBackup, notes: Set<UUID>, folders: Set<UUID>,
                            decks: Set<UUID>, external: (StudySource) -> Bool) throws -> Bool {
        let goal = try value.archive().goal
        _ = try value.linkedLocalTaskIDs()
        guard try safeFields(value.payload, notes: notes) else { return false }
        if case .event(let event) = goal.exam, !event.title.isEmpty { return false }
        for scope in goal.scopes ?? [] {
            switch scope {
            case .folder(let id): if !folders.contains(id) { return false }
            case .note(let id): if !notes.contains(id) { return false }
            case .deck(let id): if !decks.contains(id) { return false }
            case .task(let id): if !external(.task(id)) { return false }
            case .book(let id, let chapter): if !external(.book(id: id, chapterID: chapter)) { return false }
            }
        }
        for unit in goal.units {
            for source in unit.sources {
                if case .note(let id) = source {
                    guard notes.contains(id) else { return false }
                } else if !external(source) { return false }
            }
        }
        return true
    }

    /// Parents must precede children, including for reverse-order journal removal.
    func validate() throws {
        let limits = LearningArchive.Limits()
        guard folders.count + notes.count + attachments.count + goals.count <= limits.maximumEntries,
              recall.cards.count <= 100_000, recall.decks.count <= limits.maximumEntries else {
            throw LearningArchive.ReadError.limitExceeded
        }
        var folderIDs = Set<UUID>()
        var names: [UUID?: Set<String>] = [:]
        for folder in folders {
            guard folder.roleRaw == nil, folder.parentID.map(folderIDs.contains) ?? true,
                  folderIDs.insert(folder.id).inserted, Self.safe(folder.name), folder.order < Int.max,
                  try NoteFolderRules.validatedName(folder.name, parentID: folder.parentID, in: []) == folder.name,
                  names[folder.parentID, default: []].insert(SearchText.fold(folder.name)).inserted
            else { throw Failure.invalid }
            if let data = folder.learningData {
                let marker = try Self.checked(LearningFolder.self, data)
                guard marker.version == 1 else { throw Failure.unsupportedVersion }
            }
        }
        var noteIDs = Set<UUID>()
        var links: [UUID: Set<UUID>] = [:]
        var prompts: [UUID: [UUID: [LearningPrompt]]] = [:]
        var lineIDs = Set<UUID>()
        for note in notes {
            guard noteIDs.insert(note.id).inserted, Self.safeNote(note),
                  note.folderID.map(folderIDs.contains) ?? true else { throw Failure.invalid }
            links[note.id] = MarkdownText.attachmentIDs(in: note.text)
            if let data = note.learningData {
                let document = try Self.checked(LearningDocument.self, data)
                guard document.version == 1 else { throw Failure.unsupportedVersion }
                if let task = document.taskID {
                    guard !task.rawValue.isEmpty, Self.safe(task.rawValue) else { throw Failure.invalid }
                }
                if let source = document.pdfSource {
                    guard source.kind == .book, source.page != nil else { throw Failure.invalid }
                }
                var blocks = LearningOutline.blocks(markdown: note.text)
                let ids = Set(document.lines.map(\.id))
                guard ids.isDisjoint(with: lineIDs), Set(document.folded).isSubset(of: ids),
                      Set(document.folded).count == document.folded.count,
                      try document.restore(in: &blocks, text: note.text) else { throw Failure.invalid }
                lineIDs.formUnion(ids)
                var budget = 16 * 1024 * 1024
                for block in blocks {
                    let size = block.text.utf8.count
                    guard size <= 32_768 else { throw LearningArchive.ReadError.limitExceeded }
                    budget -= (size + block.depth * 16) * (2 + block.text.utf8.count { $0 == 123 })
                    guard budget >= 0 else { throw LearningArchive.ReadError.limitExceeded }
                }
                prompts[note.id] = Dictionary(grouping: LearningOutline.parse(blocks), by: \.blockID)
            }
        }

        for note in notes {
            guard Self.documentLinks(note.text).isSubset(of: noteIDs) else { throw Failure.invalid }
        }
        var files: [UUID: NoteAttachmentBackup] = [:]
        for file in attachments {
            guard let id = file.noteID, noteIDs.contains(id), files.updateValue(file, forKey: file.id) == nil,
                  file.data.count <= NoteAttachmentStore.maximumFileBytes, (file.pageCount ?? 0) >= 0,
                  let role = NoteAttachmentStore.Role(rawValue: file.roleRaw ?? ""),
                  (role == .strokes) == (file.companionOfID != nil), Self.safeFile(file)
            else { throw Failure.invalid }
        }
        for file in attachments {
            if let parent = file.companionOfID {
                guard let image = files[parent], image.noteID == file.noteID,
                      image.roleRaw == NoteAttachmentStore.Role.drawing.rawValue else { throw Failure.invalid }
            }
        }
        for (owner, references) in links {
            for id in references {
                guard let file = files[id], file.noteID == owner, file.companionOfID == nil else { throw Failure.invalid }
            }
        }
        for deck in recall.decks {
            guard Self.safe(deck.name), deck.folderID.map(folderIDs.contains) ?? true else { throw Failure.invalid }
        }
        for card in recall.cards {
            let value = try Self.checked(RecallCardBackup.Content.self, card.content)
            guard try Self.safeFields(card.content, notes: noteIDs) else { throw Failure.invalid }
            if let mask = value.learning?.occlusion, mask.masks.count > 1024 { throw LearningArchive.ReadError.limitExceeded }
        }
        let library = try recall.library()
        var externalIDs = Set<String>()
        var verified: [UUID: Data] = [:]
        for card in library.cards {
            if let external = card.learning?.externalID, !externalIDs.insert(external).inserted { throw Failure.invalid }
            let owner = card.source.flatMap { $0.kind == .note ? $0.id : nil }
            if let owner {
                guard noteIDs.contains(owner), card.source?.page == nil else { throw Failure.invalid }
                if let prompt = card.learning?.prompt, !card.suspended {
                    guard prompts[owner]?[prompt.blockID]?.contains(prompt) == true else { throw Failure.invalid }
                }
            }
            for side in [card.front, card.back] {
                for id in MarkdownText.attachmentIDs(in: side) {
                    guard let owner, links[owner]?.contains(id) == true else { throw Failure.invalid }
                }
            }
            if let mask = card.learning?.occlusion {
                guard let owner, let image = files[mask.attachmentID], links[owner]?.contains(image.id) == true,
                      image.noteID == owner, image.companionOfID == nil,
                      image.roleRaw == nil || image.roleRaw == NoteAttachmentStore.Role.drawing.rawValue,
                      UTType(image.typeIdentifier)?.conforms(to: .image) == true else { throw Failure.invalid }
                if verified[image.id] == nil {
                    guard let input = CGImageSourceCreateWithData(image.data as CFData, nil),
                          let type = CGImageSourceGetType(input), UTType(type as String)?.conforms(to: .image) == true,
                          CGImageSourceGetCount(input) > 0 else { throw Failure.invalid }
                    verified[image.id] = CloudSnapshot.digest(image.data)
                }
                guard verified[image.id] == mask.digest else { throw Failure.integrity }
            }
        }
        try StudyGoalBackup.validate(goals)
        let decks = Set(recall.decks.map(\.id))
        for value in goals {
            _ = try Self.checked(StudyGoalArchive.self, value.payload)
            // Task and book identifiers are external references. A return import grants no access
            // and the live provider still resolves them before use.
            guard try Self.goalAllowed(value, notes: noteIDs, folders: folderIDs, decks: decks, external: { source in
                if case .book(let id, _) = source {
                    return id.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil
                }
                return true
            }) else { throw Failure.invalid }
        }
    }
}
