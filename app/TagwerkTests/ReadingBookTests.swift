import AIKit
import SwiftData
import Foundation
import TagwerkCore
import Testing
import UIKit
@testable import Tagwerk

@MainActor
struct ReadingBookTests {
    @Test func bookSummaryUsesExactlyOneAvailableRoute() {
        #expect(BookSummaryRoute.select(signedIn: true, local: .available) == .chatGPT)
        #expect(BookSummaryRoute.select(signedIn: true, local: .unavailable) == .chatGPT)
        #expect(BookSummaryRoute.select(signedIn: false, local: .available) == .device)
        #expect(BookSummaryRoute.select(signedIn: false, local: .available, allowsLocal: false) == nil)
        #expect(BookSummaryRoute.select(signedIn: false, local: .notEnabled) == nil)
        #expect(BookSummaryRoute.select(signedIn: false, local: .modelNotReady) == nil)
    }

    private func fixture() throws -> URL {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appending(path: "Insellicht.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 500))
        try renderer.writePDF(to: source) { context in
            for line in ["Kapitel 1 Ankunft", "Im Hafen", "Kapitel 2 Leuchtturm"] {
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
        await #expect(throws: CloudConsentDeniedError.self) { try await denied.summarize(url, pages: 2...2) }
        #expect(transport.requests.isEmpty)
        transport.enqueue("/v1/models", AIEnvironmentTests.modelsBody)
        transport.enqueue("/v1/responses", """
        data: {"type":"response.output_text.delta","delta":"Summary"}
        data: {"type":"response.completed"}
        """)
        let online = BookSummaryRequest(ai: ai, generation: ai.accountGeneration, selected: .chatGPT, language: "de") { true }
        let answer = try await online.summarize(url, pages: 2...2)
        #expect(answer == "Summary")
        let body = try #require(transport.requests.last?.httpBody)
        let payload = String(decoding: body, as: UTF8.self)
        #expect(payload.contains("Hafen"))
        #expect(!payload.contains("Ankunft"))
        #expect(!payload.contains("Leuchtturm"))
        #expect(!payload.contains("Insellicht"))
        // With no further response queued the fake transport fails offline.
        await #expect(throws: ChatGPTError.network) { try await online.summarize(url, pages: 2...2) }
        let calls = transport.requests.count
        try await session.signOut()
        await ai.refreshAccount()
        await #expect(throws: CloudConsentDeniedError.self) { try await online.summarize(url, pages: 2...2) }
        let local = BookSummaryRequest(ai: ai, generation: ai.accountGeneration, selected: .device, language: "de") { true }
        let summary = try await local.summarize(url, pages: 1...2)
        #expect(summary.contains("Ankunft") && summary.contains("Hafen") && !summary.contains("Leuchtturm"))
        #expect(transport.requests.count == calls)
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
