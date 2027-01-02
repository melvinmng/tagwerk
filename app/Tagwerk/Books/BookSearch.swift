import Foundation
import TagwerkCore

struct BookSearchResult: Identifiable {
    enum Status { case active, paused, finished }

    let id: String
    let title: String
    let status: Status
    let titleHit: BookSearchItem?
    let chapters: [BookSearchItem]

    static func matches(in books: [ReadingBook], activeIDs: Set<String>, query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        return books.compactMap { book in
            let items = book.searchItems
            let titleHit = items.first.flatMap { $0.title.localizedStandardContains(term) ? $0 : nil }
            let chapters = items.dropFirst().filter { $0.title.localizedStandardContains(term) }
            guard titleHit != nil || !chapters.isEmpty else { return nil }
            let status: Status = book.position.read >= book.last ? .finished : (activeIDs.contains(book.id) ? .active : .paused)
            return Self(id: book.id, title: book.title, status: status, titleHit: titleHit, chapters: chapters)
        }
    }
}

extension ReadingBook {
    var searchItems: [BookSearchItem] {
        guard let ranges = schedule?.chapters, let first = ranges.first else { return [] }
        let whole = BookSearchItem(bookID: id, bookTitle: title, pages: first.lowerBound...last)
        return [whole] + zip(chapters, ranges).map { chapter, pages in
            BookSearchItem(bookID: id, bookTitle: title, chapterID: chapter.id, chapterTitle: chapter.title, pages: pages)
        }
    }
}
