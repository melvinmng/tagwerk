import SwiftUI
import TagwerkCore

struct BookSession: View {
    @Environment(AppEnvironment.self) private var environment
    let book: ReadingBook
    let day: PlanDay
    @State private var excerpt: BookExcerpt?
    @State private var editing = false
    @State private var page = 1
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
                    Text(bookPages(today) + " · " + String(localized: "ca. \(today.count * position.minutesPerPage) Min."))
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
            Button("Lesestand ändern") { page = position.read; editing = true }
            if book.canUndo {
                Button("Rückgängig") { environment.books.update(book) { $0.undo() } }
            }
        } header: {
            Label(book.title, systemImage: "books.vertical").foregroundStyle(.secondaryText)
        }
        .sheet(item: $excerpt) { BookSummary(excerpt: $0) }
        .sheet(isPresented: $shifting) { BookPlanEditor(book: book, shift: true, day: day, calendar: calendar) }
        .sheet(isPresented: $editing) {
            NavigationStack {
                Form {
                    TextField("Gelesen bis Seite", value: $page, format: .number).keyboardType(.numberPad)
                    Button("Speichern") { record(page); editing = false }
                        .disabled(page < (book.chapters.first?.start ?? 1) - 1 || page > book.last || page == position.read)
                }
                .navigationTitle("Lesestand ändern")
                .toolbar { Button("Abbrechen") { editing = false } }
            }
        }
    }

    private func record(_ page: Int?) {
        environment.books.update(book) { item in
            item.change {
                if let page { $0.read = page }
                $0.skipped = page == nil
                $0.action = day
                $0.next = day.adding(days: 1, calendar: environment.routines.calendar)
            }
        }
    }
}
