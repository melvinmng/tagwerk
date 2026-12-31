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
        private var folders: (all: [UUID: NoteFolderInfo], privateIDs: Set<UUID>)?
        private var bookIndex: [UUID: [ReadingBook]]?
        private var checkedBooks = Set<UUID>()
        private var readableBooks: [UUID: ReadingBook] = [:]
        private var visibleNotes: [UUID: Bool] = [:]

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
            guard settings.notesModuleEnabled != false, case .present(let note) = sources.notes.noteState(id: id),
                  note.deletedAt == nil else { return false }
            let bibleEnabled = settings.bibleStudyModuleEnabled ?? (settings.bibleStudyOffer != .never)
            if note.kind == .journal && settings.journalModuleEnabled == false { return false }
            if note.kind == .bibleStudy && !bibleEnabled { return false }
            if folders == nil {
                let rows = try sources.notes.context.fetch(FetchDescriptor<NoteFolderRecord>())
                let info = rows.map(\.info)
                let index = Dictionary(info.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                guard index.count == info.count else { return false }
                folders = (index, NoteFolderRules.privateFolderIDs(in: info))
            }
            guard let folders else { return false }
            var parent = note.folderID
            var visited = Set<UUID>()
            while let id = parent {
                guard visited.insert(id).inserted, let folder = folders.all[id] else { return false }
                if folder.role == .recipes && settings.shoppingModuleEnabled == false { return false }
                if folder.role == .journal && settings.journalModuleEnabled == false { return false }
                if folder.role == .bibleStudy && !bibleEnabled { return false }
                parent = folder.parentID
            }
            let lock = sources.lock
            guard !lock.isConcealed(note, privateFolderIDs: folders.privateIDs),
                  !NoteProtection.holdsBack(isLocked: note.isLocked, isSessionOpen: lock.isUnlocked, settings: lock.protection)
            else { return false }
            return !exporting || NoteFolderRules.mayLeaveDevice(kind: note.kind, folderID: note.folderID,
                                                                privateFolderIDs: folders.privateIDs, isLocked: note.isLocked)
        }

        func requireAccess(_ source: RecallSource?) throws {
            if let source, try target(source) == nil { throw RecallStore.Failure.sourceUnavailable }
        }
    }
}
