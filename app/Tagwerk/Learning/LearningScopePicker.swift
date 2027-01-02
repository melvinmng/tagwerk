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
