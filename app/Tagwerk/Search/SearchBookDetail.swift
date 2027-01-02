import QuickLook
import SwiftUI
import TagwerkCore

struct SearchBookLabel: View {
    let item: BookSearchItem
    var ranges: [Range<String.Index>] = []

    var showsContext = true

    private var spokenPages: String {
        if item.pages.lowerBound == item.pages.upperBound {
            return String(localized: "Seite \(item.pages.lowerBound)")
        }
        return String(localized: "Seiten \(item.pages.lowerBound) bis \(item.pages.upperBound)")
    }

    var body: some View {
        let kind = item.chapterID == nil ? String(localized: "Buch") : String(localized: "Kapitel")
        let context = item.chapterID == nil ? kind : kind + " · " + item.bookTitle
        VStack(alignment: .leading, spacing: 4) {
            Text(SearchTexts.highlighted(item.title, ranges: ranges)).font(.headline)
            if showsContext { Text(context).font(.subheadline) }
            Text(bookPages(item.pages)).font(.footnote).foregroundStyle(.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([context, item.title, spokenPages].joined(separator: ", "))
    }
}

struct SearchBookDetail: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let book: ReadingBook
    let item: BookSearchItem
    @State private var previewURL: URL?
    @State private var reading: ReadingBook?
    @State private var excerpt: BookExcerpt?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SearchBookLabel(item: item)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("search.book.target")
                    if book.position.read >= book.last { Text("Buch beendet") }
                    else if environment.books.activeIDs.contains(book.id) { Text("Aktiv") }
                    else { Text("Pausiert") }
                }
                if environment.modules.isEnabled(.books), environment.books.activeIDs.contains(book.id),
                   let current = environment.books.book(book.id), current.searchItems.contains(item) {
                    Button("Im Buch lesen") { reading = current }
                        .bookAction("reader", for: current)
                }
                if item.chapterID != nil {
                    Button("Kapitel zusammenfassen") { excerpt = BookExcerpt(book: book, pages: item.pages) }
                } else {
                    if environment.books.stored(book.id) {
                        Button("PDF öffnen") { previewURL = environment.books.file(book.id) }
                            .bookAction("open", for: book)
                    }
                    Section("Kapitel zusammenfassen") {
                        ForEach(book.searchItems.dropFirst()) { chapter in
                            Button {
                                excerpt = BookExcerpt(book: book, pages: chapter.pages)
                            } label: {
                                SearchBookLabel(item: chapter)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Bücher")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Schließen") { dismiss() } }
            .quickLookPreview($previewURL)
            .sheet(item: $reading) { current in
                BookReader(book: current, day: environment.routines.eveningDay,
                           startingAt: item.chapterID == nil ? nil : item.pages.lowerBound)
            }
            .sheet(item: $excerpt) { BookSummary(excerpt: $0) }
        }
    }
}
