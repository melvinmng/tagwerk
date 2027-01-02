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
    @State private var reading: ReadingBook?
    @State private var previewURL: URL?
    @State private var choosing = false
    @State private var draft: Draft?
    @State private var work: Task<Void, Never>?
    @State private var removing: ReadingBook?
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
        .sheet(item: $reading) { BookReader(book: $0, day: day) }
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
        .alert("Dieses Buch ist bereits vorhanden. Dein Lesestand bleibt erhalten.", isPresented: $duplicate) {
            Button("OK") {}
        }
        .alert("Bücher", isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } }),
               presenting: library.error) { _ in
            Button("Schließen") { library.error = nil }
        } message: { detail in
            Text(verbatim: detail)
        }
        .onDisappear { work?.cancel() }
    }

    @ViewBuilder private func searchResults(_ term: String) -> some View {
        let results = BookSearchResult.matches(in: library.books, activeID: nil, query: term)
        if results.isEmpty {
            Text("Keine Treffer für „\(term)“.").foregroundStyle(.secondaryText)
        }
        ForEach(results) { result in
            Section {
                VStack(alignment: .leading) {
                    Text(result.title).font(.headline)
                    switch result.status {
                    case .finished: Text("Buch beendet")
                    case .active, .paused:
                        if library.activeIDs.contains(result.id) { Text("Aktiv") } else { Text("Pausiert") }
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
        let books = library.books
        let active = books.filter { library.activeIDs.contains($0.id) }
        if environment.modules.isEnabled(.books), !books.isEmpty {
            Section {
                Toggle("Im Tagesabschluss zeigen", isOn: $settings.booksInEvening)
                    .accessibilityIdentifier("books.evening")
            } footer: {
                Text("Jeder aktive Leseplan hat seinen eigenen Tagesabschnitt.")
                    .foregroundStyle(.secondaryText)
            }
        }
        ForEach(active) { book in
            BookSession(book: book, day: day, reading: $reading, showsProgress: true, excerpt: $excerpt)
            Section {
                if book.position.read < book.last {
                    Button("Plan verschieben") { shift = true; editing = book }
                        .bookAction("shift", for: book)
                    Button("Neu verteilen") { shift = false; editing = book }
                        .bookAction("redistribute", for: book)
                    Button("Pausieren") { library.update(book, activate: false) }
                        .bookAction("pause", for: book)
                } else {
                    Button("Plan archivieren") { library.update(book, activate: false) }
                        .bookAction("archive", for: book)
                }
                fileActions(book)
            } header: {
                Text("Leseplan für „\(book.title)“")
                    .textCase(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.secondaryText)
            }
        }
        ForEach(books.filter { !library.activeIDs.contains($0.id) }) { book in
            Section {
                Text(book.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if book.position.read < book.last {
                    Button("Plan fortsetzen") { library.resume(book, on: day) }
                        .bookAction("resume", for: book)
                } else { Text("Buch beendet") }
                fileActions(book)
            }
        }
        if environment.modules.isEnabled(.books) { importSection }
        cloudSection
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
                else if library.hasPlansAwaitingPDF { Text("Für den vollständigen Abgleich fehlen PDF-Dateien.") }
                else { Text("Mit iCloud abgeglichen") }
                if let conflict = library.conflict {
                    ForEach(conflict.bookIDs, id: \.self) { id in
                        VStack(alignment: .leading) {
                            if let book = conflict.local.books[id] ?? conflict.remote.books[id] {
                                Text(book.title).font(.headline)
                            }
                            if conflict.local.books[id] == nil { Text("Dieses Gerät: gelöscht") }
                            if conflict.remote.books[id] == nil { Text("iCloud: gelöscht") }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .combine)
                    }
                    Button("Lokale Änderungen übernehmen") { library.requestSync(CloudResolution(review: conflict.review, choice: .local)) }
                    Button("iCloud-Änderungen übernehmen") { library.requestSync(CloudResolution(review: conflict.review, choice: .remote)) }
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
        .accessibilityHint(Text(verbatim: book.title))
        DisclosureGroup("Buchdatei") {
            if library.stored(book.id) {
                Text("Offline verfügbar")
                Button("PDF öffnen") { previewURL = library.file(book.id) }
                    .bookAction("open", for: book)
                Button("PDF exportieren") { exporting = library.file(book.id) }
                    .bookAction("exportPDF", for: book)
                if library.uploaded(book.id) {
                    Button("Download entfernen") { library.removeDownload(book.id) }
                        .bookAction("removeDownload", for: book)
                }
            } else if library.uploaded(book.id) {
                Button("PDF laden") {
                    work = Task {
                        defer { work = nil }
                        do { try await library.download(book.id) }
                        catch { library.error = String(localized: "Download fehlgeschlagen. Prüfe iCloud oder importiere das Original erneut.") }
                    }
                }
                .bookAction("download", for: book)
                .disabled(work != nil || !library.enabled)
            } else {
                Text("Importiere dieselbe PDF-Datei, um sie wieder mit diesem Leseplan zu verknüpfen.")
                    .foregroundStyle(.secondaryText)
            }
            Button("Plan exportieren") {
                do {
                    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".json")
                    try JSONEncoder().encode(book).write(to: url, options: [.atomic, .completeFileProtection])
                    exporting = url
                } catch { library.error = error.localizedDescription }
            }
            .bookAction("exportPlan", for: book)
            Button("Buch überall löschen", role: .destructive) { removing = book }
                .bookAction("delete", for: book)
        }
        .accessibilityHint(Text(verbatim: book.title))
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
