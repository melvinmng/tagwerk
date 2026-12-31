import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct RecallPrefillTests {
    @Test func noteUsesPlainTextAndPreservesBody() throws {
        let markdown = "# Orbit\n\n**Mars**\n[Moon](https://example.test)\n![Scan](attachment:\(UUID()))"
        let sides = try #require(RecallPrefill.note(markdown))
        #expect(sides.front == "Orbit")
        #expect(sides.back == "Mars\nMoon")
        #expect(RecallPrefill.note("Single line")?.front == "")
        #expect(RecallPrefill.note("Single line")?.back == "Single line")
        #expect(RecallPrefill.note("![Scan](attachment:\(UUID()))") == nil)
        #expect(RecallPrefill.note("attachment:\(UUID())") == nil)
    }

    @Test func bookDraftIgnoresOnlyBookmarkChanges() {
        let day = PlanDay(year: 2028, month: 2, day: 29)
        let book = ReadingBook(id: String(repeating: "a", count: 64), title: "Island", pages: 24, last: 24,
                               chapters: [.init(title: "Coast", start: 1)], position: .init(read: 0, next: day))
        let excerpt = BookExcerpt(book: book, pages: 1...8)
        var current = book
        current.lastViewedPage = 2
        #expect(excerpt.matchesBook(current))
        #expect(!excerpt.matchesBook(nil))
        current.chapters[0].title = "Shore"
        #expect(!excerpt.matchesBook(current))
        current = book
        current.position.read = 8
        #expect(!excerpt.matchesBook(current))
    }

    @Test func optionalPagePreservesBookIdentity() throws {
        let id = UUID()
        let source = try RecallSource(kind: .book, id: id, page: 17)
        #expect(try RecallPrefill.reference(source, includePage: true) == source)
        let book = try RecallPrefill.reference(source, includePage: false)
        #expect(book.kind == .book && book.id == id && book.page == nil)
        let note = try RecallSource(kind: .note, id: UUID())
        #expect(try RecallPrefill.reference(note, includePage: false) == note)
    }
}
