import AIKit
import Foundation
import RemindersKit
import TagwerkCore
import Testing
@testable import Tagwerk

@MainActor
struct ReadingIntegrationTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func makeEnvironment() throws -> AppEnvironment {
        let environment = try AppEnvironment(modelContainer: ModelContainerFactory.make(inMemory: true),
                                             notificationCenter: FakeNotificationCenter(), health: FakeHealthStore(),
                                             reminderStore: InMemoryReminderStore(lists: [], records: []),
                                             eventSearcher: FakeEventSearcher(), bookLibrary: BookLibrary(folder: folder))
        environment.settings.setupCompleted = true
        environment.modules.setEnabled(true, for: .books)
        return environment
    }

    private func install(_ name: String, in library: BookLibrary, on day: PlanDay) throws -> ReadingBook {
        let file = library.temporary()
        try Data(name.utf8).write(to: file)
        let book = ReadingBook(id: try BookPDF.digest(file), title: name, pages: 24, last: 20,
                               chapters: [.init(title: "Küste", start: 3), .init(title: "Küste", start: 9)],
                               position: .init(read: 2, next: day))
        try library.install(book, copy: file)
        return book
    }

    @Test func globalSearchDistinguishesRepeatedChaptersAndRespectsModuleAndFilter() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let environment = try makeEnvironment()
        let library = environment.books
        let first = try install("Nordlicht", in: library, on: environment.habits.today)
        let second = try install("Südlicht", in: library, on: environment.habits.today)
        try library.saveUpdate(second, activate: false) { _ in }
        let before = try library.snapshot()
        environment.openSearch()
        defer { environment.closeSearch() }
        let model = try #require(environment.activeSearch)
        func hits() -> [BookSearchItem] {
            model.results.sections.flatMap(\.rows).compactMap { row in
                if case .book(let item, _) = row { return item }
                return nil
            }
        }
        model.text = "kuste"
        await model.settle()
        #expect(hits().map(\.pages) == [3...8, 9...20, 3...8, 9...20])
        #expect(Set(hits().map(\.id)).count == 4)
        #expect(hits().map(\.bookID) == [first.id, first.id, second.id, second.id])
        #expect(hits().compactMap(\.chapterID) == (first.chapters + second.chapters).map(\.id))
        model.filter = .tasks
        #expect(hits().isEmpty)
        model.filter = .events
        #expect(hits().isEmpty)
        model.filter = .all
        model.text = "südlicht"
        await model.settle()
        #expect(hits() == [BookSearchItem(bookID: second.id, bookTitle: second.title, pages: 3...20)])
        environment.modules.setEnabled(false, for: .books)
        #expect(hits().isEmpty)
        model.text = "Küste"
        await model.settle()
        #expect(hits().isEmpty)
        #expect(try library.snapshot() == before)
    }

    @Test func toolSearchExcludesLocalBookAndChapterHitsEvenWithNoteConsent() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let environment = try makeEnvironment()
        let book = try install("Nordlicht", in: environment.books, on: environment.habits.today)
        environment.settings.noteAssistantConsent = true
        environment.openSearch()
        defer { environment.closeSearch() }
        let model = try #require(environment.activeSearch)
        for query in ["Nordlicht", "Küste"] {
            model.text = query
            await model.settle()
            let hits = model.results.sections.flatMap(\.rows).compactMap { row -> BookSearchItem? in
                guard case .book(let item, _) = row else { return nil }
                return item
            }
            try #require(hits.contains { $0.bookID == book.id && $0.title == query })
            let arguments = #"{"query":"\#(query)","kind":"all","include_completed":true,"from":null,"to":null,"github_online":false}"#
            let call = ToolCall(id: "search", name: "search", arguments: Data(arguments.utf8))
            let output = await environment.assistant.tools.run(call)
            let result = try #require(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
            #expect(result["taskCount"] != nil && result["eventCount"] != nil)
            #expect(result["books"] == nil && result["bookCount"] == nil)
            #expect(!output.contains(book.id) && !output.contains(book.title) && !output.contains("Küste"))
        }
    }

    @Test func automaticReadingFollowsArchivedAndParallelSessionsAndUndo() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let environment = try makeEnvironment()
        let library = environment.books
        let habits = environment.habits
        let today = habits.today
        let yesterday = today.adding(days: -1, calendar: habits.calendar)
        let first = try install("First", in: library, on: yesterday)
        let second = try install("Second", in: library, on: yesterday)
        let third = try install("Third", in: library, on: yesterday)
        habits.save(Habit(name: "Reading", symbol: "book", order: 0, source: .reading, start: yesterday))
        environment.startHabitSourceUpdates()
        func expectDays(_ days: Set<PlanDay>) async {
            for _ in 0..<200 where habits.facts.readingDays != days { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(habits.facts.readingDays == days)
            #expect(habits.rows.first?.isAutomatic == days.contains(today))
            #expect(habits.facts.manualChecks.isEmpty)
        }
        try library.saveUpdate(first, activate: false) {
            $0.recordSession(through: 20, on: yesterday, calendar: habits.calendar)
        }
        try library.saveUpdate(second) { $0.recordSession(through: nil, on: today, calendar: habits.calendar) }
        try library.saveUpdate(third) { $0.change { $0.budget = 5; $0.next = today } }
        await expectDays([yesterday])
        #expect(habits.counter(on: yesterday) == HabitCounter(done: 1, total: 1))
        try library.saveUpdate(try #require(library.book(third.id))) {
            $0.recordSession(through: 3, on: today, calendar: habits.calendar)
        }
        await expectDays([yesterday, today])
        try library.saveUpdate(try #require(library.book(second.id))) {
            $0.recordSession(through: 4, on: today, calendar: habits.calendar)
        }
        try library.saveUpdate(try #require(library.book(third.id))) { $0.undo() }
        habits.refreshLocal()
        await expectDays([yesterday, today])
        try library.saveUpdate(try #require(library.book(second.id))) { $0.undo() }
        await expectDays([yesterday])
        environment.modules.setEnabled(false, for: .books)
        await expectDays([])
        environment.modules.setEnabled(true, for: .books)
        await expectDays([yesterday])
    }
}
