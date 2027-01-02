import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct ParallelBookPlanTests {
    private let day = PlanDay(year: 2026, month: 12, day: 31)
    private let calendar = Calendar(identifier: .gregorian)

    private struct LegacyLibrary: Encodable {
        let books: [String: ReadingBook]
        let active: String?
        let baseline: CloudRows = [:]
        let files: [String: UUID] = [:]
        let cleanup: Set<UUID> = []
    }

    private func install(_ name: String, in library: BookLibrary, offset: Int = 0) throws -> ReadingBook {
        let file = library.temporary()
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(name.utf8).write(to: file)
        let item = ReadingBook(id: try BookPDF.digest(file), title: name, pages: 24, last: 24,
                               chapters: [.init(title: "Chapter", start: 1)],
                               position: .init(read: 0, next: day.adding(days: offset, calendar: calendar)))
        try library.install(item, copy: file)
        return item
    }

    @Test(arguments: [true, false])
    func migratesSingleSelectionAndPreservesHistory(selected: Bool) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = BookLibrary(folder: folder)
        var first = try install("First", in: source)
        first.recordSession(through: 8, on: day, calendar: calendar)
        let second = try install("Second", in: source)
        let legacy = LegacyLibrary(books: [first.id: first, second.id: second], active: selected ? first.id : nil)
        let file = folder.appending(path: "library.plist")
        try PropertyListEncoder().encode(legacy).write(to: file)

        let library = BookLibrary(folder: folder)
        #expect(library.activeIDs == (selected ? Set([first.id]) : []))
        #expect(library.book(first.id) == first)
        #expect(library.stored(first.id) && library.stored(second.id))
        library.resume(second, on: day)
        let data = try Data(contentsOf: file)
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["active"] == nil)
        let ids = try #require(plist["activeIDs"] as? [String])
        #expect(Set(ids) == (selected ? [first.id, second.id] : [second.id]))
        let restored = BookLibrary(folder: folder)
        #expect(try restored.snapshot() == library.snapshot())
        #expect(restored.book(first.id) == first)
    }

    @Test func earliestLibraryWithoutChapterIDsOrCleanupHasStableIdentities() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = BookLibrary(folder: folder)
        let item = try install("Alpha", in: source)
        let file = folder.appending(path: "library.plist")
        let data = try PropertyListEncoder().encode(item)
        var record = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        record["chapters"] = [["title": "First", "start": 1, "inferred": false],
                              ["title": "Second", "start": 12, "inferred": true]]
        let legacy: [String: Any] = ["books": [item.id: record], "active": item.id, "baseline": [:], "files": [:]]
        try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0).write(to: file)
        let first = try #require(BookLibrary(folder: folder).activeBooks.first)
        let second = try #require(BookLibrary(folder: folder).activeBooks.first)
        #expect(first == second)
        #expect(Set(first.chapters.map(\.id)).count == 2)
        #expect(first.chapters.map(\.start) == [1, 12])
        #expect(first.position == item.position)
        let cloud = try JSONSerialization.data(withJSONObject: record)
        #expect(try JSONDecoder().decode(ReadingBook.self, from: cloud) == first)
    }

    @Test func explicitEmptySelectionWinsOverLegacyAndCorruptSelectionLocksLibrary() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = BookLibrary(folder: folder)
        let item = try install("Alpha", in: source)
        let file = folder.appending(path: "library.plist")
        let data = try Data(contentsOf: file)
        var plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        plist["active"] = item.id
        plist["activeIDs"] = [String]()
        try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: file)
        #expect(BookLibrary(folder: folder).activeIDs.isEmpty)

        plist["activeIDs"] = 1
        let broken = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try broken.write(to: file)
        let library = BookLibrary(folder: folder)
        #expect(library.error != nil)
        #expect(throws: CloudFailure.invalidData) { try library.snapshot() }
        #expect(try Data(contentsOf: file) == broken)
        #expect(FileManager.default.fileExists(atPath: source.file(item.id).path))
    }

    @Test func pauseResumeDeleteAndDuplicateAreScopedToOneBook() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let later = try install("Later", in: library, offset: 2)
        let late = try install("Late", in: library, offset: -3)
        let other = try install("Other", in: library)
        let snapshot = try library.snapshot()
        #expect(snapshot.activeIDs == [late.id, other.id, later.id])
        #expect(library.sessions(on: day) == [late, other])
        library.update(late, activate: false)
        _ = try install("Late", in: library)
        #expect(library.activeIDs == [other.id, later.id])
        #expect(library.sessions(on: day) == [other])
        #expect(throws: BookLibrary.UpdateFailure.changed) {
            try library.saveUpdate(late) { $0.recordSession(through: 8, on: day, calendar: calendar) }
        }
        library.resume(late, on: day)
        let resumed = try #require(library.book(late.id))
        #expect(resumed.position.next == day)
        #expect(resumed.position.read == late.position.read)
        #expect(resumed.history == [late.position])
        library.update(later, activate: false)
        library.resume(later, on: day)
        #expect(library.book(later.id) == later)
        library.update(resumed, delete: true)
        #expect(!library.stored(late.id))
        #expect(library.stored(later.id) && library.stored(other.id))
        #expect(snapshot.books[late.id] == late)
        #expect(try JSONDecoder().decode(BookLibrary.Snapshot.self, from: JSONEncoder().encode(snapshot)) == snapshot)
        let restored = BookLibrary(folder: folder)
        #expect(restored.activeIDs == [other.id, later.id])
        #expect(restored.books == [later, other])
        #expect(restored.sessions(on: day) == [other])
    }

    @Test func todayKeepsReadAndSkippedSessionsButExcludesFuturePausedAndArchivedPlans() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let items = try (0..<16).map { try install("Volume \($0)", in: library) }
        #expect(library.sessions(on: day) == items)
        library.update(items[0]) { $0.recordSession(through: 8, on: day, calendar: calendar) }
        library.update(items[1]) { $0.recordSession(through: nil, on: day, calendar: calendar) }
        library.update(items[2]) { $0.recordSession(through: 24, on: day, calendar: calendar) }
        library.update(items[3], activate: false)
        _ = try install("Future", in: library, offset: 2)
        let sessions = library.sessions(on: day)
        #expect(sessions.map(\.id) == items.filter { $0.id != items[3].id }.map(\.id))
        #expect(sessions[0].excerpt(on: day) == 1...8)
        #expect(sessions[1].position.skipped && sessions[1].excerpt(on: day) == nil)
        #expect(sessions[2].position.read == 24)
        library.update(sessions[2], activate: false)
        library.resume(sessions[2], on: day)
        #expect(!library.activeIDs.contains(items[2].id))
        library.update(sessions[1]) { $0.undo() }
        #expect(library.book(items[1].id)?.due(day) == true)
        #expect(library.book(items[0].id) == sessions[0])
        #expect(library.sessions(on: day.adding(days: 1, calendar: calendar)).count == 14)
    }

    @Test func failedPauseAndDeletionLeaveMembershipAndBothFilesIntact() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "library")
        let moved = root.appending(path: "moved")
        let library = BookLibrary(folder: folder)
        let first = try install("First", in: library)
        let second = try install("Second", in: library)
        let before = try library.snapshot()
        try FileManager.default.moveItem(at: folder, to: moved)
        library.update(first, activate: false)
        #expect(library.error != nil)
        library.update(second, delete: true)
        #expect(try library.snapshot() == before)
        try FileManager.default.moveItem(at: moved, to: folder)
        let restored = BookLibrary(folder: folder)
        #expect(try restored.snapshot() == before)
        #expect(restored.stored(first.id) && restored.stored(second.id))
    }
}
