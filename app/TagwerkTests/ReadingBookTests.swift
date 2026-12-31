import AIKit
import Combine
import SwiftData
import Foundation
import PDFKit
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct ReadingBookTests {
    @Test func bookmarkReopensWithoutChangingPlanAndCannotOverwriteNewerEdits() throws {
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = BookLibrary(folder: folder)
        let original = try installBook(in: library, day: day)
        let legacy = try JSONEncoder().encode(original)
        #expect(!String(decoding: legacy, as: UTF8.self).contains("lastViewedPage"))
        var old = try JSONDecoder().decode(ReadingBook.self, from: legacy)
        old.position.read = 8
        #expect(old.readerStart(on: day) == 9)
        old.lastViewedPage = 49
        #expect(old.readerStart(on: day) == 9)
        library.update(original) {
            $0.title = "Renamed"
            $0.change { $0.budget = 6 }
        }
        let revised = try #require(library.active)
        try library.saveReaderPage(12, for: original, replacing: nil)
        try library.saveReaderPage(15, for: original, replacing: 12)
        var expected = revised
        expected.lastViewedPage = 15
        let reopened = try #require(BookLibrary(folder: folder).active)
        #expect(reopened == expected)
        #expect(reopened.readerStart(on: day) == 15)
        #expect(reopened.due(day))
        #expect(throws: BookLibrary.UpdateFailure.changed) {
            try library.saveReaderPage(16, for: original, replacing: 12)
        }
        #expect(throws: BookLibrary.UpdateFailure.changed) {
            try library.saveReaderPage(49, for: reopened, replacing: 15)
        }
        #expect(library.active == expected)
        library.update(reopened) { $0.recordSession(through: 6, on: day, calendar: .tagwerk) }
        let completed = try #require(library.active)
        #expect(completed.lastViewedPage == nil)
        #expect(completed.readerStart(on: completed.position.next) == 7)
        #expect(throws: BookLibrary.UpdateFailure.changed) {
            try library.saveReaderPage(17, for: original, replacing: nil)
        }
        library.update(completed, delete: true)
        #expect(throws: BookLibrary.UpdateFailure.changed) {
            try library.saveReaderPage(3, for: completed, replacing: nil)
        }
        #expect(library.active == nil)
    }

    @Test func readerOpensTheActualPDFPageAndExtractsOnlyTheSelection() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let view = BookReaderPDF(frame: .zero)
        var displayed: [Int] = []
        let subscription = view.displayedPage.compactMap { $0 }.sink { displayed.append($0) }
        defer { subscription.cancel() }
        try view.open(url, page: 2, count: 3)
        #expect(displayed.isEmpty)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        view.setNeedsLayout()
        view.layoutIfNeeded()
        #expect(displayed == [2])
        #expect(view.pageNumber == 2)
        let page = try #require(view.currentPage)
        let text = try #require(page.string)
        let range = (text as NSString).range(of: "Hafen")
        try #require(range.location != NSNotFound)
        let selection = try #require(page.selection(for: range))
        view.setCurrentSelection(selection, animate: false)
        #expect(view.passage == BookPassage(text: "Hafen", pages: 2...2))
        #expect(view.selectPageText())
        #expect(view.passage?.text == "Im Hafen")
        #expect(BookPassage(text: " \n ", pages: 1...1) == nil)
    }

    @Test func bookNoteSearchPreservesLiteralMarkdownPrefixes() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let notes = NoteStore(context: container.mainContext)
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let book = ReadingBook(id: String(repeating: "b", count: 64), title: "# Titel", pages: 3, last: 3,
                               chapters: [.init(title: "Chapter", start: 1)], position: .init(read: 0, next: day))
        let text = "1. Mai\n# Kapitel\n- Liste\n+ Addition\n2) Ende\n---\n**Text** & [A] > B\n&#35;"
        let passage = try #require(BookPassage(text: text, pages: 2...2))
        let id = try #require(notes.appendQuote(passage, to: book))
        let note = try #require(notes.note(id: id))
        let item = AppEnvironment.searchItem(for: note, folderNames: [:])
        #expect(item.text == book.title + "\n\n" + passage.reference + "\n\n" + text)
    }

    @Test func protectedAndUnavailableBookNotesDoNotCreatePublicCopies() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let notes = NoteStore(context: container.mainContext)
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let book = ReadingBook(id: String(repeating: "a", count: 64), title: "Test", pages: 3, last: 3,
                               chapters: [.init(title: "Chapter", start: 1)], position: .init(read: 0, next: day))
        let passage = try #require(BookPassage(text: "A quote", pages: 2...2))
        let denied = NoteStore(context: container.mainContext, saveContext: { _ in throw CloudFailure.unavailable })
        #expect(denied.appendQuote(passage, to: book) == nil)
        #expect(notes.count == 0)
        let id = try #require(notes.appendQuote(passage, to: book))
        let note = try #require(notes.note(id: id))
        let original = note.text
        #expect(denied.appendQuote(passage, to: book) == nil)
        #expect(note.text == original)
        notes.setLocked([id], true)
        notes.lockHoldsBack = { _ in false }
        #expect(notes.appendQuote(passage, to: book) == nil)
        notes.setLocked([id], false)
        let privateFolder = notes.ensureJournalFolder()
        notes.move(noteIDs: [id], to: privateFolder.id)
        #expect(notes.appendQuote(passage, to: book) == nil)
        notes.move(noteIDs: [id], to: nil)
        notes.trash(id)
        #expect(notes.appendQuote(passage, to: book) == nil)
        #expect(note.text == original)
        #expect(notes.allNotes().count == 1)
        #expect(notes.count == 0)
        #expect(passage.taskTitle == "A quote")
        #expect(passage.taskNotes(in: book) == "Test · " + passage.reference)
        let sensitive = try #require(BookPassage(text: "Password: example", pages: 2...2))
        #expect(sensitive.taskNotes(in: book) == nil)
    }

    @Test(arguments: [false, true])
    func failedBookEditCanRetryWithoutDuplicatingHistory(editPlan: Bool) throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = directory.appending(path: "library")
        let library = BookLibrary(folder: folder)
        defer { try? FileManager.default.removeItem(at: directory) }
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let original = try installBook(in: library, day: day)
        let calendar = Calendar(identifier: .gregorian)
        let change: (inout ReadingBook) -> Void = { item in
            if editPlan {
                item.change {
                    $0.next = day.adding(days: 3, calendar: calendar)
                    $0.budget = 5
                    $0.minutesPerPage = 4
                }
            } else {
                item.recordSession(through: 7, on: day, calendar: calendar)
            }
        }

        // Move the entire folder so an atomic write cannot replace the original file.
        let backup = directory.appending(path: "backup")
        try FileManager.default.moveItem(at: folder, to: backup)
        do {
            try library.saveUpdate(original, change: change)
            Issue.record("Expected a write failure")
        } catch {
            guard case .write(let detail) = error else { throw error }
            #expect(!detail.isEmpty)
        }
        #expect(library.active == original)
        #expect(library.error == nil)
        try FileManager.default.moveItem(at: backup, to: folder)
        try library.saveUpdate(original, change: change)
        var expected = original
        change(&expected)
        #expect(expected.history == [original.position])
        #expect(library.active == expected)
        #expect(BookLibrary(folder: folder).active == expected)
    }

    @Test func staleBookEditRequiresFreshSnapshotAndCannotRestoreRemovedBook() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let library = BookLibrary(folder: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let day = PlanDay(year: 2026, month: 12, day: 31)
        let original = try installBook(in: library, day: day)
        library.update(original) { $0.recordSession(through: 12, on: day, calendar: .current) }
        let newer = try #require(library.book(original.id))
        #expect(throws: BookLibrary.UpdateFailure.changed) {
            try library.saveUpdate(original) { $0.change { $0.budget = 3 } }
        }
        #expect(library.book(original.id) == newer)
        #expect(library.error == nil)
        try library.saveUpdate(newer) { $0.change { $0.budget = 3 } }
        let revised = try #require(library.book(original.id))
        #expect(revised.position.read == 12)
        #expect(revised.position.budget == 3)
        library.update(revised, delete: true)
        #expect(throws: BookLibrary.UpdateFailure.changed) {
            try library.saveUpdate(revised) { $0.recordSession(through: 8, on: day, calendar: .current) }
        }
        #expect(library.book(original.id) == nil)
    }

    private func installBook(in library: BookLibrary, day: PlanDay) throws -> ReadingBook {
        let file = library.temporary()
        try Data("Chapter".utf8).write(to: file)
        let item = ReadingBook(id: try BookPDF.digest(file), title: "Test", pages: 48, last: 48,
                               chapters: [.init(title: "Test", start: 1)], position: .init(read: 0, next: day))
        try library.install(item, copy: file)
        return item
    }

    @Test func bookSummaryUsesExactlyOneAvailableRoute() {
        #expect(BookSummaryRoute.select(signedIn: true, local: .available) == .chatGPT)
        #expect(BookSummaryRoute.select(signedIn: true, local: .unavailable) == .chatGPT)
        #expect(BookSummaryRoute.select(signedIn: false, local: .available) == .device)
        #expect(BookSummaryRoute.select(signedIn: false, local: .available, allowsLocal: false) == nil)
        #expect(BookSummaryRoute.select(signedIn: false, local: .notEnabled) == nil)
        #expect(BookSummaryRoute.select(signedIn: false, local: .modelNotReady) == nil)
    }

    private func fixture(lastLine: String = "Kapitel 2 Leuchtturm") throws -> URL {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appending(path: "Insellicht.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 500))
        try renderer.writePDF(to: source) { context in
            for line in ["Kapitel 1 Ankunft", "Im Hafen", lastLine] {
                context.beginPage()
                (line as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        }
        return source
    }

    private struct LocalSummary: AppleLanguageModelGenerating {
        let availability = AppleModelAvailability.available
        func generate(instructions: String, prompt: String) async throws -> String { prompt }
    }

    @Test func requestedSummaryOnlySendsSelectedTextAndNeverSwitchesProvider() async throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let container = try ModelContainerFactory.make(inMemory: true)
        let settings = try AppSettings.current(in: container.mainContext)
        let transport = FakeAITransport()
        let credentials = InMemoryChatGPTCredentialStore(tokens: .valid(now: Date()), clientID: "test")
        let session = ChatGPTSessionStore(store: credentials, transport: transport)
        let ai = AIEnvironment(session: session, client: ChatGPTClient(session: session, transport: transport),
                               settings: settings, localModel: LocalSummary())
        await ai.refreshAccount()
        let denied = BookSummaryRequest(ai: ai, generation: ai.accountGeneration, selected: .chatGPT, language: "de") { false }
        let passage = try #require(BookPassage(text: "Hafen", pages: 2...2))
        await #expect(throws: CloudConsentDeniedError.self) { try await denied.summarize(selection: passage) }
        await #expect(throws: CloudConsentDeniedError.self) { try await denied.summarize(url, pages: 2...2) }
        #expect(transport.requests.isEmpty)
        transport.enqueue("/v1/models", AIEnvironmentTests.modelsBody)
        transport.enqueue("/v1/responses", """
        data: {"type":"response.output_text.delta","delta":"Summary"}
        data: {"type":"response.completed"}
        """)
        let online = BookSummaryRequest(ai: ai, generation: ai.accountGeneration, selected: .chatGPT, language: "de") { true }
        let sensitiveURL = try fixture(lastLine: "Password: example")
        defer { try? FileManager.default.removeItem(at: sensitiveURL.deletingLastPathComponent()) }
        let sensitive = try #require(BookPassage(text: String(repeating: "a", count: 23996) + "Password: example", pages: 3...3))
        await #expect(throws: CloudConsentDeniedError.self) { try await online.summarize(sensitiveURL, pages: 1...3) }
        await #expect(throws: CloudConsentDeniedError.self) { try await online.summarize(selection: sensitive) }
        #expect(transport.requests.isEmpty)
        let answer = try await online.summarize(url, pages: 2...2)
        #expect(answer == "Summary")
        let body = try #require(transport.requests.last?.httpBody)
        let payload = String(decoding: body, as: UTF8.self)
        #expect(payload.contains("Hafen"))
        #expect(!payload.contains("Ankunft"))
        #expect(!payload.contains("Leuchtturm"))
        #expect(!payload.contains("Insellicht"))
        transport.enqueue("/v1/responses", """
        data: {"type":"response.output_text.delta","delta":"Selected"}
        data: {"type":"response.completed"}
        """)
        let selected = try await online.summarize(selection: passage)
        #expect(selected == "Selected")
        let selectedBody = try #require(transport.requests.last?.httpBody)
        let selectedPayload = String(decoding: selectedBody, as: UTF8.self)
        #expect(selectedPayload.contains("Hafen"))
        #expect(!selectedPayload.contains("Im Hafen"))
        #expect(!selectedPayload.contains("Insellicht"))
        // With no further response queued the fake transport fails offline.
        await #expect(throws: ChatGPTError.network) { try await online.summarize(url, pages: 2...2) }
        let calls = transport.requests.count
        try await session.signOut()
        await ai.refreshAccount()
        await #expect(throws: CloudConsentDeniedError.self) { try await online.summarize(url, pages: 2...2) }
        await #expect(throws: CloudConsentDeniedError.self) { try await online.summarize(selection: passage) }
        let local = BookSummaryRequest(ai: ai, generation: ai.accountGeneration, selected: .device, language: "de") { true }
        await #expect(throws: CloudConsentDeniedError.self) { try await local.summarize(sensitiveURL, pages: 1...3) }
        await #expect(throws: CloudConsentDeniedError.self) { try await local.summarize(selection: sensitive) }
        let summary = try await local.summarize(sensitiveURL, pages: 1...2)
        #expect(summary.contains("Ankunft") && summary.contains("Hafen") && !summary.contains("Password"))
        #expect(transport.requests.count == calls)
    }

    @Test func chapterStudyLinksAreScopedToOneVerifiedPDFAndOnlyAcceptedQuestionsAreSaved() throws {
        let source = try fixture()
        let directory = source.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let books = BookLibrary(folder: directory.appending(path: "library"))
        let copy = books.temporary()
        let day = PlanDay(year: 2028, month: 1, day: 1)
        let book = try BookPDF.scan(source, to: copy, day: day)
        try books.install(book, copy: copy)
        let first = try #require(book.chapters.first)
        let pages = try #require(book.schedule?.chapters.first)
        let url = books.file(book.id)
        let text = try BookPDF.studyText(url, bookID: book.id, pages: pages)
        #expect(text.contains("Hafen") && !text.contains("Leuchtturm"))
        #expect(throws: BookPDF.Failure.self) { try BookPDF.studyText(url, bookID: "other", pages: pages) }
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        settings.studyGoalsModuleEnabled = true
        settings.booksModuleEnabled = true
        let store = StudyGoalStore(context: context, settings: settings)
        let goal = StudyGoal(title: "Reading", exam: .manual(day), units: [])
        try store.save(goal, replacing: nil)
        let original = try #require(store.load().first)
        let chapter = StudySource.book(id: book.id, chapterID: first.id)
        try store.add(chapter, in: original, books: books)
        let linked = try #require(store.load().first)
        #expect(linked.goal.units.first?.title == first.title)
        #expect(linked.goal.units.first?.prompt == nil && linked.goal.units.first?.sources == [chapter])
        let questions = ["What happened?", "Where?", "When?"]
        settings.appleModelFallbackEnabled = false
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) {
            try store.add(chapter, in: linked, books: books, questions: questions)
        }
        settings.appleModelFallbackEnabled = true
        #expect(throws: StudyQuestionRequest.Failure.invalidResponse) {
            try store.add(chapter, in: linked, books: books, questions: ["What?"])
        }
        #expect(try store.load() == [linked])
        try store.add(chapter, in: linked, books: books, questions: questions)
        let updated = try #require(store.load().first)
        #expect(updated.goal.units.last?.prompt == questions.joined(separator: "\n"))
        #expect(!String(decoding: try JSONEncoder().encode(updated), as: UTF8.self).contains("Hafen"))
        let unit = try #require(updated.goal.units.last)
        let answer = StudyGoalArchive.Answer(unitID: unit.id, day: day, rating: .hard)
        try store.record(answer, in: updated)
        let reviewed = try #require(store.load().first)
        let replacement = ["How?", "Why?", "Which place?"]
        try store.link(chapter, to: unit.id, in: reviewed, books: books, questions: replacement)
        let edited = try #require(store.load().first)
        #expect(edited.goal.units.last?.sources == [chapter])
        #expect(edited.goal.units.last?.prompt == replacement.joined(separator: "\n"))
        #expect(edited.answers == [answer])
        try FileManager.default.removeItem(at: url)
        #expect(throws: StudyGoalStore.Failure.sourceUnavailable) { try store.add(chapter, in: edited, books: books) }
    }

    @Test func importReviewAndSelectionExcludeAdjacentPages() throws {
        let source = try fixture()
        let directory = source.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: directory) }
        let copy = directory.appending(path: "import.partial")
        let day = PlanDay(year: 2026, month: 12, day: 31)
        var book = try BookPDF.scan(source, to: copy, day: day)
        #expect(book.valid)
        #expect(book.chapters.map(\.start) == [1, 3])
        #expect(book.sessions == [1...2, 3...3])
        let text = try BookPDF.text(copy, pages: 2...2)
        #expect(text.contains("Hafen"))
        #expect(!text.contains("Ankunft"))
        #expect(!text.contains("Leuchtturm"))
        let old = book.position
        book.change { $0.next = day.adding(days: 3, calendar: .tagwerk) }
        #expect(!book.due(day))
        #expect(book.position.read == old.read)
        book.undo()
        #expect(book.position == old)
        book.change {
            $0.read = 2
            $0.action = day
            $0.next = day.adding(days: 1, calendar: .tagwerk)
        }
        #expect(book.excerpt(on: day) == 1...2)
        #expect(book.excerpt(on: book.position.next) == 3...3)
        #expect(try BookPDF.digest(source) == book.id)
    }

    @Test func moduleStartsDisabledAndClearsEveningOffer() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = container.mainContext
        let settings = try AppSettings.current(in: context)
        let controller = ModuleController(settings: settings, context: context)
        #expect(!controller.isEnabled(.books))
        controller.setEnabled(true, for: .books)
        #expect(!settings.booksInEvening)
        settings.booksInEvening = true
        controller.setEnabled(false, for: .books)
        #expect(!settings.booksInEvening)
    }
}
