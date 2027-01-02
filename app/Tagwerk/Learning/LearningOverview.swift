import SwiftUI
import TagwerkCore

/// The document title opens the editor. Its count starts practice without changing navigation.
struct LearningOverview: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    let tree: LearningTree
    enum Practice { case due, all, ordered }
    let start: (StudyGoalScope, Practice) -> Void
    @State private var exam: StudyEditorTarget?
    @State private var importing = false
    private enum Editor: Identifiable {
        case outline(UUID), image(UUID), deck(UUID)
        var id: UUID {
            switch self {
            case .outline(let id), .image(let id), .deck(let id): id
            }
        }
    }

    @State private var editor: Editor?
    @State private var created: UUID?
    @State private var collapsed = Set<UUID>()
    @State private var failed = false
    @State private var newFolderParent: UUID?
    @State private var creatingFolder = false
    @State private var folderName = ""

    var body: some View {
        let rows = tree.rows(collapsed: collapsed)
        Section {
            ForEach(rows) { item in
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 4))
                layout {
                    title(item)
                    HStack(spacing: 6) {
                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        if item.count.total > 0 {
                            Button { start(item.scope, .due) } label: {
                                Text("\(item.count.due) fällig").font(.subheadline.weight(.semibold))
                                    .monospacedDigit().frame(minHeight: 44)
                            }
                            .disabled(item.count.due == 0)
                            .accessibilityLabel("\(item.count.due) fällig in \(item.title)")
                            .accessibilityIdentifier("learning.practice")
                        }
                        actions(item)
                    }
                }
                .buttonStyle(.borderless)
                .padding(.leading, CGFloat(min(item.depth, typeSize.isAccessibilitySize ? 2 : 5)) * 10)
            }
            if environment.modules.isEnabled(.notes) {
                Menu {
                    Button("Dokument erstellen", systemImage: "doc.badge.plus") { newDocument(in: nil) }
                        .keyboardShortcut("n", modifiers: .option)
                    Button("Ordner erstellen", systemImage: "folder.badge.plus") { newFolder(in: nil) }
                    Button("Lerninhalte importieren", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Lernordner auswählen", systemImage: "folder.badge.gearshape") {
                        environment.pluginPath.append(.learningFolders)
                    }
                } label: { FormActionLabel("Lernstoff hinzufügen", systemImage: "plus") }
                .accessibilityIdentifier("learning.add")
            }
        } header: {
            Text("Aktuell im Studium")
        }
        .sheet(isPresented: $importing) {
            NavigationStack {
                LearningTransferView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            SheetToolbarButton(.close) { importing = false }
                                .accessibilityIdentifier("learning.transfer.close")
                        }
                    }
            }
        }
        .sheet(item: $exam) { target in
            if environment.modules.isEnabled(.studyGoals) {
                StudyEditor(target: target, store: StudySources(environment: environment).store)
            }
        }
        .sheet(item: $editor, onDismiss: {
            if let created {
                environment.notes.finishEditing(created)
                self.created = nil
            }
        }) { destination in
            switch destination {
            case .outline(let id): LearningOutlineEditor(noteID: id)
            case .image(let id): LearningMediaEditor(noteID: id)
            case .deck(let id): RecallDeckEditor(deck: nil, folderID: id)
            }
        }
        .alert("Ordner erstellen", isPresented: $creatingFolder) {
            TextField("Name", text: $folderName)
            Button("Abbrechen", role: .cancel) {}
            Button("Erstellen") {
                do {
                    guard environment.modules.isEnabled(.notes), environment.modules.isEnabled(.recall) else { return }
                    let row = try environment.notes.createFolder(name: folderName, parentID: newFolderParent)
                    try environment.notes.setLearningFolder(row.id, paused: false)
                    if let newFolderParent { collapsed.remove(newFolderParent) }
                } catch { failed = true }
            }
        }
        .alert("Änderung nicht gespeichert", isPresented: $failed) { Button("OK") {} }
        if !tree.pausedRows.isEmpty {
            Section("Pausiert") {
                ForEach(tree.pausedRows) { item in
                    if case .folder(let id) = item.scope {
                        Button { pause(id, false) } label: {
                            Label { Text(verbatim: item.title) } icon: { Image(systemName: "play.circle") }
                        }
                        .accessibilityHint("Lernordner fortsetzen")
                    }
                }
            }
        }
    }

    @ViewBuilder private func title(_ item: LearningTree.Row) -> some View {
        switch item.scope {
        case .folder(let id):
            Button {
                if !collapsed.insert(id).inserted { collapsed.remove(id) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: collapsed.contains(id) ? "chevron.right" : "chevron.down").font(.caption)
                    Image(systemName: "folder.fill").foregroundStyle(.tint)
                    Text(verbatim: item.title).font(.headline).multilineTextAlignment(.leading)
                }
                .frame(minHeight: 44)
            }
            .accessibilityValue(collapsed.contains(id) ? Text("Eingeklappt") : Text("Aufgeklappt"))
            .accessibilityIdentifier("learning.folder")
        case .note(let id):
            Button { editor = .outline(id) } label: {
                VStack(alignment: .leading) {
                    Label { Text(verbatim: item.title).multilineTextAlignment(.leading) } icon: {
                        Image(systemName: "doc.text")
                    }
                    if item.needsReview {
                        Label("Zuordnung prüfen", systemImage: "exclamationmark.triangle")
                            .font(.subheadline)
                    }
                }
                .frame(minHeight: 44)
            }
            .accessibilityIdentifier("learning.document")
        case .deck(let id):
            NavigationLink {
                RecallPage(deckID: id)
            } label: {
                Label { Text(verbatim: item.title).multilineTextAlignment(.leading) } icon: {
                    Image(systemName: "rectangle.stack")
                }.frame(minHeight: 44)
            }.accessibilityIdentifier("learning.folderDeck")
        default: EmptyView()
        }
    }

    private func actions(_ item: LearningTree.Row) -> some View {
        Menu {
            if item.count.total > 0 {
                Button("Alle Karten üben (\(item.count.total))", systemImage: "rectangle.stack") {
                    start(item.scope, .all)
                }
                Button("In Reihenfolge üben", systemImage: "list.number") {
                    start(item.scope, .ordered)
                }
                if environment.modules.isEnabled(.studyGoals) {
                    Button("Prüfung planen", systemImage: "calendar.badge.plus") {
                        exam = StudyEditorTarget(initialScopes: [item.scope])
                    }
                }
            }
            if case .folder(let id) = item.scope {
                Button("Dokument erstellen", systemImage: "doc.badge.plus") { newDocument(in: id) }
                Button("Stapel anlegen", systemImage: "rectangle.stack.badge.plus") { editor = .deck(id) }
                Button("Neuer Unterordner", systemImage: "folder.badge.plus") { newFolder(in: id) }
                Button("Lernordner pausieren", systemImage: "pause.circle") { pause(id, true) }
            } else if case .note(let id) = item.scope {
                if let note = environment.notes.note(id: id), !MarkdownText.attachmentIDs(in: note.text).isEmpty {
                    Button("Image occlusion", systemImage: "rectangle.dashed") { editor = .image(id) }
                }
                Button("In Notizen öffnen", systemImage: "doc.text") { environment.pluginPath.append(.note(id)) }
            }
        } label: {
            Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Aktionen für \(item.title)")
        .accessibilityIdentifier("learning.actions")
    }

    private func newDocument(in id: UUID?) {
        guard environment.modules.isEnabled(.notes), environment.modules.isEnabled(.recall) else { return }
        if let id, !LearningFolders.choices(environment.notes.folders()).contains(where: { $0.id == id }) {
            failed = true
            return
        }
        let note = environment.notes.createBlank(folderID: id)
        created = note.id
        if let id { collapsed.remove(id) }
        editor = .outline(note.id)
    }

    private func newFolder(in parent: UUID?) {
        newFolderParent = parent
        folderName = ""
        creatingFolder = true
    }

    private func pause(_ id: UUID, _ paused: Bool) {
        do { try environment.notes.setLearningFolder(id, paused: paused) }
        catch { failed = true }
    }
}
