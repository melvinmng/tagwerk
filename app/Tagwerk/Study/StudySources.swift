import GitHubKit
import RemindersKit
import SwiftData
import SwiftUI
import TagwerkCore

struct StudySourceTarget: Identifiable {
    let id = UUID()
    let original: StudyGoalArchive
    var unit: StudyUnit?
}

@MainActor
struct StudySources {
    let environment: AppEnvironment

    var store: StudyGoalStore {
        StudyGoalStore(context: environment.modelContainer.mainContext, settings: environment.settings)
    }

    /// Observe device changes for open views, but check live membership even before the next reload.
    private var reminderListIDs: Set<String> {
        _ = environment.deviceSources
        return Set(TaskInboxSnapshot(environment: environment).reminderLists.map(\.id))
    }

    var availableTasks: [TaskItem] {
        let tasks = environment.taskList.items
        let byID = Dictionary(grouping: tasks, by: \.id)
        let lists = tasks.contains { $0.id.source == .reminders } ? reminderListIDs : []
        return tasks.compactMap { task in
            guard byID[task.id]?.count == 1 else { return nil }
            return available(task, reminderLists: lists)
        }
    }

    /// Re-evaluate the provider and selection when the user taps. Never reload remote data here.
    private func available(_ task: TaskItem, reminderLists: Set<String>? = nil) -> TaskItem? {
        let list = environment.taskList
        let settings = environment.settings
        guard !task.isCompleted, list.sourceStates[task.id.source] == .loaded,
              !list.loadingSources.contains(task.id.source), !task.id.source.isRemote || environment.modules.isEnabled(.remote)
        else { return nil }
        switch task.id.source {
        case .local: break
        case .reminders:
            guard (reminderLists ?? reminderListIDs).contains(task.container.id) else { return nil }
        case .github:
            guard let provider = list.provider(for: .github) as? GitHubTaskProvider, provider.login != nil else { return nil }
            let selected = settings.selectedProjectIDs.map(Set.init) ?? provider.defaultSelectedProjectIDs
            guard task.statuses.contains(where: { selected.contains($0.subContainerID) && !GitHubMapping.isDone($0.current) })
            else { return nil }
        case .jira:
            guard let provider = list.provider(for: .jira) as? JiraTaskProvider,
                  provider.api.session.active, provider.isListed(task) else { return nil }
        }
        guard let current = ReminderTaskRead(store: environment.reminderStore, settings: settings).current(task),
              !ChatRegistry.containsCredential(current.title) else { return nil }
        return current
    }

    func task(_ id: TaskID) -> TaskItem? {
        let matches = environment.taskList.items.filter { $0.id == id }
        guard matches.count == 1, let task = matches.first else { return nil }
        return available(task)
    }

    func title(_ source: StudySource) -> String? {
        guard environment.modules.isEnabled(.studyGoals) else { return nil }
        switch source {
        case .note(let id):
            _ = environment.notes.revision
            return try? store.noteTitle(id)
        case .task(let id):
            return task(id)?.title
        case .book(let id, let chapterID):
            guard environment.modules.isEnabled(.books), let book = environment.books.book(id), book.valid,
                  environment.books.stored(id) else { return nil }
            if let chapterID {
                let chapters = book.chapters.filter { $0.id == chapterID }
                guard chapters.count == 1, let chapter = chapters.first else { return nil }
                return book.title + " · " + chapter.title
            }
            return book.title
        }
    }
}

struct StudySourceLabel: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    let source: StudySource

    var body: some View {
        if phase == .active, let title = StudySources(environment: environment).title(source) {
            Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Quelle nicht verfügbar")
        }
    }

    private var symbol: String {
        switch source {
        case .note: "note.text"
        case .book: "book"
        case .task: "checkmark.circle"
        }
    }
}

