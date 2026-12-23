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
                let active = store.notes(.all).filter(\.isLocked)
                let trash = store.notes(.trash).filter(\.isLocked)
                if active.isEmpty && trash.isEmpty {
                    ContentUnavailableView("Keine gesperrten Notizen.", systemImage: "lock.open")
                } else {
                    List {
                        if !active.isEmpty {
                            Section {
                                ForEach(active, id: \.id) { note in
                                    NavigationLink {
                                        NoteEditorView(noteID: note.id, store: store, showsAssistant: false)
                                    } label: {
                                        Label(title(of: note), systemImage: "lock")
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                        if !trash.isEmpty {
                            Section {
                                ForEach(trash, id: \.id) { note in
                                    trashedRow(note, store: store)
                                }
                            } header: {
                                Label("Zuletzt gelöscht", systemImage: "trash")
                                    .foregroundStyle(.secondaryText)
                                    .accessibilityLabel("Zuletzt gelöscht")
                                    .accessibilityIdentifier("notes.lock.trash")
                            } footer: {
                                WrappingTextLabel.footnote("Wische nach rechts, um eine Notiz wiederherzustellen.")
                            }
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
        .opaqueNavigationBar()
        .overlay { if lock.protection.isActive, scenePhase != .active { LockCoverView() } }
        .task(id: isHidden) {
            guard isHidden, scenePhase == .active else { return }
            _ = await lock.unlock(reason: NoteLock.reason)
        }
    }

    private func title(of note: NoteRecord) -> String {
        let title = NoteText.title(note.text)
        return title.isEmpty ? String(localized: "Ohne Titel") : title
    }

    // Only the swipe and context actions are available until the note has been restored.
    private func trashedRow(_ note: NoteRecord, store: NoteStore) -> some View {
        Text(title(of: note))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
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
