import SwiftUI
import TagwerkCore

struct StudyChapters: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    let book: ReadingBook
    let target: StudySourceTarget
    let select: (StudySource) -> Void
    let finish: () -> Void

    var body: some View {
        List {
            if phase == .active, environment.modules.isEnabled(.studyGoals),
               environment.modules.isEnabled(.books), environment.books.stored(book.id),
               environment.books.book(book.id) == book, let schedule = book.schedule {
                ForEach(book.chapters.indices, id: \.self) { index in
                    let chapter = book.chapters[index]
                    let pages = schedule.chapters[index]
                    Section {
                        Button {
                            guard phase == .active, environment.books.book(book.id) == book else { return }
                            select(.book(id: book.id, chapterID: chapter.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: chapter.title).font(.headline)
                                Text(verbatim: bookPages(pages)).foregroundStyle(.secondaryText)
                                if target.unit == nil { Label("Als Einheit hinzufügen", systemImage: "plus") }
                                else { Label("Kapitel verknüpfen", systemImage: "link") }
                            }
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        NavigationLink {
                            StudyQuestionPreview(book: book, chapter: chapter, pages: pages, target: target, finish: finish)
                        } label: {
                            Text("Mit Kontrollfragen hinzufügen").fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityLabel("Kontrollfragen für \(chapter.title)")
                    }
                }
            } else {
                Text("Quelle nicht verfügbar")
            }
        }
        .navigationTitle("PDF-Kapitel")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StudyQuestionPreview: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    @Environment(\.locale) private var locale
    @State private var request: Task<Void, Never>?
    @State private var questions: [String] = []
    @State private var failure: String?
    @State private var generation: Int?
    let book: ReadingBook
    let chapter: ReadingBook.Chapter
    let pages: ClosedRange<Int>
    let target: StudySourceTarget
    let finish: () -> Void

    private var allowed: Bool {
        phase == .active && environment.modules.isEnabled(.studyGoals) && environment.modules.isEnabled(.books)
            && environment.books.stored(book.id) && environment.books.book(book.id) == book
            && book.chapters.filter({ $0.id == chapter.id }).count == 1
            && environment.ai.hasLocalFallback
    }

    var body: some View {
        List {
            if allowed {
                Section {
                    Text(verbatim: chapter.title).font(.headline)
                    Text(verbatim: bookPages(pages))
                    Text("Nur dieses Kapitel wird auf deinem iPhone verarbeitet. Wähle keine Kapitel mit privaten Angaben oder Zugangsdaten.")
                    if request != nil {
                        ProgressView("Kontrollfragen werden erstellt …")
                        Button("Abbrechen") { clear() }
                    } else if questions.isEmpty {
                        Button("3 bis 5 Kontrollfragen lokal erstellen") { generate() }
                            .accessibilityIdentifier("study.generateQuestions")
                    }
                }
                if !questions.isEmpty {
                    Section {
                        ForEach(questions, id: \.self) { question in Text(verbatim: question) }
                        Button { accept() } label: {
                            if target.unit?.prompt != nil {
                                Text("Kapitel verknüpfen und bisherige Frage ersetzen")
                            } else {
                                Text("Kapitel mit Fragen übernehmen")
                            }
                        }
                        .accessibilityIdentifier("study.acceptQuestions")
                        Button("Verwerfen", role: .destructive) { clear() }
                    } header: {
                        Text("Vorschau")
                    } footer: {
                        Text("Prüfe die Fragen am Original. Erst nach deiner Bestätigung werden sie mit der Einheit gespeichert und bei aktivem iCloud-Abgleich synchronisiert.")
                    }
                }
                if let failure { Text(failure).foregroundStyle(.secondaryText) }
            } else if !environment.ai.hasLocalFallback {
                if environment.ai.appleModelFallbackEnabled {
                    Text(environment.ai.localModel.availability.detailText)
                } else {
                    Text("Aktiviere das lokale Apple-Modell in den Einstellungen, um Kontrollfragen zu erstellen.")
                }
            } else {
                Text("Quelle nicht verfügbar")
            }
        }
        .navigationTitle("Kontrollfragen")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: allowed) { _, available in if !available { clear() } }
        .onDisappear { clear() }
    }

    private func clear() {
        request?.cancel()
        questions = []
        generation = nil
        failure = nil
    }

    private func generate() {
        guard allowed, request == nil else { return }
        let current = environment.ai.accountGeneration
        generation = current
        failure = nil
        let url = environment.books.file(book.id)
        let id = book.id
        let span = pages
        let operation = StudyQuestionRequest(model: environment.ai.localModel, language: locale.identifier) {
            allowed && generation == current && environment.ai.accountGeneration == current
        }
        request = Task {
            defer { request = nil }
            do {
                guard !StudyPrivacy.sensitive(chapter.title) else { throw StudyQuestionRequest.Failure.sensitive }
                let preview = try await operation.questions {
                    let worker = Task.detached { try BookPDF.studyText(url, bookID: id, pages: span) }
                    return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                }
                try Task.checkCancellation()
                guard allowed, generation == current, environment.ai.accountGeneration == current else { return }
                questions = preview
            } catch {
                guard !Task.isCancelled else { return }
                if error as? StudyQuestionRequest.Failure == .sensitive {
                    failure = String(localized: "Mögliche private Angaben oder Zugangsdaten erkannt. Es wurden keine Fragen übernommen.")
                } else {
                    failure = String(localized: "Für dieses Kapitel konnten keine passenden Kontrollfragen erstellt werden.")
                }
            }
        }
    }

    private func accept() {
        guard allowed, request == nil, !questions.isEmpty, generation == environment.ai.accountGeneration else {
            clear()
            return
        }
        do {
            let store = StudyGoalStore(context: environment.modelContainer.mainContext, settings: environment.settings)
            let source = StudySource.book(id: book.id, chapterID: chapter.id)
            if let unit = target.unit {
                try store.link(source, to: unit.id, in: target.original, books: environment.books, questions: questions)
            } else {
                try store.add(source, in: target.original, books: environment.books, questions: questions)
            }
            finish()
        } catch { failure = String(localized: "Prüfe die Quelle und öffne das Lernziel erneut.") }
    }
}
