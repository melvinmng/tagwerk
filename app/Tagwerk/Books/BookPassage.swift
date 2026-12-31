import CryptoKit
import Foundation
import SwiftData
import TagwerkCore

/// The text the reader actually selected, never the surrounding page or an existing note.
struct BookPassage: Equatable {
    let text: String
    let pages: ClosedRange<Int>

    init?(text: String, pages: ClosedRange<Int>) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, pages.lowerBound > 0 else { return nil }
        self.text = trimmed
        self.pages = pages
    }

    var reference: String {
        pages.count == 1 ? String(localized: "Seite \(pages.lowerBound)") : bookPages(pages)
    }

    var taskTitle: String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120))
    }

    @MainActor
    func taskNotes(in book: ReadingBook) -> String? {
        guard pages.upperBound <= book.pages, !ChatRegistry.containsCredential(text),
              !ChatRegistry.containsCredential(book.title) else { return nil }
        let source = book.title + " · " + reference
        return text == taskTitle ? source : text + "\n\n" + source
    }

    /// Keep a PDF's markup literal in the Markdown editor and in plain-text search.
    static func literal(_ text: String) -> String {
        text.unicodeScalars.reduce(into: "") { result, scalar in
            if "\\[]<>&*_`~|#+-.)=".unicodeScalars.contains(scalar) {
                result += "&#\(scalar.value);"
            } else {
                result.unicodeScalars.append(scalar)
            }
        }
    }

    var quote: String {
        let lines = Self.literal(text).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        return reference + "\n\n> " + lines.joined(separator: "\n> ")
    }
}

extension ReadingBook {
    var noteKey: String { "pdf/" + id }

    /// Two offline devices creating the first quote must address the same cloud row.
    var noteID: UUID {
        let digest = SHA256.hash(data: Data(noteKey.utf8))
        return digest.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

extension NoteStore {
    /// A failed read, a locked or trashed note and a private folder must never produce a second, public copy.
    func appendQuote(_ passage: BookPassage, to book: ReadingBook) -> UUID? {
        guard passage.pages.upperBound <= book.pages else { return nil }
        flushPendingEdits()
        let quote = passage.quote
        guard MarkdownText.attachmentIDs(in: quote).isEmpty else { return nil }
        switch noteState(id: book.noteID) {
        case .unreadable:
            return nil
        case .present(let note):
            guard note.bookKey == book.noteKey, note.kindRaw == NoteKind.free.rawValue,
                  note.deletedAt == nil, !note.isLocked, !isPrivate(note) else { return nil }
            if let folderID = note.folderID, folder(id: folderID) == nil { return nil }
            let previous = (note.text, note.updatedAt)
            note.text += "\n\n" + quote
            note.updatedAt = now()
            guard save(affectsHabits: false) else {
                (note.text, note.updatedAt) = previous
                return nil
            }
            return note.id
        case .absent:
            let title = BookPassage.literal(book.title.split(whereSeparator: \.isNewline).joined(separator: " "))
            guard MarkdownText.attachmentIDs(in: title).isEmpty else { return nil }
            let note = NoteRecord(text: title + "\n\n" + quote, now: now())
            note.id = book.noteID
            note.bookKey = book.noteKey
            context.insert(note)
            guard save(affectsHabits: false) else {
                context.delete(note)
                return nil
            }
            return note.id
        }
    }
}
