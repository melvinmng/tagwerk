import SwiftUI
import TagwerkCore

/// A sheet to pick a destination in the folder tree. `nil` means the default notes folder or the top level for folders.
struct NoteFolderPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    let store: NoteStore
    let title: LocalizedStringKey
    /// A folder that is being moved: invalid destinations stay visible with a reason.
    let movingFolderID: UUID?
    let currentFolderID: UUID?
    let destinationLock: NoteLock?
    /// Limit the input before building paths, duplicate names or search results.
    let filterFolders: ([NoteFolderInfo]) -> [NoteFolderInfo]
    let onPick: (UUID?) -> Void

    init(store: NoteStore, title: LocalizedStringKey, movingFolderID: UUID? = nil, currentFolderID: UUID? = nil,
         destinationLock: NoteLock? = nil,
         filterFolders: @escaping ([NoteFolderInfo]) -> [NoteFolderInfo] = { $0 },
         onPick: @escaping (UUID?) -> Void) {
        self.store = store
        self.title = title
        self.movingFolderID = movingFolderID
        self.currentFolderID = currentFolderID
        self.filterFolders = filterFolders
        self.destinationLock = destinationLock
        self.onPick = onPick
    }

    var body: some View {
        let infos = filterFolders(store.folders().map(\.info))
        let privateFolderIDs = destinationLock == nil ? [] : store.privateFolderIDs()
        // Folders that only the routines fill (Tagesstart, Tagesabschluss, Dream Log) are no destination for notes.
        // Moving a folder has its own rules (`validateMove`), so they stay visible there, disabled.
        let tree = NoteFolderRules.tree(infos)
        let nodes = tree.flatMap(\.flattened)
            .filter { movingFolderID != nil || $0.folder.role?.acceptsOwnNotes ?? true }
        let search = NoteFolderSearch(query)
        let searchIDs = search.query.isEmpty ? [] : search.matchingIDs(in: tree)
        let matches = search.query.isEmpty ? nodes : nodes.filter { searchIDs.contains($0.id) }
        let groups = Dictionary(grouping: nodes) { SearchText.fold($0.folder.name) }
        let movingFolder = movingFolderID.flatMap { id in infos.first { $0.id == id } }
        let descendants = movingFolder.map { NoteFolderRules.subtreeIDs(of: $0.id, in: infos) } ?? []
        let root = movingFolderID == nil ? String(localized: "Notizen") : String(localized: "Oberste Ordnerebene")
        let rootSymbol = movingFolderID == nil ? "note.text" : "folder"
        NavigationStack {
            List {
                if search.matches(root) {
                    row(name: root, id: nil, depth: 1, symbol: rootSymbol, reason: reason(nil, movingFolder: movingFolder, descendants: descendants))
                }
                ForEach(matches) { node in
                    let duplicate = (groups[SearchText.fold(node.folder.name)]?.count ?? 0) > 1
                    row(name: node.folder.name, id: node.id, depth: search.query.isEmpty ? node.depth : 1,
                        symbol: NotesFoldersView.symbol(for: node.folder.role),
                        path: duplicate || !search.query.isEmpty ? NoteFolderSearch.path(node) : NotesFoldersView.deepFolderContext(node),
                        reason: reason(node.folder, movingFolder: movingFolder, descendants: descendants,
                                       privateFolderIDs: privateFolderIDs))
                }
            }
            .overlay {
                if !search.query.isEmpty && matches.isEmpty && !search.matches(root) {
                    ContentUnavailableView.search(text: search.query)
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

    private func reason(_ target: NoteFolderInfo?, movingFolder: NoteFolderInfo?, descendants: Set<UUID>,
                        privateFolderIDs: Set<UUID> = []) -> String? {
        if let target, destinationLock?.isConcealed(folderID: target.id, privateFolderIDs: privateFolderIDs) == true {
            return String(localized: "Gesperrt")
        }
        guard let movingFolderID else { return nil }
        guard let movingFolder else { return String(localized: "Ordner nicht verfügbar") }
        if movingFolder.role != nil || target?.role != nil { return String(localized: "Systemordner") }
        guard let target, descendants.contains(target.id) else { return nil }
        return target.id == movingFolderID ? String(localized: "Dieser Ordner selbst") : String(localized: "Eigener Unterordner")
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
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if id == currentFolderID {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, NotesFoldersView.folderIndent(depth: depth, typeSize: typeSize))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(reason == nil ? Color.primary : Color.secondaryText)
        .accessibilityAddTraits(id == currentFolderID ? .isSelected : [])
        .disabled(reason != nil)
    }
}
