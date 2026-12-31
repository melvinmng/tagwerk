import QuickLook
import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

struct BooksPage: View {
    private struct Draft: Identifiable {
        let book: ReadingBook
        let url: URL
        var id: String { book.id }
    }

    @Environment(AppEnvironment.self) private var environment
    @State private var previewURL: URL?
    @State private var choosing = false
    @State private var draft: Draft?
    @State private var work: Task<Void, Never>?
    @State private var removing: ReadingBook?
    @State private var activating: ReadingBook?
    @State private var excerpt: BookExcerpt?
    @State private var editing: ReadingBook?
    @State private var shift = false
    @State private var exporting: URL?
    @State private var query = ""
    @State private var duplicate = false

    private var library: BookLibrary { environment.books }
    private var day: PlanDay { environment.routines.eveningDay }

    var body: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        List {
            if term.isEmpty {
                libraryContent
            } else {
                searchResults(term)
            }
        }
        .adaptiveListSearch(text: $query, prompt: Text("Titel oder Kapitel"))
        .navigationTitle("Bücher")
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($previewURL)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.pdf]) { result in
            do { scan(try result.get()) } catch { library.error = error.localizedDescription }
        }
        .sheet(item: $draft) { item in
            BookPlanEditor(book: item.book, copy: item.url, day: day, calendar: environment.routines.calendar)
        }
        .sheet(item: $editing) { item in
            BookPlanEditor(book: item, shift: shift, day: day, calendar: environment.routines.calendar)
        }
        .sheet(item: $excerpt) { BookSummary(excerpt: $0) }
        .sheet(isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } })) {
            if let exporting { BookExport(url: exporting).onDisappear {
                if exporting.pathExtension == "json" { try? FileManager.default.removeItem(at: exporting) }
            } }
        }
        .alert("Buch überall löschen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { book in
            Button("Löschen", role: .destructive) { library.update(book, delete: true) }
            Button("Abbrechen", role: .cancel) {}
        } message: { book in
            Text("„\(book.title)“ mit Plan und Verlauf wird beim nächsten Abgleich auch aus iCloud gelöscht. Original und Exporte bleiben erhalten.")
        }
        .alert("Plan fortsetzen?", isPresented: Binding(get: { activating != nil }, set: { if !$0 { activating = nil } }),
               presenting: activating) { book in
            Button("Fortsetzen") {
                library.update(book, activate: true) { item in
                    item.change { $0.next = max($0.next, day) }
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in Text("Ein anderer laufender Plan wird pausiert.") }
        .alert("Dieses Buch ist bereits vorhanden. Dein Lesestand bleibt erhalten.", isPresented: $duplicate) {
            Button("OK") {}
        }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder private func searchResults(_ term: String) -> some View {
        let results = BookSearchResult.matches(in: library.books, activeID: library.active?.id, query: term)
        if results.isEmpty {
            Text("Keine Treffer für „\(term)“.").foregroundStyle(.secondaryText)
        }
        ForEach(results) { result in
            Section {
                VStack(alignment: .leading) {
                    Text(result.title).font(.headline)
                    switch result.status {
                    case .active: Text("Aktiv")
                    case .paused: Text("Pausiert")
                    case .finished: Text("Buch beendet")
                    }
                    if let pages = result.titlePages {
                        Text(bookPages(pages)).font(.footnote)
                    }
                }
                ForEach(result.chapters) { chapter in
                    VStack(alignment: .leading) {
                        Text(chapter.title)
                        Text(bookPages(chapter.pages)).font(.footnote)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder private var libraryContent: some View {
        @Bindable var settings = environment.settings
        if let book = library.active {
            Section {
                Text(book.title).font(.headline)
                let offset = (book.chapters.first?.start ?? 1) - 1
                ProgressView(value: Double(book.position.read - offset), total: Double(book.last - offset))
                Text("\(book.position.read - offset) von \(book.last - offset) Seiten")
            }
            BookSession(book: book, day: day)
            Section {
                if environment.modules.isEnabled(.books) {
                    Toggle("Im Tagesabschluss zeigen", isOn: $settings.booksInEvening)
                }
                if book.position.read < book.last {
                    Button("Plan verschieben") { shift = true; editing = book }
                    Button("Neu verteilen") { shift = false; editing = book }
                    Button("Pausieren") { library.update(book, activate: false) }
                } else {
                    Button("Plan archivieren") { library.update(book, activate: false) }
                }
            } header: {
                Text("Leseplan").foregroundStyle(.secondaryText)
            }
            fileActions(book)
        }
        ForEach(library.books.filter { $0.id != library.active?.id }) { book in
            Section {
                if book.position.read < book.last {
                    Button("Plan fortsetzen") { activating = book }
                } else { Text("Buch beendet") }
                fileActions(book)
            } header: {
                Text(book.title).foregroundStyle(.secondaryText)
            }
        }
        if environment.modules.isEnabled(.books) { importSection }
        cloudSection
        if let error = library.error {
            Section {
                Text(error)
                Button("Schließen") { library.error = nil }
            }
        }
    }

    private var importSection: some View {
        Section {
            if work != nil {
                ProgressView()
                Button("Abbrechen") { work?.cancel() }
            } else {
                Button { choosing = true } label: { Label("PDF aus Dateien wählen", systemImage: "doc.badge.plus") }
                    .accessibilityIdentifier("books.import")
            }
        } footer: {
            Text("Tagwerk prüft ungeschützte PDFs auf diesem Gerät. Bei aktiviertem Abgleich werden Buchdatei, Kapitel, Plan und Lesestand in deiner privaten iCloud gespeichert.").foregroundStyle(.secondaryText)
        }
    }

    private var cloudSection: some View {
        Section {
            if !library.configured { Text("iCloud ist in dieser Version nicht verfügbar.") }
            else if !library.enabled { Text("Abgleich ausgeschaltet. Aktiviere iCloud unter Datensicherung.") }
            else if library.busy { ProgressView("Abgleich läuft …") }
            else {
                if let failure = library.syncError { Text(failure) }
                else if library.pending { Text("Abgleich ausstehend") }
                else { Text("Mit iCloud abgeglichen") }
                if let review = library.review {
                    Button("Lokale Änderungen übernehmen") { library.requestSync(CloudResolution(review: review, choice: .local)) }
                    Button("iCloud-Änderungen übernehmen") { library.requestSync(CloudResolution(review: review, choice: .remote)) }
                } else { Button("Jetzt abgleichen") { library.requestSync() } }
            }
        } header: {
            Text("iCloud").foregroundStyle(.secondaryText)
        }
    }

    @ViewBuilder private func fileActions(_ book: ReadingBook) -> some View {
        DisclosureGroup("Kapitel zusammenfassen") {
            if let ranges = book.schedule?.chapters {
                ForEach(ranges.indices, id: \.self) { index in
                    Button {
                        excerpt = BookExcerpt(book: book, pages: ranges[index])
                    } label: {
                        VStack(alignment: .leading) {
                            Text(book.chapters[index].title)
                            Text(bookPages(ranges[index])).font(.footnote)
                        }
                    }
                }
            }
        }
        DisclosureGroup("Buchdatei") {
            if library.stored(book.id) {
                Text("Offline verfügbar")
                Button("PDF öffnen") { previewURL = library.file(book.id) }
                Button("PDF exportieren") { exporting = library.file(book.id) }
                if library.uploaded(book.id) {
                    Button("Download entfernen") { library.removeDownload(book.id) }
                }
            } else {
                Button("PDF laden") {
                    work = Task {
                        defer { work = nil }
                        do { try await library.download(book.id) }
                        catch { library.error = String(localized: "Download fehlgeschlagen. Prüfe iCloud oder importiere das Original erneut.") }
                    }
                }.disabled(work != nil || !library.enabled)
            }
            Button("Plan exportieren") {
                do {
                    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
                    try JSONEncoder().encode(book).write(to: url, options: [.atomic, .completeFileProtection])
                    exporting = url
                } catch { library.error = error.localizedDescription }
            }
            Button("Buch überall löschen", role: .destructive) { removing = book }
        }
    }

    private func scan(_ url: URL) {
        let copy = library.temporary()
        let today = day
        work = Task {
            defer { work = nil }
            let worker = Task.detached { try BookPDF.scan(url, to: copy, day: today) }
            do {
                let item = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                if library.book(item.id) != nil {
                    try library.install(item, copy: copy)
                    try? FileManager.default.removeItem(at: copy)
                    duplicate = true
                } else { draft = Draft(book: item, url: copy) }
            } catch {
                try? FileManager.default.removeItem(at: copy)
                if !Task.isCancelled { library.error = error.localizedDescription }
            }
        }
    }
}

private struct BookExport: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
