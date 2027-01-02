import Foundation
import TagwerkCore

struct BookSearchResult: Identifiable {
    enum Status { case active, paused, finished }

    struct Chapter: Identifiable {
        let title: String
        let pages: ClosedRange<Int>
        var id: Int { pages.lowerBound }
    }

    let id: String
    let title: String
    let status: Status
    let titlePages: ClosedRange<Int>?
    let chapters: [Chapter]

    static func matches(in books: [ReadingBook], activeID: String?, query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        return books.compactMap { book in
            guard let ranges = book.schedule?.chapters, let first = ranges.first else { return nil }
            let titleMatches = book.title.localizedStandardContains(term)
            let chapters = zip(book.chapters, ranges).compactMap { chapter, pages -> Chapter? in
                guard chapter.title.localizedStandardContains(term) else { return nil }
                return Chapter(title: chapter.title, pages: pages)
            }
            guard titleMatches || !chapters.isEmpty else { return nil }
            let status: Status = book.position.read >= book.last ? .finished : (book.id == activeID ? .active : .paused)
            return Self(id: book.id, title: book.title, status: status,
                        titlePages: titleMatches ? first.lowerBound...book.last : nil, chapters: chapters)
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