struct StudySourcePicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var failed = false
    let target: StudySourceTarget

    private var sources: StudySources { StudySources(environment: environment) }

    var body: some View {
        NavigationStack {
            List {
                if phase == .active && environment.modules.isEnabled(.studyGoals) {
                    if let unit = target.unit, !unit.sources.isEmpty {
                        Section("Verknüpfte Quellen") {
                            ForEach(unit.sources.indices, id: \.self) { index in
                                let source = unit.sources[index]
                                VStack(alignment: .leading) {
                                    StudySourceLabel(source: source)
                                    Button("Verknüpfung entfernen", role: .destructive) {
                                        do {
                                            try sources.store.unlink(source, from: unit.id, in: target.original)
                                            dismiss()
                                        } catch { failed = true }
                                    }
                                    .frame(minHeight: 44)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                    Section {
                        if environment.modules.isEnabled(.notes) {
                            NavigationLink("Notizen") { StudyNotePicker(store: sources.store, select: select) }
                        }
                        NavigationLink("Übungsaufgaben") { tasks }
                    } footer: {
                        Text("Notizen und Aufgaben werden nur verknüpft. Ihre Titel sind nur bei aktuellem Zugriff sichtbar.")
                    }
                    if environment.modules.isEnabled(.books) {
                        Section("PDF-Kapitel") {
                            let books = environment.books.books.filter { environment.books.stored($0.id) && $0.valid }
                            if books.isEmpty { Text("Lade zuerst ein PDF im Modul Bücher.") }
                            ForEach(books) { book in
                                NavigationLink {
                                    StudyChapters(book: book, target: target, select: select, finish: { dismiss() })
                                } label: { Text(verbatim: book.title) }
                            }
                        }
                    }
                }
            }
            .navigationTitle(target.unit == nil ? Text("Einheit aus Quelle") : Text("Quellen bearbeiten"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.close) { dismiss() } } }
        }
        .alert("Quelle nicht verfügbar", isPresented: $failed) {
            Button("Schließen") { dismiss() }
        } message: { Text("Prüfe die Quelle und öffne das Lernziel erneut.") }
    }

    private var tasks: some View {
        List {
            if phase == .active && environment.modules.isEnabled(.studyGoals) {
                let items = sources.availableTasks
                if items.isEmpty { Text("Keine verfügbaren offenen Aufgaben.") }
                ForEach(items) { item in
                    Button {
                        guard sources.task(item.id) == item else { failed = true; return }
                        select(.task(item.id))
                    } label: {
                        VStack(alignment: .leading) {
                            Text(verbatim: item.title)
                            Text(verbatim: item.container.name).font(.footnote).foregroundStyle(.secondaryText)
                        }
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .navigationTitle("Übungsaufgaben")
    }

    private func select(_ source: StudySource) {
        guard phase == .active else { return }
        let available: (TaskID) -> Bool = { sources.task($0) != nil }
        do {
            if let unit = target.unit {
                try sources.store.link(source, to: unit.id, in: target.original, books: environment.books, taskAvailable: available)
            } else {
                try sources.store.add(source, in: target.original, books: environment.books, taskAvailable: available)
            }
            dismiss()
        } catch { failed = true }
    }
}

private struct StudyNotePicker: View {
    @Environment(\.scenePhase) private var phase
    @Query(sort: \NoteRecord.updatedAt, order: .reverse) private var notes: [NoteRecord]
    @Query private var folders: [NoteFolderRecord]
    let store: StudyGoalStore
    let select: (StudySource) -> Void

    var body: some View {
        List {
            if phase == .active, store.settings.studyGoalsModuleEnabled, store.settings.notesModuleEnabled != false {
                let choices = availableNotes
                if choices.isEmpty { Text("Keine verfügbaren freien Notizen.") }
                ForEach(choices, id: \.id) { choice in
                    Button { select(.note(choice.id)) } label: {
                        Text(verbatim: choice.title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .navigationTitle("Notizen")
    }

    private var availableNotes: [(id: UUID, title: String)] {
        let byID = Dictionary(grouping: folders, by: \.id)
        let duplicates = Dictionary(grouping: notes, by: \.id)
        return notes.compactMap { note in
            guard duplicates[note.id]?.count == 1,
                  let title = store.visibleTitle(note, folders: { byID[$0] ?? [] }) else { return nil }
            return (note.id, title)
        }
    }
}
