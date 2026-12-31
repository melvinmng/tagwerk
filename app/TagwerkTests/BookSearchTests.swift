import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct BookSearchTests {
    private func book(_ id: String, read: Int) -> ReadingBook {
        ReadingBook(id: String(repeating: id, count: 64), title: "Die Küste", pages: 45, last: 32,
                    chapters: [.init(title: "Ankunft", start: 5), .init(title: "Küste bei Nacht", start: 12),
                               .init(title: "Rückkehr", start: 31), .init(title: "Ankunft", start: 32)],
                    position: .init(read: read, next: PlanDay(year: 2026, month: 12, day: 31)))
    }

    @Test func globalTargetsIncludeThePlannedRangeAndKeepRepeatedChapterNamesDistinct() {
        var finished = book("a", read: 32)
        let items = finished.searchItems
        #expect(items.map(\.pages) == [5...32, 5...11, 12...30, 31...31, 32...32])
        #expect(items.compactMap(\.chapterID) == finished.chapters.map(\.id))
        #expect(Set(items.map(\.id)).count == items.count)
        finished.chapters[1].start = 14
        #expect(!finished.searchItems.contains(items[1]))
        #expect(finished.searchItems.contains(items[4]))
    }

    @Test func findsEveryStatusWithoutChangingThePlan() {
        var active = book("a", read: 8)
        active.change { $0.read = 10 }
        let books = [active, book("b", read: 21), book("c", read: 32)]
        let before = books
        let results = BookSearchResult.matches(in: books, activeID: active.id, query: "  DIE \n")
        #expect(results.map(\.id) == books.map(\.id))
        #expect(results.map(\.status) == [.active, .paused, .finished])
        #expect(results.allSatisfy { $0.titlePages == 5...32 && $0.chapters.isEmpty })
        #expect(books == before)
    }

    @Test func chapterHitsUseInclusiveScheduleEvenForReadAndSinglePages() throws {
        let finished = book("a", read: 32)
        let hits = BookSearchResult.matches(in: [finished], activeID: finished.id, query: "kunft")
        let result = try #require(hits.first)
        #expect(result.status == .finished)
        #expect(result.titlePages == nil)
        #expect(result.chapters.map(\.pages) == [5...11, 32...32])
    }

    @Test func groupsOverlappingTitleAndChapterHits() throws {
        let hits = BookSearchResult.matches(in: [book("a", read: 10)], activeID: nil, query: "KÜSTE")
        #expect(hits.count == 1)
        let result = try #require(hits.first)
        #expect(result.titlePages == 5...32)
        #expect(result.chapters.map(\.title) == ["Küste bei Nacht"])
        #expect(result.chapters.map(\.pages) == [12...30])
    }

    @Test func ignoresBlankQueriesAndUnrelatedMetadata() {
        let books = [book("a", read: 10)]
        for term in ["", " \n", "2026", "aaaaaaaa", "Atlantis"] {
            #expect(BookSearchResult.matches(in: books, activeID: nil, query: term).isEmpty)
        }
    }
}
