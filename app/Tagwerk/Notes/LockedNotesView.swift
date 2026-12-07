import SwiftUI
import TagwerkCore

/// Settings → Notizen → "Gesperrte Notizen": every note with the lock mark, titles only. The list opens after the device owner
/// was checked; a tap opens the note, where "Sperre aufheben" is in the menu. A locked note in "Zuletzt gelöscht" is listed
/// as it is there: it does not open, and it can be restored or deleted for good.
struct LockedNotesView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var deletingForGood: [UUID] = []

    var body: some View {
        let lock = environment.noteLock
        let store = environment.notes
        // With the protection off the list is open like the notes themselves.
        let isHidden = lock.protection.isActive && !lock.isUnlocked
        Group {
            if isHidden {
                LockedContentView(kind: .folder) { _ = await lock.unlock(reason: NoteLock.reason) }
            } else {
                List {
                    let notes = store.notes(.all).filter(\.isLocked) + store.notes(.trash).filter(\.isLocked)
                    if notes.isEmpty {
                        Text("Keine gesperrten Notizen.").foregroundStyle(.secondaryText)
                    }
                    ForEach(notes, id: \.id) { note in
                        let title = NoteText.title(note.text)
                        let shownTitle = title.isEmpty ? String(localized: "Ohne Titel") : title
                        if note.deletedAt == nil {
                            NavigationLink {
                                NoteEditorView(noteID: note.id, store: store, showsAssistant: false)
                            } label: {
                                Label(shownTitle, systemImage: "lock")
                            }
                        } else {
                            // Like the list "Zuletzt gelöscht": no editor for a trashed note (it would close on the first edit or
                            // remove the note), but the way back and the final deletion.
                            trashedRow(note, title: shownTitle, store: store)
                        }
                    }
                }
            }
        }
        .confirmationDialog("Notiz endgültig löschen?", isPresented: deletingForGoodBinding, titleVisibility: .visible) {
            Button("Endgültig löschen", role: .destructive) {
                for id in deletingForGood { store.delete(id) }
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .navigationTitle("Gesperrte Notizen")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if lock.protection.isActive, scenePhase != .active { LockCoverView() } }
        .task(id: isHidden) {
            guard isHidden, scenePhase == .active else { return }
            _ = await lock.unlock(reason: NoteLock.reason)
        }
    }

    private func trashedRow(_ note: NoteRecord, title: String, store: NoteStore) -> some View {
        Label(title, systemImage: "trash")
            .swipeActions(edge: .trailing) {
                Button { deletingForGood = [note.id] } label: { Label("Löschen", systemImage: "trash") }.tint(.red)
            }
            .swipeActions(edge: .leading) {
                Button { store.restore(note.id) } label: { Label("Wiederherstellen", systemImage: "arrow.uturn.backward") }.tint(.green)
            }
            .contextMenu {
                Button { store.restore(note.id) } label: { Label("Wiederherstellen", systemImage: "arrow.uturn.backward") }
                Button(role: .destructive) { deletingForGood = [note.id] } label: { Label("Endgültig löschen", systemImage: "trash") }
            }
    }

    private var deletingForGoodBinding: Binding<Bool> {
        Binding(get: { !deletingForGood.isEmpty }, set: { if !$0 { deletingForGood = [] } })
    }
}
