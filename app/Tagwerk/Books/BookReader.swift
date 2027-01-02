import Combine
import PDFKit
import SwiftUI
import TagwerkCore

extension BookLibrary {
    /// Apply just the bookmark to the latest revision. A concurrent edit of the plan's budget
    /// or title is independent, a new bookmark or a different reading session is not.
    func saveReaderPage(_ page: Int, for opened: ReadingBook, replacing previous: Int?) throws(UpdateFailure) {
        guard let latest = book(opened.id), latest.position.read == opened.position.read,
              latest.lastViewedPage == previous, page > 0, page <= latest.pages else { throw .changed }
        try saveUpdate(latest) { $0.lastViewedPage = page }
    }
}

struct BookReader: View {
    enum Access {
        case readingPlan
        case recallSource
    }

    private enum Destination: Identifiable {
        case note(UUID)
        case task(BookPassage, String)
        case summary(BookExcerpt)
        case drafts(BookExcerpt)
        case excerpt(Int)
        case card(BookPassage, RecallSource)

        var id: String {
            switch self {
            case .note: "note"
            case .task: "task"
            case .summary: "summary"
            case .drafts: "drafts"
            case .excerpt: "excerpt"
            case .card: "card"
            }
        }
    }

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let book: ReadingBook
    private let access: Access
    @State private var pdf: BookReaderPDF?
    @State private var page: Int
    @State private var pendingChapter: Int?
    @State private var saved: Int?
    @State private var selection: BookPassage?
    @State private var destination: Destination?
    @State private var failure: String?
    @State private var downloading = false

    init(book: ReadingBook, day: PlanDay, startingAt chapterPage: Int? = nil, access: Access = .readingPlan) {
        self.access = access
        self.book = book
        let start = chapterPage.flatMap { $0 > 0 && $0 <= book.pages ? $0 : nil }
        _page = State(initialValue: start ?? book.readerStart(on: day))
        _pendingChapter = State(initialValue: start)
        _saved = State(initialValue: book.lastViewedPage)
    }

