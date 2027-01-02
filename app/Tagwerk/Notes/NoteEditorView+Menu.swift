import SwiftUI
import TagwerkCore

/// The "more" menu of the note editor.
extension NoteEditorView {
    func moreMenu(_ note: NoteRecord?) -> some View {
        Menu {
            // A way into writing without a gesture (the page also offers it as an accessibility action).
            if mode == .view, Self.usesTapToEdit {
                Button { beginEditing(atLine: nil) } label: { Label("Bearbeiten", systemImage: "pencil") }
            }
            Button { findInNote() } label: { Label("In Notiz suchen", systemImage: "magnifyingglass") }
            if let note {
                Button {
                    store.setPinned(noteID, !note.isPinned)
                } label: {
                    Label(note.isPinned ? "Anheftung lösen" : "Anheften", systemImage: note.isPinned ? "pin.slash" : "pin")
                }
                if store.canMoveOpenNote(note, lock: environment.noteLock) {
                    Button {
                        guard let current = store.note(id: noteID), isLoaded, !wasDeleted,
                              store.canMoveOpenNote(current, lock: environment.noteLock) else { return }
                        isTextFocused = false
                        isMovingNote = true
                    } label: { Label("Bewegen", systemImage: "folder") }
                }
            }
            if let note, isLoaded, !wasDeleted, environment.modules.isEnabled(.recall),
               environment.modules.isEnabled(.notes), !note.isLocked, !store.isPrivate(note),
               let source = try? RecallSource(kind: .note, id: noteID), environment.recall.canDetach(source) {
                Button {
                    guard isLoaded, !wasDeleted, environment.recall.canDetach(source),
                          case .present(let current) = store.noteState(id: noteID),
                          current.text == lastSavedText || current.text == text else {
                        failureText = recallMessage(RecallStore.Failure.changed)
                        return
                    }
                    guard saveIfCurrent() else { return }
                    guard current.text == text,
                          let proposal = RecallNoteProposal.make(noteID: noteID, notes: store, recall: environment.recall) else {
                        failureText = String(localized: "Dieser Text kann nicht als Lernkarte übernommen werden.")
                        return
                    }
                    isTextFocused = false
                    recallProposal = proposal
                } label: { Label("Als Lernkarte sichern", systemImage: "rectangle.stack.badge.plus") }
                .accessibilityIdentifier("recall.fromNote")
                if store.attachments != nil, !MarkdownText.attachmentIDs(in: text).isEmpty {
                    Button {
                        guard saveIfCurrent(), environment.recall.canDetach(source) else { return }
                        isTextFocused = false
                        showsLearningMedia = true
                    } label: { Label("Image occlusion", systemImage: "rectangle.dashed") }
                    .accessibilityIdentifier("learning.occlusion")
                }
                if note.kind == .free {
                    Button {
                        guard saveIfCurrent(), environment.recall.canDetach(source) else { return }
                        isTextFocused = false
                        showsLearningOutline = true
                    } label: { Label("Gliederung und Lernkarten", systemImage: "list.bullet.indent") }
                    .accessibilityIdentifier("learning.outline")
                }
            }
            if let note { lockItems(note) }
            if let note, isRecipeNote(note) {
                Button {
                    // The recipe sheet reads the saved text of the note.
                    guard saveIfCurrent() else { return }
                    isAddingToShopping = true
                } label: { Label("Zutaten auf die Einkaufsliste", systemImage: "cart.badge.plus") }
            }
            if let note, RecipeTranslationModel.isOffered(note, store: store) {
                Button {
                    // The translation reads the saved text of the note.
                    guard saveIfCurrent() else { return }
                    translation = RecipeTranslationModel(noteID: noteID, store: store, translator: environment.recipeTranslator,
                                                         recipeLanguage: environment.settings.resolvedRecipeLanguage)
                } label: { Label("Übersetzen …", systemImage: "globe") }
            }
            Section {
                ShareLink(item: text) { Label("Text teilen", systemImage: "square.and.arrow.up") }
                if store.attachments?.hasShareableAttachments(of: noteID, text: text) == true {
                    Button {
                        let urls = store.attachments?.shareableURLs(of: noteID, text: text) ?? []
                        if !urls.isEmpty { inserts.sharing = NoteInsertState.Sharing(urls: urls) }
                    } label: { Label("Anhänge teilen", systemImage: "paperclip") }
                }
            }
            Section {
                // The trash is the way back, so deleting does not ask.
                Button(role: .destructive) {
                    guard saveIfCurrent() else { return }
                    wasDeleted = true
                    store.trash(noteID, undo: environment.undo)
                    dismiss()
                } label: { Label("Löschen", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Mehr")
    }

    /// "Sperren", "Sperre aufheben" and "Jetzt sperren" (NL2a, NL3a). Locking closes the page: the lock is not open for anything the
    /// owner did not check.
    @ViewBuilder
    func lockItems(_ note: NoteRecord) -> some View {
        let lock = environment.noteLock
        let privateFolders = store.privateFolderIDs()
        if note.isLocked {
            Button {
                guard saveIfCurrent() else { return }
                lock.removeLock([noteID], store: store)
            } label: { Label("Sperre aufheben", systemImage: "lock.open") }
            Text(NoteLock.assistantNotice(isUnlocked: !store.lockHoldsBack(true)))
        } else if lock.canLock(note, privateFolderIDs: privateFolders) {
            Button {
                guard saveIfCurrent() else { return }
                lock.requestLock([noteID], store: store, introFor: { lockIntroIDs = $0 })
                // Without the explanation the note is locked now: the page closes. With it, the sheet locks later.
                if !lock.needsIntro { dismiss() }
            } label: { Label("Sperren", systemImage: "lock") }
                .disabled(!lock.canAuthenticate)
            if !lock.canAuthenticate { Text("Richte zuerst einen Code für dein iPhone ein.") }
        }
        if lock.isUnlocked, lock.isProtected(note, privateFolderIDs: privateFolders) {
            Button { lock.lockNow() } label: { Label("Jetzt sperren", systemImage: "lock") }
        }
    }

    /// A note of the folder "Rezepte" that is not locked offers "Zutaten auf die Einkaufsliste".
    func isRecipeNote(_ note: NoteRecord) -> Bool {
        guard note.kind == .free, !note.isLocked, let folderID = note.folderID else { return false }
        return store.folder(id: folderID)?.role == .recipes
    }
}
