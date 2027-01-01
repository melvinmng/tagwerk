import SwiftUI
import TagwerkCore

extension View {
    /// Repeated actions need the book name in VoiceOver and a stable identity across list updates.
    func bookAction(_ action: String, for book: ReadingBook) -> some View {
        lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: 44)
            .accessibilityValue(Text(verbatim: book.title))
            .accessibilityIdentifier("books.\(action).\(book.id)")
    }
}

struct BookSession: View {
    @Environment(AppEnvironment.self) private var environment
    let book: ReadingBook
    let day: PlanDay
    var showsProgress = false
    @State private var excerpt: BookExcerpt?
    @State private var reading: ReadingBook?
    @State private var editing: ReadingBook?
    @State private var shifting = false
    @State private var failure: BookLibrary.UpdateFailure?

    var body: some View {
        let position = book.position
        let sessions = book.sessions
        let due = book.due(day)
        let upcoming = due ? sessions.dropFirst().first : sessions.first
        let calendar = environment.routines.calendar
        let next = due ? day.adding(days: 1, calendar: calendar) : position.next
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(book.title).font(.headline).accessibilityAddTraits(.isHeader)
                if showsProgress {
                    let offset = (book.chapters.first?.start ?? 1) - 1
                    ProgressView(value: Double(position.read - offset), total: Double(book.last - offset))
                        .accessibilityHidden(true)
                    Text("\(position.read - offset) von \(book.last - offset) Seiten").font(.subheadline)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if environment.modules.isEnabled(.books) {
                Button("Im Buch lesen") { reading = environment.books.book(book.id) }
                    .bookAction("reader", for: book)
            }
            if due, let today = sessions.first {
                if position.next < day {
                    let missed = min(sessions.count, position.next.days(to: day, calendar: calendar))
                    Button("Lesetage verpasst: \(missed) · Plan verschieben") { shifting = true }
                        .bookAction("missed", for: book)
                }
                VStack(alignment: .leading) {
                    Text(book.chapter(today.lowerBound)).font(.headline)
                    Text(bookPages(today) + " · " + String(localized: "ca. \(position.minutes(forPages: today.count)) Min."))
                }
                if environment.modules.isEnabled(.books) {
                    BookFocusControls(book: book, day: day, failure: $failure)
                }
                Button("Als gelesen markieren") { Task { await record(today.upperBound) } }
                    .bookAction("read", for: book)
                Button("Heute überspringen") { Task { await record(nil) } }
                    .bookAction("skip", for: book)
            } else if position.action == day {
                if position.skipped { Text("Heute übersprungen") } else { Text("Bis Seite \(position.read) gelesen") }
                if let seconds = book.readingSeconds(on: day) {
                    Text("Lesezeit · \(FocusTimerText.spoken(seconds))")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityValue(Text(verbatim: book.title))
                        .accessibilityIdentifier("books.savedTime.\(book.id)")
                }
            }
            if let suggestion = book.paceSuggestion {
                paceReview(suggestion)
            }
            if let pages = book.excerpt(on: day) {
                Button("Heutigen Abschnitt zusammenfassen") { excerpt = BookExcerpt(book: book, pages: pages) }
                    .bookAction("summary", for: book)
            }
            if let upcoming {
                VStack(alignment: .leading) {
                    Text(next.startDate(in: calendar), style: .date).font(.subheadline)
                    Text(book.chapter(upcoming.lowerBound) + " · " + bookPages(upcoming))
                }.foregroundStyle(.secondaryText)
            } else if !due { Text("Buch beendet") }
            Button("Lesestand ändern") { editing = book }
                .bookAction("progress", for: book)
            if book.canUndo {
                Button("Rückgängig") { save { $0.undo() } }
                    .bookAction("undo", for: book)
            }
        }
        .alert(Text(verbatim: book.title), isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("Schließen") { failure = nil }
        } message: {
            Text(verbatim: failure?.message ?? "")
        }
        .sheet(item: $reading) { BookReader(book: $0, day: day) }
        .sheet(item: $excerpt) { BookSummary(excerpt: $0) }
        .sheet(isPresented: $shifting) { BookPlanEditor(book: book, shift: true, day: day, calendar: calendar) }
        .sheet(item: $editing) { snapshot in
            BookProgressEditor(book: snapshot, day: day)
        }
    }

    private func save(_ change: (inout ReadingBook) -> Void) {
        do { try environment.books.saveUpdate(book, change: change) }
        catch { failure = error }
    }

    @ViewBuilder
    private func paceReview(_ suggestion: ReadingBook.Measurements) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Lesetempo anpassen?").font(.headline)
            Text("\(suggestion.sections) Abschnitte · \(suggestion.pages) Seiten · \(FocusTimerText.spoken(suggestion.seconds))")
            Text("Lesezeit geteilt durch Seiten, auf ganze Minuten gerundet (mindestens eine). Bisher \(book.position.minutesPerPage) Min. pro Seite.")
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: book.title))
        .accessibilityIdentifier("books.pace.\(book.id)")
        Button("\(suggestion.minutesPerPage) Min. pro Seite übernehmen") { save { $0.reviewPace(accept: true) } }
            .bookAction("acceptPace", for: book)
        Button("Bisheriges Lesetempo behalten") { save { $0.reviewPace(accept: false) } }
            .bookAction("keepPace", for: book)
    }

    private func record(_ page: Int?) async {
        do {
            try await environment.books.finishReading(book, through: page, on: day, calendar: environment.routines.calendar)
        } catch { failure = error }
    }
}

private struct BookProgressEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var original: ReadingBook
    @State private var page: Int
    @State private var failure: BookLibrary.UpdateFailure?
    let day: PlanDay

    init(book: ReadingBook, day: PlanDay) {
        _original = State(initialValue: book)
        _page = State(initialValue: book.position.read)
        self.day = day
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Gelesen bis Seite", value: $page, format: .number).keyboardType(.numberPad)
                Button {
                    Task { await save() }
                } label: {
                    if case .write = failure { Text("Erneut versuchen") } else { Text("Speichern") }
                }
                .disabled(failure == .changed || page < (original.chapters.first?.start ?? 1) - 1
                          || page > original.last || page == original.position.read)
                if let failure {
                    BookUpdateFeedback(failure: failure, id: original.id) { latest in
                        original = latest
                        page = latest.position.read
                        self.failure = nil
                    }
                }
            }
            .navigationTitle("Lesestand ändern")
            .toolbar { Button("Abbrechen") { dismiss() } }
        }
    }

    private func save() async {
        do {
            try await environment.books.finishReading(original, through: page, on: day, calendar: environment.routines.calendar)
            dismiss()
        } catch {
            failure = error
        }
    }
}

struct BookUpdateFeedback: View {
    @Environment(AppEnvironment.self) private var environment
    let failure: BookLibrary.UpdateFailure
    let id: String
    let reload: (ReadingBook) -> Void

    var body: some View {
        Text(failure.message).foregroundStyle(.redText)
        if failure == .changed {
            if environment.books.activeIDs.contains(id) {
                Text("Neu laden verwirft deinen Entwurf.")
                Button("Neu laden") {
                    if let latest = environment.books.book(id) { reload(latest) }
                }
            } else if environment.books.book(id) != nil {
                Text("Dieser Leseplan ist pausiert.")
            } else {
                Text("Dieses Buch ist nicht mehr in der Bibliothek.")
            }
        }
    }
}
