import SwiftUI
import TagwerkCore

func bookPages(_ span: ClosedRange<Int>) -> String {
    String(localized: "S. \(span.lowerBound)–\(span.upperBound)")
}

struct BookPlanEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State var book: ReadingBook
    @State private var original: ReadingBook
    @State private var failure: BookLibrary.UpdateFailure?
    let copy: URL?
    let shift: Bool
    @State private var goal = 0
    @State private var date: Date
    @State private var start: Date
    @State private var error: String?
    @State private var preview = false

    init(book: ReadingBook, copy: URL? = nil, shift: Bool = false, day: PlanDay, calendar: Calendar) {
        _original = State(initialValue: book)
        _book = State(initialValue: book)
        self.copy = copy
        self.shift = shift
        let dates = Self.initialDates(book, day: day, calendar: calendar)
        _start = State(initialValue: dates.start)
        _date = State(initialValue: dates.end)
    }

    private static func initialDates(_ book: ReadingBook, day: PlanDay, calendar: Calendar) -> (start: Date, end: Date) {
        let first = book.position.action == day ? day.adding(days: 1, calendar: calendar) : day
        let end = book.position.next.adding(days: max(0, book.sessions.count - 1), calendar: calendar)
        return (first.startDate(in: calendar), max(first, end).startDate(in: calendar))
    }

    private var calendar: Calendar { environment.routines.calendar }
    private var first: PlanDay { PlanDay(date: start, calendar: calendar) }
    private var minimum: Date {
        let day = environment.routines.eveningDay
        return day.adding(days: book.position.action == day ? 1 : 0, calendar: calendar).startDate(in: calendar)
    }
    private var read: Int { copy == nil ? book.position.read : max(1, book.chapters.first?.start ?? 1) - 1 }
    private var budget: Int {
        switch goal {
        case 1: return book.position.budget / max(1, book.position.minutesPerPage)
        case 2:
            let days = first.days(to: PlanDay(date: date, calendar: calendar), calendar: calendar) + 1
            return book.schedule?.budget(after: read, days: days) ?? 0
        default: return book.position.budget
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if copy != nil && !preview { chapters } else { plan }
                if let error { Text(error).foregroundStyle(.redText) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if preview && copy != nil { Button("Zurück") { preview = false } }
                    else { Button("Abbrechen") { dismiss() } }
                }
            }
        }
        .onDisappear { if let copy { try? FileManager.default.removeItem(at: copy) } }
    }

    private var title: String {
        if shift { return String(localized: "Plan verschieben") }
        if copy == nil { return String(localized: "Neu verteilen") }
        return preview ? String(localized: "Plan erstellen") : String(localized: "Kapitel prüfen")
    }

    private var chapters: some View {
        Group {
            Section {
                TextField("Buchtitel", text: $book.title)
                Stepper("Letzte Leseseite: \(book.last)", value: $book.last, in: 1...book.pages)
            } footer: {
                Text("Nutze die Seitenzahlen der PDF-Datei. Prüfe Titel und Startseiten. Wische nach links, um ein Kapitel zu entfernen.").foregroundStyle(.secondaryText)
            }
            Section {
                ForEach($book.chapters) { $chapter in
                    VStack(alignment: .leading) {
                        TextField("Kapiteltitel", text: $chapter.title)
                        HStack {
                            Text("Startseite")
                            TextField("Startseite", value: $chapter.start, format: .number)
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                        if chapter.inferred {
                            Text("Vorschlag · bitte prüfen").font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                }
                .onDelete { book.chapters.remove(atOffsets: $0) }
                Button("Kapitel ergänzen") {
                    book.chapters.append(.init(title: "", start: min(book.last, (book.chapters.last?.start ?? 0) + 1)))
                }
                Button("Nach Startseite sortieren") { book.chapters.sort { $0.start < $1.start } }
            } header: {
                Text("Kapitel").foregroundStyle(.secondaryText)
            }
            if !book.valid { Text("Gib Titel und aufsteigende Startseiten innerhalb des Lesebereichs ein.") }
            Button("Kapitel übernehmen") { preview = true }.disabled(!book.valid)
        }
    }

    private var plan: some View {
        let days = book.schedule?.sessions(after: read, budget: budget) ?? []
        return Group {
            Section {
                DatePicker("Weiter ab", selection: $start, in: minimum..., displayedComponents: .date)
                if shift {
                    LabeledContent("Bisheriges Ende", value: original.position.next.adding(days: max(0, days.count - 1), calendar: calendar)
                        .startDate(in: calendar).formatted(date: .abbreviated, time: .omitted))
                    Text("Alle offenen Abschnitte verschieben sich gemeinsam. Das Tagespensum bleibt gleich.")
                } else {
                    Picker("Ziel", selection: $goal) {
                        Text("Seiten pro Tag").tag(0)
                        Text("Minuten pro Tag").tag(1)
                        Text("Enddatum").tag(2)
                    }
                    if goal == 2 { DatePicker("Fertig bis", selection: $date, in: start..., displayedComponents: .date) }
                    else {
                        Stepper("Tagesziel: \(book.position.budget)", value: $book.position.budget, in: 1...Int.max)
                    }
                    Stepper("Minuten pro Seite: \(book.position.minutesPerPage)", value: $book.position.minutesPerPage, in: 1...Int.max)
                }
            } header: {
                Text(book.title).foregroundStyle(.secondaryText)
            }
            if let failure {
                BookUpdateFeedback(failure: failure, id: original.id, reload: reload)
            }
            if read >= book.last {
                Text("Buch beendet")
            } else if days.isEmpty {
                Text("Wähle mehr Zeit. Jeder Lesetag umfasst mindestens eine Seite und höchstens ein Kapitel.")
            } else {
                Section {
                    LabeledContent("Neues Ende", value: first.adding(days: days.count - 1, calendar: calendar).startDate(in: calendar)
                        .formatted(date: .abbreviated, time: .omitted))
                    if copy != nil && environment.books.active != nil { Text("Der bisherige Plan wird pausiert.") }
                    Button { save() } label: {
                        if case .write = failure { Text("Erneut versuchen") }
                        else if shift { Text("Plan verschieben") }
                        else if copy != nil { Text("Leseplan starten") }
                        else { Text("Offene Seiten neu verteilen") }
                    }
                    .disabled(start < minimum || failure == .changed)
                }
                Section {
                    ForEach(days.indices, id: \.self) { index in
                        VStack(alignment: .leading) {
                            Text(book.chapter(days[index].lowerBound))
                            Text(first.adding(days: index, calendar: calendar).startDate(in: calendar), style: .date)
                            Text(bookPages(days[index]) + " · " + String(localized: "ca. \(days[index].count * book.position.minutesPerPage) Min."))
                                .foregroundStyle(.secondaryText)
                        }
                    }
                } header: {
                    Text("Vorschau").foregroundStyle(.secondaryText)
                }
            }
        }
    }

    private func reload(_ latest: ReadingBook) {
        let dates = Self.initialDates(latest, day: environment.routines.eveningDay, calendar: calendar)
        original = latest
        book = latest
        goal = 0
        start = dates.start
        date = dates.end
        failure = nil
    }

    private func save() {
        let cap = budget
        guard cap > 0 else { return }
        if let copy {
            var item = book
            item.position.read = read
            item.position.budget = cap
            item.position.next = first
            do { try environment.books.install(item, copy: copy) }
            catch { self.error = error.localizedDescription; return }
        } else {
            do {
                try environment.books.saveUpdate(original) { item in
                    item.change {
                        $0.next = first
                        $0.budget = cap
                        $0.minutesPerPage = book.position.minutesPerPage
                    }
                }
            } catch {
                failure = error
                return
            }
        }
        dismiss()
    }
}
