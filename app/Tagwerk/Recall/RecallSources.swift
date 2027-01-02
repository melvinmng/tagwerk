import Foundation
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
            return !exporting || NoteFolderRules.mayLeaveDevice(kind: kind, folderID: note.folderID,
                                                                privateFolderIDs: privateIDs, isLocked: note.isLocked)
        }

        /// A regular Markdown edit or an independent sync can leave an older card snapshot behind.
        /// Hide stale prompts until the note owner reconciles them in the outline editor.
        func isCurrent(_ card: RecallCard) throws -> Bool {
            guard let source = card.source else { return true }
            guard try target(source) != nil else { return false }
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
                guard try document.restore(in: &blocks, text: note.text) else { return false }
                prompts[source.id] = Dictionary(grouping: LearningOutline.parse(blocks), by: \.blockID)
            }
            return prompts[source.id]?[prompt.blockID]?.contains(prompt) == true
        }

        func requireAccess(_ source: RecallSource?) throws {
            if let source, try target(source) == nil { throw RecallStore.Failure.sourceUnavailable }
        }
    }
}
