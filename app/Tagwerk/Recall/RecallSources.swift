import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import SwiftData
import TagwerkCore

enum RecallTarget: Equatable {
    case note(UUID)
    case book(id: String, page: Int?)
}

extension ReadingBook {
    /// The PDF digest is stable across installs, title changes and restores. No title or path leaves the library.
    var recallID: UUID {
        CloudSnapshot.digest(Data(id.utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    func recallSource(page: Int? = nil) throws -> RecallSource {
        if let page, page > pages { throw RecallLibraryError.invalidPage }
        return try RecallSource(kind: .book, id: recallID, page: page)
    }
}

/// Re-evaluate access for each operation. Never copy text, a title or a file URL from a source.
@MainActor
struct RecallSources {
    let notes: NoteStore
    let lock: NoteLock
    let books: BookLibrary
    let settings: AppSettings

    /// Reuse folder checks and PDF permission checks only within one synchronous operation.
    @MainActor
    final class Lookup {
        private let sources: RecallSources?
        private let exporting: Bool
        private var folders: [UUID: [NoteFolderRecord]]?
        private var bookIndex: [UUID: [ReadingBook]]?
        private var checkedBooks = Set<UUID>()
        private var readableBooks: [UUID: ReadingBook] = [:]
        private var visibleNotes: [UUID: Bool] = [:]
        private var shareableNotes: [UUID: NoteRecord] = [:]
        private var verifiedImages: [UUID: LearningImage] = [:]
        private var prompts: [UUID: [UUID: [LearningPrompt]]] = [:]

        init(_ sources: RecallSources?, exporting: Bool = false) {
            self.sources = sources
            self.exporting = exporting
        }

        func target(_ source: RecallSource) throws -> RecallTarget? {
            guard let sources, sources.settings.recallModuleEnabled else { return nil }
            switch source.kind {
            case .note:
                if visibleNotes[source.id] == nil {
                    visibleNotes[source.id] = try canReadNote(source.id, in: sources)
                }
                return visibleNotes[source.id] == true ? .note(source.id) : nil
            case .book:
                guard sources.settings.booksModuleEnabled else { return nil }
                if checkedBooks.insert(source.id).inserted {
                    let books = sources.books
                    if bookIndex == nil {
                        bookIndex = Dictionary(grouping: try books.snapshot().books.values, by: \.recallID)
                    }
                    if let matches = bookIndex?[source.id], matches.count == 1, let book = matches.first,
                       book.valid, books.stored(book.id),
                       (try? BookPDF.accessiblePageCount(books.file(book.id))) == book.pages {
                        readableBooks[source.id] = book
                    }
                }
                guard let book = readableBooks[source.id], source.page.map({ $0 <= book.pages }) ?? true else { return nil }
                return .book(id: book.id, page: source.page)
            }
        }

        private func canReadNote(_ id: UUID, in sources: RecallSources) throws -> Bool {
            let settings = sources.settings
            guard settings.notesModuleEnabled != false else { return false }
            _ = sources.notes.revision
            let context = sources.notes.context
            var request = FetchDescriptor<NoteRecord>(predicate: #Predicate { $0.id == id })
            request.fetchLimit = 2
            let matches = try context.fetch(request)
            guard matches.count == 1, let note = matches.first, note.deletedAt == nil,
                  let kind = NoteKind(rawValue: note.kindRaw) else { return false }

            let bibleEnabled = settings.bibleStudyModuleEnabled ?? (settings.bibleStudyOffer != .never)
            if kind == .journal && settings.journalModuleEnabled == false { return false }
            if kind == .bibleStudy && !bibleEnabled { return false }

            // Only a unique, complete chain of known roles can establish access to this note.
            var privateIDs = Set<UUID>()
            if let leaf = note.folderID {
                if folders == nil {
                    let rows = try context.fetch(FetchDescriptor<NoteFolderRecord>())
                    folders = Dictionary(grouping: rows, by: \.id)
                }
                var seen = Set<UUID>()
                var next = note.folderID
                while let folderID = next {
                    guard seen.insert(folderID).inserted, let rows = folders?[folderID], rows.count == 1,
                          let folder = rows.first, folder.roleRaw == nil || folder.role != nil else { return false }
                    if folder.role == .recipes && settings.shoppingModuleEnabled == false { return false }
                    if folder.role == .journal && settings.journalModuleEnabled == false { return false }
                    if folder.role == .bibleStudy && !bibleEnabled { return false }
                    if folder.role?.isPrivate == true { privateIDs.insert(leaf) }
                    next = folder.parentID
                }
            }
            let lock = sources.lock
            guard !lock.isConcealed(note, privateFolderIDs: privateIDs),
                  !NoteProtection.holdsBack(isLocked: note.isLocked, isSessionOpen: lock.isUnlocked, settings: lock.protection)
            else { return false }
            if NoteFolderRules.mayLeaveDevice(kind: kind, folderID: note.folderID,
                                               privateFolderIDs: privateIDs, isLocked: note.isLocked) {
                shareableNotes[id] = note
            }
            return !exporting || shareableNotes[id] != nil
        }

        /// A regular Markdown edit or an independent sync can leave an older card snapshot behind.
        /// Hide stale prompts until the note owner reconciles them in the outline editor.
        func isCurrent(_ card: RecallCard) throws -> Bool {
            guard let source = card.source else { return true }
            guard try target(source) != nil else { return false }
            if let value = card.learning?.occlusion {
                let selection = LearningImage(source: source, attachmentID: value.attachmentID, digest: value.digest)
                if verifiedImages[value.attachmentID] == selection { return true }
                guard let data = try? imageData(source, id: value.attachmentID),
                      CloudSnapshot.digest(data) == value.digest else { return false }
                verifiedImages[value.attachmentID] = selection
                return true
            }
            guard let prompt = card.learning?.prompt else { return true }
            guard let sources else { return false }
            if card.suspended {
                guard let note = sources.notes.note(id: source.id) else { return false }
                return !exporting && !note.isLocked && !sources.notes.isPrivate(note)
            }
            if prompts[source.id] == nil {
                guard let note = sources.notes.note(id: source.id), let data = note.learningData,
                      !note.isLocked, !sources.notes.isPrivate(note) else { return false }
                let document = try JSONDecoder().decode(LearningDocument.self, from: data)
                var blocks = LearningOutline.blocks(markdown: note.text)
                guard try document.restore(in: &blocks, text: note.text), LearningOutline.canExpand(blocks) else {
                    prompts[source.id] = [:]
                    return false
                }
                prompts[source.id] = Dictionary(grouping: LearningOutline.parse(blocks), by: \.blockID)
            }
            return prompts[source.id]?[prompt.blockID]?.contains(prompt) == true
        }

        func requireAccess(to card: RecallCard) throws {
            if card.learning?.occlusion != nil {
                guard try isCurrent(card) else { throw RecallStore.Failure.sourceUnavailable }
            } else {
                try requireAccess(card.source)
            }
        }

        func requireAccess(_ source: RecallSource?) throws {
            if let source, try target(source) == nil { throw RecallStore.Failure.sourceUnavailable }
        }
    }
}

/// Only the reference and the digest survive the selection operation. Never retain a file URL or thumbnail.
struct LearningImage: Equatable {
    let source: RecallSource
    let attachmentID: UUID
    let digest: Data
}

extension RecallSources.Lookup {
    struct Choice: Identifiable {
        let id: UUID
        let name: String
    }

    private func imageSource(_ source: RecallSource) throws -> (NoteAttachmentStore, NoteRecord) {
        guard source.kind == .note, source.page == nil, try target(source) != nil,
              let note = shareableNotes[source.id], let sources,
              let files = sources.notes.attachments, files.context === sources.notes.context else {
            throw RecallStore.Failure.sourceUnavailable
        }
        _ = files.revision
        return (files, note)
    }

    private func imageRecord(_ id: UUID, owner: UUID, files: NoteAttachmentStore) throws -> NoteAttachmentRecord? {
        var request = FetchDescriptor<NoteAttachmentRecord>(predicate: #Predicate { $0.id == id })
        request.fetchLimit = 2
        let matches = try files.context.fetch(request)
        guard matches.count == 1, let record = matches.first, record.noteID == owner, !record.isCompanion,
              record.roleRaw.isEmpty || record.roleRaw == NoteAttachmentStore.Role.drawing.rawValue,
              UTType(record.typeIdentifier)?.conforms(to: .image) == true else { return nil }
        return record
    }

    func images(in noteID: UUID) throws -> [Choice] {
        let (files, note) = try imageSource(RecallSource(kind: .note, id: noteID))
        var seen = Set<UUID>()
        return try MarkdownText.attachmentReferences(in: note.text).compactMap { id in
            guard seen.insert(id).inserted, let file = try imageRecord(id, owner: noteID, files: files) else { return nil }
            return Choice(id: id, name: file.fileName)
        }
    }

    private func imageData(_ source: RecallSource, id: UUID) throws -> Data {
        let (files, note) = try imageSource(source)
        guard MarkdownText.attachmentIDs(in: note.text).contains(id),
              let record = try imageRecord(id, owner: note.id, files: files),
              (1...NoteAttachmentStore.maximumFileBytes).contains(record.byteCount),
              let data = files.data(for: id), data.count == record.byteCount,
              let input = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(input), UTType(type as String)?.conforms(to: .image) == true,
              CGImageSourceGetCount(input) > 0 else { throw RecallStore.Failure.sourceUnavailable }
        return data
    }

    func selectImage(noteID: UUID, attachmentID: UUID) throws -> LearningImage {
        let source = try RecallSource(kind: .note, id: noteID)
        let data = try imageData(source, id: attachmentID)
        return LearningImage(source: source, attachmentID: attachmentID, digest: CloudSnapshot.digest(data))
    }

    /// Decode exactly the bytes that were verified, applying the same orientation for drawing and study.
    func image(_ selection: LearningImage, edge: CGFloat = NoteAttachmentStore.maximumImageEdge) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: edge
        ]
        guard let data = try? imageData(selection.source, id: selection.attachmentID),
              CloudSnapshot.digest(data) == selection.digest,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
