import SwiftUI
import TagwerkCore

func bookPages(_ span: ClosedRange<Int>) -> String {
    String(localized: "S. \(span.lowerBound)–\(span.upperBound)")
}

struct BookPlanEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BookPlanDraft
    @State private var confirmsDiscard = false
    @State private var error: String?
    @State private var failure: BookLibrary.UpdateFailure?
    let copy: URL?
    let shift: Bool

    init(book: ReadingBook, copy: URL? = nil, shift: Bool = false, day: PlanDay, calendar: Calendar) {
        _draft = State(initialValue: BookPlanDraft(book: book, day: day, calendar: calendar))
        self.copy = copy
        self.shift = shift
    }

    private var book: ReadingBook { draft.book }
    private var original: ReadingBook { draft.original }
    private var start: Date { draft.start }
    private var calendar: Calendar { environment.routines.calendar }
    private var first: PlanDay { PlanDay(date: start, calendar: calendar) }
    private var minimum: Date {
        let day = environment.routines.eveningDay
        return day.adding(days: book.position.action == day ? 1 : 0, calendar: calendar).startDate(in: calendar)
    }
    private var read: Int { copy == nil ? book.position.read : max(1, book.chapters.first?.start ?? 1) - 1 }
    private var budget: Int {
        switch draft.goal {
        case 2:
            let days = first.days(to: PlanDay(date: draft.end, calendar: calendar), calendar: calendar) + 1
            return book.schedule?.budget(after: read, days: days) ?? 0
        default: return draft.pagesPerDay
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if copy != nil && !draft.preview { chapters } else { plan }
                if let error { Text(error).foregroundStyle(.redText) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if draft.preview && copy != nil {
                        Button("Zurück") { draft.preview = false }
                    } else {
                        Button("Abbrechen") {
                            if draft.hasChanges { confirmsDiscard = true }
                            else { discard() }
                        }
                    }
                }
            }
        }
        .interactiveDismissDisabled(draft.hasChanges)
        .alert("Änderungen verwerfen?", isPresented: $confirmsDiscard) {
            Button("Weiterbearbeiten", role: .cancel) {}
            Button("Verwerfen", role: .destructive) { discard() }
        }
        .onDisappear { try? BookPlanDraft.removeTemporaryCopy(copy) }
    }

    private func discard() {
        do {
            try BookPlanDraft.removeTemporaryCopy(copy)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private var title: String {
        if shift { return String(localized: "Plan verschieben") }
        if copy == nil { return String(localized: "Neu verteilen") }
        return draft.preview ? String(localized: "Plan erstellen") : String(localized: "Kapitel prüfen")
    }

    private var chapters: some View {
        Group {
            Section {
                TextField("Buchtitel", text: $draft.book.title)
                Stepper("Letzte Leseseite: \(book.last)", value: $draft.book.last, in: 1...book.pages)
            } footer: {
                Text("Nutze die Seitenzahlen der PDF-Datei. Prüfe Titel und Startseiten. Wische nach links, um ein Kapitel zu entfernen.").foregroundStyle(.secondaryText)
            }
            Section {
                ForEach($draft.book.chapters) { $chapter in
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
                .onDelete { draft.book.chapters.remove(atOffsets: $0) }
                Button("Kapitel ergänzen") {
                    let page = min(book.last, (book.chapters.last?.start ?? 0) + 1)
                    draft.book.chapters.append(.init(title: "", start: page))
                }
                Button("Nach Startseite sortieren") { draft.book.chapters.sort { $0.start < $1.start } }
            } header: {
                Text("Kapitel").foregroundStyle(.secondaryText)
            }
            if !book.valid { Text("Gib Titel und aufsteigende Startseiten innerhalb des Lesebereichs ein.") }
            Button("Kapitel übernehmen") { draft.preview = true }.disabled(!book.valid)
        }
    }

    private var plan: some View {
        let days = book.schedule?.sessions(after: read, budget: budget) ?? []
        return Group {
            Section {
                DatePicker("Weiter ab", selection: $draft.start, in: minimum..., displayedComponents: .date)
                if shift {
                    LabeledContent("Bisheriges Ende", value: original.position.next.adding(days: max(0, days.count - 1), calendar: calendar)
                        .startDate(in: calendar).formatted(date: .abbreviated, time: .omitted))
                    Text("Alle offenen Abschnitte verschieben sich gemeinsam. Das Tagespensum bleibt gleich.")
                } else {
                    Picker("Ziel", selection: $draft.goal) {
                        Text("Seiten pro Tag").tag(0)
                        Text("Minuten pro Tag").tag(1)
                        Text("Enddatum").tag(2)
                    }
                    .accessibilityIdentifier("books.goal")
                    if draft.goal == 2 {
                        DatePicker("Fertig bis", selection: $draft.end, in: start..., displayedComponents: .date)
                    } else if draft.goal == 1 {
                        ValueStepper("Minuten pro Tag", value: $draft.dailyMinutes, in: 1...Int.max,
                                     kind: .durationMinutes, display: ValueStepper.minutesText)
                            .accessibilityIdentifier("books.dailyMinutes")
                        if budget > 0 {
                            LabeledContent("Seiten pro Tag", value: budget.formatted())
                                .accessibilityIdentifier("books.resultingPages")
                        } else {
                            Text("Für eine Seite brauchst du mindestens \(book.position.minutesPerPage) Min. pro Tag.")
                                .foregroundStyle(.secondaryText)
                        }
                    } else {
                        ValueStepper("Seiten pro Tag", value: $draft.book.position.budget, in: 1...Int.max) { $0.formatted() }
                            .accessibilityIdentifier("books.dailyPages")
                    }
                    ValueStepper("Minuten pro Seite", value: $draft.book.position.minutesPerPage, in: 1...Int.max,
                                 kind: .durationMinutes, display: ValueStepper.minutesText)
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
                if draft.goal != 1 {
                    Text("Wähle mehr Zeit. Jeder Lesetag umfasst mindestens eine Seite und höchstens ein Kapitel.")
                }
            } else {
                Section {
                    LabeledContent("Neues Ende", value: first.adding(days: days.count - 1, calendar: calendar).startDate(in: calendar)
                        .formatted(date: .abbreviated, time: .omitted))
                    if copy != nil && !environment.books.activeIDs.isEmpty { Text("Andere Lesepläne bleiben aktiv.") }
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
                            Text(bookPages(days[index]) + " · " + String(localized: "ca. \(book.position.minutes(forPages: days[index].count)) Min."))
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
        draft = BookPlanDraft(book: latest, day: environment.routines.eveningDay, calendar: calendar)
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
