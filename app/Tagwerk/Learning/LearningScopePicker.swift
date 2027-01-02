import SwiftUI
import TagwerkCore

struct LearningScopePicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Binding var selected: [StudyGoalScope]

    var body: some View {
        RecallContent { _ in
            if let library = try? environment.recall.library(forWidget: true),
               let tree = try? environment.recall.tree(in: library, day: environment.recallDay) {
                let rows = tree.rows(collapsed: [])
                List {
                    Section("Ordner und Dokumente") {
                        ForEach(rows) { row in
                            toggle(row.scope, title: row.title)
                                .padding(.leading, CGFloat(min(6, row.depth)) * 10)
                        }
                    }
                    Section("Stapel") {
                        ForEach(library.decks) { deck in
                            toggle(.deck(deck.id), title: deck.name)
                        }
                    }
                    if environment.modules.isEnabled(.books) {
                        Section("Bücher") {
                            ForEach(environment.books.books.filter(\.valid)) { book in
                                DisclosureGroup {
                                    toggle(.book(id: book.id), title: book.title)
                                    ForEach(book.chapters) { chapter in
                                        toggle(.book(id: book.id, chapterID: chapter.id), title: chapter.title)
                                    }
                                } label: { Text(verbatim: book.title) }
                            }
                        }
                    }
                    if environment.modules.isEnabled(.studyGoals) {
                        let linked = environment.recall.taskDocuments(in: tree)
                        let tasks = StudySources(environment: environment).availableTasks.filter { linked[$0.id] != nil }
                        if !tasks.isEmpty {
                            Section("Übungsaufgaben") {
                                ForEach(tasks, id: \.id) { task in toggle(.task(task.id), title: task.title) }
                            }
                        }
                    }
                    if !selected.isEmpty {
                        Button("Auswahl zurücksetzen") { selected.removeAll() }
                    }
                }
            } else {
                Text("Lernkarten nicht lesbar")
            }
        }
        .navigationTitle("Lernstoff auswählen")
    }

    private func toggle(_ scope: StudyGoalScope, title: String) -> some View {
        Toggle(isOn: Binding(get: { selected.contains(scope) }, set: { enabled in
            selected.removeAll { $0 == scope }
            if enabled { selected.append(scope) }
        })) { Text(verbatim: title) }
    }
}

struct LearningTaskPicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Binding var taskID: TaskID?
    @State private var search = ""

    var body: some View {
        List {
            if taskID != nil {
                Button("Verknüpfung entfernen", role: .destructive) {
                    taskID = nil
                    dismiss()
                }
            }
            if environment.modules.isEnabled(.studyGoals) {
                let sources = StudySources(environment: environment)
                ForEach(sources.availableTasks.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }, id: \.id) { task in
                    Button {
                        guard sources.task(task.id) == task else { return }
                        taskID = task.id
                        dismiss()
                    } label: { Text(verbatim: task.title) }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle("Übungsaufgaben")
    }
}
