import SwiftUI
import TagwerkCore

extension BookExcerpt {
    func matchesBook(_ current: ReadingBook?) -> Bool {
        guard var current else { return false }
        // Opening the linked page can move the bookmark while the draft is presented.
        current.lastViewedPage = book.lastViewedPage
        return current == book
    }

    @MainActor
    func cardSource(books: BookLibrary, recall: RecallStore) -> RecallSource? {
        guard pages.lowerBound > 0, pages.upperBound <= book.pages,
              selection == nil || selection?.pages == pages,
              let source = try? book.recallSource(page: pages.lowerBound),
              recall.canDetach(source), matchesBook(books.book(book.id)),
              !ChatRegistry.containsCredential(book.title),
              !ChatRegistry.containsCredential(book.chapter(pages.lowerBound)),
              !ChatRegistry.containsCredential(selection?.text ?? "") else { return nil }
        return source
    }
}

/// A summary is reused only when already present. The fallback reads the requested pages locally.
struct RecallBookEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let excerpt: BookExcerpt
    let summary: String
    @State private var answer: String?
    @State private var failure: String?

    private var currentSource: RecallSource? {
        guard environment.modules.isEnabled(.books), environment.modules.isEnabled(.recall) else { return nil }
        return excerpt.cardSource(books: environment.books, recall: environment.recall)
    }

    var body: some View {
        if let source = currentSource {
            if let answer {
                RecallCardEditor(source: source, proposedSides: {
                    (excerpt.book.chapter(excerpt.pages.lowerBound), answer)
                }, permitsProposal: {
                    environment.modules.isEnabled(.books) && excerpt.matchesBook(environment.books.book(excerpt.book.id))
                })
            } else {
                NavigationStack {
                    Group {
                        if let failure { Text(verbatim: failure).padding() }
                        else { ProgressView() }
                    }
                    .navigationTitle("Lernkarte")
                    .toolbar { Button("Schließen") { dismiss() } }
                }
                .task { await load(source) }
            }
        } else {
            Text("Quelle oder Karte nicht verfügbar").onAppear { answer = nil; dismiss() }
        }
    }

    private func load(_ source: RecallSource) async {
        guard currentSource == source else { return }
        do {
            let text: String
            if !summary.isEmpty {
                text = summary
            } else if let selection = excerpt.selection {
                text = selection.text
            } else {
                let url = environment.books.file(excerpt.book.id)
                let pages = excerpt.pages
                let worker = Task.detached { try BookPDF.text(url, pages: pages) }
                text = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            }
            try Task.checkCancellation()
            guard currentSource == source, !ChatRegistry.containsCredential(text) else {
                failure = String(localized: "Dieser Text kann nicht als Lernkarte übernommen werden.")
                return
            }
            answer = text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch is CancellationError {
            return
        } catch let error as BookPDF.Failure {
            failure = error.localizedDescription
        } catch {
            failure = recallMessage(error)
        }
    }
}
