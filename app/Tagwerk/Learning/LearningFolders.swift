import SwiftData
import SwiftUI
import TagwerkCore

/// Store the selection with the shared folder, never in a second folder hierarchy.
@MainActor
enum LearningFolders {
    struct Marker: Codable {
        let version: Int
        let paused: Bool
    }

    struct Choice: Identifiable {
        let node: NoteFolderNode
        let metadata: Data?
        let marked: Bool
        var id: UUID { node.id }
        var path: String { NoteFolderSearch.path(node) }
    }

    static func choices(_ folders: [NoteFolderRecord]) -> [Choice] {
        let byID = Dictionary(grouping: folders, by: \.id)
        var own: [NoteFolderInfo] = []
        let decoder = JSONDecoder()
        for rows in byID.values {
            guard rows.count == 1, let folder = rows.first, folder.roleRaw == nil else { continue }
            if let data = folder.learningData {
                // A paused or unrecognized parent also excludes its descendants.
                guard let marker = try? decoder.decode(Marker.self, from: data),
                      marker.version == 1, !marker.paused,
                      let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      fields.count == 2 else { continue }
            }
            own.append(folder.info)
        }
        // Notes recovers orphans. Learning requires a complete chain of user-owned folders.
        let roots = NoteFolderRules.tree(own).filter { $0.folder.parentID == nil }
        return roots.flatMap(\.flattened).map { node in
            let data = byID[node.id]?.first?.learningData
            return Choice(node: node, metadata: data, marked: data != nil)
        }
    }
}

extension NoteStore {
    func markLearningFolder(_ choice: LearningFolders.Choice, marked: Bool) -> Bool {
        guard let rows = try? context.fetch(FetchDescriptor<NoteFolderRecord>()),
              let current = LearningFolders.choices(rows).first(where: { $0.id == choice.id }),
              current.metadata == choice.metadata, current.path == choice.path,
              let folder = rows.first(where: { $0.id == choice.id }) else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if marked {
            guard let data = try? encoder.encode(LearningFolders.Marker(version: 1, paused: false)) else { return false }
            folder.learningData = data
        } else {
            folder.learningData = nil
        }
        guard save(affectsHabits: false) else {
            folder.learningData = current.metadata
            return false
        }
        return true
    }
}

struct LearningFolderSection: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        if environment.modules.isEnabled(.notes) {
            let folders = LearningFolders.choices(environment.notes.folders()).filter(\.marked)
            Section("Lernordner") {
                ForEach(folders) { folder in
                    NavigationLink(value: TasksDestination.learningFolder(folder.id)) {
                        FormActionLabel(verbatim: folder.path, systemImage: "folder")
                    }
                    .accessibilityIdentifier("learning.folder")
                }
                NavigationLink(value: TasksDestination.learningFolders) {
                    FormActionLabel("Lernordner auswählen", systemImage: "folder.badge.gearshape")
                }
                .accessibilityIdentifier("learning.folders")
            }
        }
    }
}

struct LearningFolderPage: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    var id: UUID?

    private var allowed: Bool {
        environment.modules.learningEnabled && environment.modules.isEnabled(.notes)
    }

    var body: some View {
        if allowed {
            let choices = LearningFolders.choices(environment.notes.folders())
            if let id {
                if choices.contains(where: { $0.id == id && $0.marked }) {
                    NotesListView(store: environment.notes, scope: .folder(id))
                } else {
                    Text("Ordner nicht verfügbar").onAppear { dismiss() }
                }
            } else {
                List {
                    Section {
                        if choices.isEmpty { Text("Keine eigenen Ordner gefunden.") }
                        ForEach(choices) { folder in
                            Toggle(isOn: Binding(
                                get: { folder.marked },
                                set: { marked in
                                    guard allowed else { return }
                                    failed = !environment.notes.markLearningFolder(folder, marked: marked)
                                }
                            )) {
                                Text(verbatim: folder.path).fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minHeight: 44)
                        }
                    } footer: {
                        Text("Die ausgewählten Ordner erscheinen auch unter „Lernen“. Deine Notizen bleiben an ihrem Platz.")
                    }
                }
                .navigationTitle("Lernordner")
                .navigationBarTitleDisplayMode(.inline)
                .alert("Änderung nicht gespeichert", isPresented: $failed) {
                    Button("OK") {}
                }
            }
        } else {
            Text("Dieses Modul ist deaktiviert.").onAppear { dismiss() }
        }
    }
}
