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
        #expect(BookSummaryRoute.select(signedIn: false, local: .notEnabled) == nil)
        #expect(BookSummaryRoute.select(signedIn: false, local: .modelNotReady) == nil)
    }

    @Test func importReviewAndSelectionExcludeAdjacentPages() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appending(path: "Insellicht.pdf")
        let copy = directory.appending(path: "import.partial")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 500))
        try renderer.writePDF(to: source) { context in
            for line in ["Kapitel 1 Ankunft", "Im Hafen", "Kapitel 2 Leuchtturm"] {
                context.beginPage()
                (line as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        }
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
