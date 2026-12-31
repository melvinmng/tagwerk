import SwiftUI
import TagwerkCore

struct BookSession: View {
    @Environment(AppEnvironment.self) private var environment
    let book: ReadingBook
    let day: PlanDay
    @State private var excerpt: BookExcerpt?
    @State private var editing: ReadingBook?
    @State private var shifting = false

    var body: some View {
        let position = book.position
        let sessions = book.sessions
        let due = book.due(day)
        let upcoming = due ? sessions.dropFirst().first : sessions.first
        let calendar = environment.routines.calendar
        let next = due ? day.adding(days: 1, calendar: calendar) : position.next
        Section {
            if due, let today = sessions.first {
                if position.next < day {
                    let missed = min(sessions.count, position.next.days(to: day, calendar: calendar))
                    Button("Lesetage verpasst: \(missed) · Plan verschieben") { shifting = true }
                }
                VStack(alignment: .leading) {
                    Text(book.chapter(today.lowerBound)).font(.headline)
                    Text(bookPages(today) + " · " + String(localized: "ca. \(position.minutes(forPages: today.count)) Min."))
                }
                Button("Als gelesen markieren") { record(today.upperBound) }
                    .accessibilityIdentifier("books.read")
                Button("Heute überspringen") { record(nil) }
            } else if position.action == day {
                if position.skipped { Text("Heute übersprungen") } else { Text("Bis Seite \(position.read) gelesen") }
            }
            if let pages = book.excerpt(on: day) {
                Button("Heutigen Abschnitt zusammenfassen") { excerpt = BookExcerpt(book: book, pages: pages) }
            }
            if let upcoming {
                VStack(alignment: .leading) {
                    Text(next.startDate(in: calendar), style: .date).font(.subheadline)
                    Text(book.chapter(upcoming.lowerBound) + " · " + bookPages(upcoming))
                }.foregroundStyle(.secondaryText)
            } else if !due { Text("Buch beendet") }
            Button("Lesestand ändern") { editing = book }
            if book.canUndo {
                Button("Rückgängig") { environment.books.update(book) { $0.undo() } }
            }
        } header: {
            Label(book.title, systemImage: "books.vertical").foregroundStyle(.secondaryText)
        }
        .sheet(item: $excerpt) { BookSummary(excerpt: $0) }
        .sheet(isPresented: $shifting) { BookPlanEditor(book: book, shift: true, day: day, calendar: calendar) }
        .sheet(item: $editing) { snapshot in
            BookProgressEditor(book: snapshot, day: day)
        }
    }

    private func record(_ page: Int?) {
        environment.books.update(book) { item in
            item.recordSession(through: page, on: day, calendar: environment.routines.calendar)
        }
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
                    save()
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

    private func save() {
        do {
            try environment.books.saveUpdate(original) {
                $0.recordSession(through: page, on: day, calendar: environment.routines.calendar)
            }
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
            if environment.books.book(id) != nil {
                Text("Neu laden verwirft deinen Entwurf.")
                Button("Neu laden") {
                    if let latest = environment.books.book(id) { reload(latest) }
                }
            } else {
                Text("Dieses Buch ist nicht mehr in der Bibliothek.")
            }
        }
    }
}
