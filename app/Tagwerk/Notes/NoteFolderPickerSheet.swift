import SwiftUI
import TagwerkCore

/// A sheet with the folder tree to pick a destination for notes or for a folder. `nil` stands for "Notizen".
struct NoteFolderPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let store: NoteStore
    let title: LocalizedStringKey
    /// A folder that is being moved: invalid destinations stay visible with a reason.
    let movingFolderID: UUID?
    let currentFolderID: UUID?
    let destinationLock: NoteLock?
    let onPick: (UUID?) -> Void

    init(store: NoteStore, title: LocalizedStringKey, movingFolderID: UUID? = nil, currentFolderID: UUID? = nil,
         destinationLock: NoteLock? = nil, onPick: @escaping (UUID?) -> Void) {
        self.store = store
        self.title = title
        self.movingFolderID = movingFolderID
        self.currentFolderID = currentFolderID
        self.destinationLock = destinationLock
        self.onPick = onPick
    }

    var body: some View {
        let infos = store.folders().map(\.info)
        let privateFolderIDs = destinationLock == nil ? [] : store.privateFolderIDs()
        // Folders that only the routines fill (Tagesstart, Tagesabschluss, Dream Log) are no destination for notes.
        // Moving a folder has its own rules (`validateMove`), so they stay visible there, disabled.
        let nodes = NoteFolderRules.tree(infos).flatMap(\.flattened)
            .filter { movingFolderID != nil || $0.folder.role?.acceptsOwnNotes ?? true }
        let search = query.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " › ")
        let folders = Dictionary(uniqueKeysWithValues: infos.map { ($0.id, $0) })
        let groups = Dictionary(grouping: nodes) { SearchText.fold($0.folder.name) }
        let matches = nodes.filter { search.isEmpty || Self.path($0.folder, in: folders).localizedStandardContains(search) }
        let root = String(localized: "Notizen")
        NavigationStack {
            List {
                if search.isEmpty || root.localizedStandardContains(search) {
                    row(name: root, id: nil, depth: 1, symbol: "note.text")
                }
                ForEach(matches) { node in
                    let duplicate = (groups[SearchText.fold(node.folder.name)]?.count ?? 0) > 1
                    row(name: node.folder.name, id: node.id, depth: search.isEmpty ? node.depth : 1,
                        symbol: NotesFoldersView.symbol(for: node.folder.role),
                        path: duplicate || !search.isEmpty ? Self.path(node.folder, in: folders) : nil,
                        reason: reason(node.id, infos: infos, privateFolderIDs: privateFolderIDs))
                }
            }
            .overlay {
                if !search.isEmpty && matches.isEmpty && !root.localizedStandardContains(search) {
                    ContentUnavailableView.search(text: search)
                }
            }
            .adaptiveListSearch(text: $query, prompt: Text("Ordner oder Pfad"))
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) { dismiss() }
                }
            }
        }
        .formSheetPresentation(requiresFullHeight: nodes.count > 5)
    }

    static func path(_ folder: NoteFolderInfo, in folders: [UUID: NoteFolderInfo]) -> String {
        var names = [folder.name]
        var visited = Set([folder.id])
        var parent = folder.parentID
        while let id = parent, visited.insert(id).inserted, let ancestor = folders[id] {
            names.append(ancestor.name)
            parent = ancestor.parentID
        }
        return names.reversed().joined(separator: " › ")
    }

    private func reason(_ id: UUID, infos: [NoteFolderInfo], privateFolderIDs: Set<UUID>) -> String? {
        if destinationLock?.isConcealed(folderID: id, privateFolderIDs: privateFolderIDs) == true {
            return String(localized: "Gesperrt")
        }
        guard let movingFolderID else { return nil }
        do {
            try NoteFolderRules.validateMove(movingFolderID, to: id, in: infos)
            return nil
        } catch NoteFolderRules.MoveError.systemFolder {
            return String(localized: "Systemordner")
        } catch NoteFolderRules.MoveError.cycle {
            return id == movingFolderID ? String(localized: "Dieser Ordner selbst") : String(localized: "Eigener Unterordner")
        } catch NoteFolderRules.MoveError.tooDeep {
            return String(localized: "Zu viele Ordnerebenen")
        } catch {
            return String(localized: "Ordner nicht verfügbar")
        }
    }

    private func row(name: String, id: UUID?, depth: Int, symbol: String, path: String? = nil, reason: String? = nil) -> some View {
        Button {
            onPick(id)
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label(name, systemImage: symbol)
                    if let path { Text(path).font(.caption).foregroundStyle(.secondaryText) }
                    if let reason { Text(reason).font(.footnote) }
                }
                Spacer()
                if id == currentFolderID {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, CGFloat(depth - 1) * 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(reason == nil ? Color.primary : Color.secondaryText)
        .accessibilityAddTraits(id == currentFolderID ? .isSelected : [])
        .disabled(reason != nil)
    }
}
