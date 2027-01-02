import Foundation
import TagwerkCore

/// Only portable metadata belongs in the encrypted archive. Assets, account identifiers,
/// pending uploads and conflict baselines stay with the library on each device.
struct ReadingLibraryBackup: Codable, Equatable, Sendable {
    let version: Int
    let books: [ReadingBook]
    let activeIDs: [String]

    enum Failure: Error {
        case invalidMetadata
        case unsupportedVersion
    }

    init(books: [ReadingBook], activeIDs: Set<String>) throws {
        version = 1
        self.books = books.sorted { $0.id < $1.id }
        self.activeIDs = activeIDs.sorted()
        try validate()
    }

    func validate() throws {
        guard version == 1 else { throw Failure.unsupportedVersion }
        let ids = Set(books.map(\.id))
        guard ids.count == books.count, Set(activeIDs).count == activeIDs.count,
              ids.isSuperset(of: activeIDs), books.allSatisfy(Self.isValid) else {
            throw Failure.invalidMetadata
        }
    }

    private static func isValid(_ book: ReadingBook) -> Bool {
        guard book.valid, book.id.utf8.count == 64, book.id == book.id.lowercased(),
              Set(book.chapters.map(\.id)).count == book.chapters.count,
              let start = book.chapters.first?.start, !book.canUndo || !book.history.isEmpty else { return false }
        let validPages = (start - 1)...book.last
        func validPosition(_ value: ReadingBook.Position) -> Bool {
            validPages.contains(value.read) && value.budget > 0 && value.minutesPerPage > 0 &&
                validDay(value.next) && (value.action.map(validDay) ?? true)
        }
        return validPosition(book.position) && book.history.allSatisfy(validPosition)
    }

    private static func validDay(_ day: PlanDay) -> Bool {
        guard (1...9999).contains(day.year), (1...12).contains(day.month), (1...31).contains(day.day) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return PlanDay(date: day.startDate(in: calendar), calendar: calendar) == day
    }
}
