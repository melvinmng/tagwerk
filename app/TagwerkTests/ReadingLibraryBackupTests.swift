import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct ReadingLibraryBackupTests {
    private let day = PlanDay(year: 2028, month: 2, day: 29)

    private func book(_ character: String) -> ReadingBook {
        ReadingBook(id: String(repeating: character, count: 64), title: "Island", pages: 24, last: 22,
                    chapters: [.init(title: "Arrival", start: 2)], position: .init(read: 1, next: day))
    }

    @Test func portableMetadataRoundTripsMultiplePlansAndUndoHistory() throws {
        var first = book("a")
        first.recordSession(through: 8, on: day, calendar: .current)
        let second = book("b")
        let archived = book("c")
        let snapshot = try ReadingLibraryBackup(books: [archived, second, first], activeIDs: [second.id, first.id])
        let data = try JSONEncoder().encode(snapshot)
        let restored = try JSONDecoder().decode(ReadingLibraryBackup.self, from: data)
        try restored.validate()
        #expect(restored.books == [first, second, archived])
        #expect(restored.activeIDs == [first.id, second.id])
        var copy = try #require(restored.books.first)
        copy.undo()
        #expect(copy.position.read == 1)
        let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(fields.keys) == ["version", "books", "activeIDs"])
    }

    @Test func rejectsInvalidIDsPositionsAndHistoriesBeforeRestore() throws {
        let first = book("a")
        #expect(throws: ReadingLibraryBackup.Failure.invalidMetadata) {
            try ReadingLibraryBackup(books: [first, first], activeIDs: [])
        }
        #expect(throws: ReadingLibraryBackup.Failure.invalidMetadata) {
            try ReadingLibraryBackup(books: [first], activeIDs: [book("b").id])
        }
        let corruptions: [(inout ReadingBook) -> Void] = [
            { $0.position.read = 0 },
            { $0.position.read = 23 },
            { $0.position.next.day = 30 },
            { $0.position.action = PlanDay(year: 2027, month: 2, day: 29) },
            { $0.history = [$0.position]; $0.history[0].budget = 0 },
            { $0.history = [$0.position]; $0.history[0].minutesPerPage = -1 },
            { $0.canUndo = true }
        ]
        for change in corruptions {
            var invalid = first
            change(&invalid)
            #expect(throws: ReadingLibraryBackup.Failure.invalidMetadata) {
                try ReadingLibraryBackup(books: [invalid], activeIDs: [])
            }
        }
    }

    @Test func newerLibraryFormatIsNotTreatedAsAnEmptyLibrary() throws {
        let data = Data(#"{"version":2,"books":[],"activeIDs":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(ReadingLibraryBackup.self, from: data)
        #expect(throws: ReadingLibraryBackup.Failure.unsupportedVersion) { try decoded.validate() }
    }
}
