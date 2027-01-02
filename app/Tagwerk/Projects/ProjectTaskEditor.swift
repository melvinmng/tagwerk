import SwiftUI
import TagwerkCore

/// Shared by board cards and open items on the project page.
struct ProjectTaskEditor: ViewModifier {
    let reference: ProjectProgressReference
    @Binding var opening: ProjectTaskOpening

    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL
    @State private var failedID: TaskID?
    @State private var editing: TaskItem?
    @State private var containers: [TaskContainer] = []
    @State private var editingMark: ProjectProgressStore.EditMark?

    func body(content: Content) -> some View {
        let request = opening.pending
        content
            .task(id: request) {
                guard let request else { return }
                let taskList = environment.taskList
                let outcome = await request.resolve { id in
                    try await taskList.provider(for: id.source)?.task(id: id)
                }
                guard !Task.isCancelled else { return }
                switch outcome {
                case .edit(let item):
                    let options = item.editableFields.contains(.container) ? await taskList.containers(for: item.id.source) : []
                    guard !Task.isCancelled else { return }
                    containers = options
                    editingMark = environment.projectProgress.editMark(of: reference, task: item.id.rawValue)
                    editing = item
                case .link(let url):
                    openURL(url)
                case .failed(let id):
                    failedID = id
                }
                opening.finish()
            }
            .onDisappear { opening.finish() }
            .alert("Die Aufgabe konnte nicht geladen werden.", isPresented: Binding(
                get: { failedID != nil },
                set: { if !$0 { failedID = nil } }
            ), presenting: failedID) { id in
                Button("Erneut versuchen") { opening.begin(.fetch(id, fallback: nil)) }
                Button("Abbrechen", role: .cancel) {}
            }
            .sheet(item: $editing, onDismiss: { [editingMark] in
                Task {
                    if let editingMark {
                        await environment.projectProgress.reloadAfterEditing(reference, since: editingMark)
                    } else {
                        await environment.projectProgress.load(reference, force: true)
                    }
                }
            }) { item in
                AppTaskEditorSheet(item: item, measuresUsage: true, containers: containers, allowsComments: true, respectsOffline: true)
            }
    }
}