    private var library: BookLibrary { environment.books }
    private var notesEnabled: Bool { environment.modules.isEnabled(.notes) }
    private var available: Bool {
        guard environment.modules.isEnabled(.books) else { return false }
        switch access {
        case .readingPlan:
            return library.activeIDs.contains(book.id)
        case .recallSource:
            // RecallSourcePage resolves the reference independently of plan activation.
            return environment.modules.isEnabled(.recall) && library.book(book.id) != nil
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if !available {
                    ContentUnavailableView("Leseplan nicht verfügbar", systemImage: "book.closed")
                } else if !library.stored(book.id) {
                    missingFile
                } else if let pdf {
                    reader(pdf)
                } else if let failure {
                    ContentUnavailableView {
                        Label("PDF nicht verfügbar", systemImage: "doc.badge.ellipsis")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("Erneut versuchen") { open() }
                    }
                } else {
                    ProgressView().onAppear { open() }
                }
            }
            .navigationTitle(book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.close) { dismiss() }
                        .accessibilityIdentifier("books.reader.close")
                }
            }
        }
        .sheet(item: $destination) { item in
            switch item {
            case .note(let id):
                if notesEnabled { NoteEditorSheet(noteID: id) }
            case .task(let passage, let notes):
                NewTaskSheet(model: environment.taskList, prefilledTitle: passage.taskTitle,
                             prefilledNotes: notes, validateCreation: { title in
                    guard available, library.stored(book.id) else { return BookPDF.Failure.unreadable.localizedDescription }
                    return FreeNoteCheckboxSource.titleError(title)
                })
            case .excerpt(let number):
                if available, notesEnabled { LearningPDF(book: book, page: number) }
            case .card(let passage, let source):
                RecallCardEditor(source: source, proposedSides: { ("", passage.text) }, permitsProposal: {
                    available && library.stored(book.id) && !ChatRegistry.containsCredential(passage.text)
                })
            case .drafts(let excerpt):
                if available { LearningBookDrafts(excerpt: excerpt) }
            case .summary(let excerpt):
                BookSummary(excerpt: excerpt)
            }
        }
    }

    private var missingFile: some View {
        ContentUnavailableView {
            Label("PDF nicht auf diesem Gerät", systemImage: "icloud.and.arrow.down")
        } description: {
            Text(failure ?? String(localized: "Lade das PDF oder importiere das Original erneut."))
        } actions: {
            if downloading {
                ProgressView()
            } else if library.enabled && library.uploaded(book.id) {
                Button("PDF laden") { downloading = true }
            }
        }
        .task(id: downloading) {
            guard downloading else { return }
            defer { downloading = false }
            failure = nil
            do { try await library.download(book.id) }
            catch { failure = String(localized: "Download fehlgeschlagen. Prüfe iCloud oder importiere das Original erneut.") }
        }
    }

    private func open() {
        failure = nil
        let view = BookReaderPDF(frame: .zero)
        do {
            try view.open(library.file(book.id), page: page, count: book.pages)
            pdf = view
        } catch {
            failure = error.localizedDescription
        }
    }

    private func reader(_ pdf: BookReaderPDF) -> some View {
        VStack(spacing: 0) {
            BookReaderCanvas(pdf: pdf, notesEnabled: notesEnabled)
            Divider()
            if pdf.document?.page(at: page - 1)?.numberOfCharacters == 0 {
                Text("Kein auswählbarer Text auf dieser Seite.").font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal)
            }
            HStack(spacing: 8) {
                Button { pdf.goToPreviousPage(nil) } label: {
                    Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Vorherige Seite")
                .accessibilityIdentifier("books.reader.previous")
                .disabled(page <= 1)
                Text("\(page) / \(book.pages)")
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Seite \(page) von \(book.pages)")
                    .accessibilityIdentifier("books.reader.page")
                Button { pdf.goToNextPage(nil) } label: {
                    Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Nächste Seite")
                .accessibilityIdentifier("books.reader.next")
                .disabled(page >= book.pages)
                selectionMenu(pdf)
            }
            .padding(.horizontal)
        }
        .onReceive(pdf.displayedPage.receive(on: RunLoop.main)) { current in
            // An explicit chapter jump can match the counter before PDFKit displays the page.
            guard let current, current == pdf.pageNumber, current != page || current == pendingChapter else { return }
            pendingChapter = nil
            if current != page {
                page = current
                pdf.clearSelection()
                selection = nil
                if UIAccessibility.isVoiceOverRunning {
                    UIAccessibility.post(notification: .pageScrolled,
                                         argument: String(localized: "Seite \(current) von \(book.pages)"))
                }
            }
            guard current != saved, available, library.activeIDs.contains(book.id) else { return }
            do throws(BookLibrary.UpdateFailure) {
                try library.saveReaderPage(current, for: book, replacing: saved)
                saved = current
            } catch { failure = error.message }
        }
        .onReceive(NotificationCenter.default.publisher(for: .PDFViewSelectionChanged, object: pdf)) { _ in
            selection = pdf.passage
        }
        .onReceive(pdf.actions) { action, passage in perform(action, passage: passage) }
        .alert("Bücher", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("Schließen") { failure = nil }
        } message: { Text(failure ?? "") }
    }

    private func selectionMenu(_ pdf: BookReaderPDF) -> some View {
        Menu {
            Button("Seitentext auswählen") {
                if pdf.selectPageText() { selection = pdf.passage }
                else { failure = String(localized: "Kein auswählbarer Text auf dieser Seite.") }
            }
            .disabled(pdf.document?.page(at: page - 1)?.numberOfCharacters == 0)
            if environment.modules.isEnabled(.recall) {
                Button("Auswahl als Lernkarte") {
                    guard available, let selection, selection.pages.contains(page),
                          let source = try? book.recallSource(page: selection.pages.lowerBound),
                          !ChatRegistry.containsCredential(selection.text) else { return }
                    destination = .card(selection, source)
                }
                .disabled(selection == nil)
                .accessibilityIdentifier("learning.pdf.card")
                Button("Kartenentwürfe aus Auswahl") {
                    guard available, let selection, selection.pages.contains(page) else { return }
                    destination = .drafts(BookExcerpt(book: book, pages: selection.pages, selection: selection))
                }
                .disabled(selection == nil)
                .accessibilityIdentifier("learning.pdf.drafts")
                if let pages = book.schedule?.chapters.first(where: { $0.contains(page) }) {
                    Button("Kartenentwürfe aus diesem Kapitel") {
                        guard available else { return }
                        destination = .drafts(BookExcerpt(book: book, pages: pages))
                    }
                    .accessibilityIdentifier("learning.pdf.chapterDrafts")
                }
                if notesEnabled {
                    Button("PDF-Ausschnitt erstellen") { destination = .excerpt(page) }
                        .accessibilityIdentifier("learning.pdf.crop")
                }
            }
            ForEach(BookSelectionAction.allCases, id: \.self) { action in
                Button {
                    if let selection { perform(action, passage: selection) }
                } label: {
                    Label(action.title(notesEnabled: notesEnabled), systemImage: action.symbol)
                }
                .disabled(selection == nil || (action == .quote && !notesEnabled))
            }
            if notesEnabled, let note = environment.notes.note(id: book.noteID),
               note.kindRaw == NoteKind.free.rawValue, note.bookKey == book.noteKey, note.deletedAt == nil {
                Button("Buchnotiz öffnen") { destination = .note(note.id) }
            }
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Textauswahl und Buchnotiz")
        .accessibilityIdentifier("books.reader.menu")
    }

    private func perform(_ action: BookSelectionAction, passage: BookPassage) {
        guard available, library.stored(book.id), let current = library.book(book.id),
              passage.pages.contains(page) else { failure = BookLibrary.UpdateFailure.changed.message; return }
        switch action {
        case .quote:
            guard notesEnabled, let id = environment.notes.appendQuote(passage, to: current) else {
                failure = String(localized: "Zitat nicht gespeichert. Prüfe die Buchnotiz, ihre Sperre und den Ordner.")
                return
            }
            destination = .note(id)
        case .task:
            guard let notes = passage.taskNotes(in: current) else {
                failure = String(localized: "Die Auswahl oder der Buchtitel enthält möglicherweise Zugangsdaten.")
                return
            }
            destination = .task(passage, notes)
        case .summary:
            destination = .summary(BookExcerpt(book: current, pages: passage.pages, selection: passage))
        }
    }
}
