import PhotosUI
import QuickLook
import SwiftUI
import TagwerkCore
import UniformTypeIdentifiers

/// One note as a full page: the rendered Markdown, or a text field to write it. It saves by itself: half a second after
/// the last keystroke and when the page closes; a note left without text is removed. Attachments (pictures, files) are
/// inserted as Markdown references at the cursor. It has no navigation stack of its own.
struct NoteEditorView: View {
    @Environment(AppEnvironment.self) var environment
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let noteID: UUID
    let store: NoteStore
    /// Whether the page offers the assistant. The note in its own sheet (`NoteEditorSheet`) does not: the chat is a sheet
    /// over the tabs and cannot appear on top of another sheet.
    let showsAssistant: Bool
    private let initialEditingLine: Int?

    enum Mode { case view, edit }

    @State private var editor = NoteEditorSync()
    var text: String {
        get { editor.text }
        nonmutating set { editor.text = newValue }
    }
    var lastSavedText: String { editor.lastSaved }
    var hasConflict: Bool { editor.conflict != nil }
    @State var isLoaded = false
    @State var wasDeleted = false
    @State var selection: TextSelection?
    @State var mode: Mode = .edit
    @State private var checkedInitialLock = false
    @State private var isFinding = false
    @State private var pendingFind = false
    @FocusState var isTextFocused: Bool
    @State var isChoosingPhotos = false
    @State var photoItems: [PhotosPickerItem] = []
    @State var isTakingPhoto = false
    @State var isChoosingFile = false
    @State var previewURL: URL?
    @State var failureText: String?
    @State var isMovingNote = false
    @State var isAddingToShopping = false
    @State var showsLearningMedia = false
    @State private var editedLearningText: String?
    @State var showsLearningOutline = false
    @State var recallProposal: RecallNoteProposal?
    @State var translation: RecipeTranslationModel?
    @State private var flushID = UUID()
    /// A hint after an action that ends in a sheet ("Als „…“ gesichert.", the result of the shopping list).
    @State var notice: String?
    /// The note waits for the explanation before its first lock (`NoteLockIntroSheet`).
    @State var lockIntroIDs: [UUID] = []
    /// What the insert features put on top of the page (scanner, share sheet, rename prompt).
    @State var inserts = NoteInsertState()
    /// The checkbox line that is about to become a task.
    @State var checkboxTask: CheckboxTaskDraft?
    /// The attachment imports that are still waiting (photos, clipboard, scan); they end when the page goes away or locks.
    @State var imports = NoteImportTasks()

    /// Stage C switch of the line mapping: `false` renders the page without edit links and shows the pencil button again,
    /// so the editor opens with the cursor at the end. A constant, not a setting (decided by the device check).
    static let usesTapToEdit = true

    init(noteID: UUID, store: NoteStore, showsAssistant: Bool = true, initialEditingLine: Int? = nil) {
        self.noteID = noteID
        self.store = store
        self.showsAssistant = showsAssistant
        self.initialEditingLine = initialEditingLine
    }

    var body: some View {
        let note = store.note(id: noteID)
        let lock = environment.noteLock
        let isConcealed = note.map { lock.isConcealed($0, in: store) } ?? false
        let isProtected = note.map { lock.isProtected($0, in: store) } ?? false
        ZStack {
            if isConcealed {
                // Nothing of the note is loaded while it is hidden: the text only reaches this page after the unlock.
                LockedContentView(kind: .note) { _ = await lock.unlock(reason: NoteLock.reason) }
                    .navigationTitle("Notiz")
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                editorBody(note)
            }
        }
        // The app switcher shows no text of a protected note.
        .overlay { if isProtected, scenePhase != .active { LockCoverView() } }
        // The system find field can sit above the cover. Close it even when the editor is already off screen.
        .onChange(of: isConcealed || (isProtected && scenePhase != .active)) { _, hidden in
            if hidden {
                pendingFind = false
                isFinding = false
            }
        }
        .onChange(of: isConcealed) { _, concealed in
            if concealed { synchronize(.refresh) }
        }
        // Ask on entry only. Relocking an open editor must not start another authentication prompt.
        .task {
            guard !checkedInitialLock else { return }
            checkedInitialLock = true
            guard isConcealed, scenePhase == .active else { return }
            _ = await lock.unlock(reason: NoteLock.reason)
        }
        .noteLockIntro(ids: $lockIntroIDs, store: store)
    }

    private func editorContent(_ note: NoteRecord?) -> some View {
        let heading = note.map { NotesListView.editorHeading(for: $0, now: .now, calendar: environment.planning.calendar) }
        return content
            .undoCapsuleHost(.sheet)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let note, mode == .view, isRecipeNote(note) {
                    Button {
                        guard saveIfCurrent() else { return }
                        isAddingToShopping = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "cart.badge.plus")
                                .foregroundStyle(Color.accentColor)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .accessibilityHidden(true)
                            WrappingTextLabel(text: String(localized: "Zutaten auf die Einkaufsliste"), style: .subheadline, bold: true)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Zutaten auf die Einkaufsliste")
                    .padding(.horizontal)
                    .padding(.vertical, 4)
                    .background(.background)
                }
            }
            .navigationTitle(heading?.title ?? String(localized: "Notiz"))
            .navigationSubtitle(heading?.detail ?? "")
            .navigationBarTitleDisplayMode(.inline)
            // The running Bible Study session of this note (BS1b); it takes no space without one.
            .safeAreaInset(edge: .top, spacing: 0) { BibleSessionBar(noteID: noteID, store: store, saveText: saveIfCurrent) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if mode == .edit, isTextFocused, !isFinding { formattingBar(isBibleStudy: note?.kind == .bibleStudy) }
            }
            .toolbar {
                if Self.usesTapToEdit {
                    // The page shows; a tap on its text writes. "Fertig" is the way back.
                    if mode == .edit {
                        ToolbarItem(placement: .confirmationAction) {
                            SheetToolbarButton(.done) { finishEditing() }
                        }
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            switchMode()
                        } label: {
                            Image(systemName: mode == .edit ? "eye" : "pencil")
                        }
                        .accessibilityLabel(mode == .edit ? "Ansicht" : "Bearbeiten")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { moreMenu(note) }
            }
            // The page saves first, so the assistant reads what is on the screen.
            .noteAssistantEntry(.note(noteID), store: store, isEnabled: showsAssistant, beforeOpening: saveIfCurrent)
            .photosPicker(isPresented: $isChoosingPhotos, selection: $photoItems, matching: .images)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                photoItems = []
                imports.start { await addPhotos(items) }
            }
            .fullScreenCover(isPresented: $isTakingPhoto) {
                CameraPicker { image in
                    isTakingPhoto = false
                    if let image { add(image: image) }
                }
                .ignoresSafeArea()
            }
            .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { for url in urls { addFile(url) } }
            }
            .quickLookPreview($previewURL)
            .noteInsertPresentations(inserts, attachments: store.attachments,
                                     actions: NoteInsertActions(onScanFinished: addScan, onDrawingFinished: finishDrawing, onRename: renameAttachment,
                                                                onTableFinished: finishTable, onEditTableAsText: { beginEditing(atLine: $0) }))
            .checkboxTask($checkboxTask, model: environment.taskList, isCurrent: isCurrentCheckboxTask, onCreated: markCheckboxAsTask)
            .alert(notice ?? "", isPresented: noticeBinding) { Button("OK", role: .cancel) {} }
            .sheet(isPresented: $showsLearningMedia) {
                LearningMediaEditor(noteID: noteID)
            }
            .sheet(isPresented: $showsLearningOutline) {
                LearningOutlineEditor(noteID: noteID)
            }
            .sheet(item: $recallProposal) { proposal in
                RecallCardEditor(source: proposal.source, proposedSides: {
                    guard case .present(let current) = store.noteState(id: proposal.source.id) else { return ("", "") }
                    return RecallPrefill.note(current.text) ?? ("", "")
                }, permitsProposal: {
                    proposal.isCurrent(notes: store, recall: environment.recall)
                })
            }
            .sheet(isPresented: $isMovingNote) {
                NoteFolderPickerSheet(store: store, title: "Bewegen nach", currentFolderID: note?.folderID,
                                      destinationLock: environment.noteLock) { target in
                    guard isMovingNote, isLoaded, !wasDeleted else { return }
                    store.moveOpenNote(noteID, to: target, lock: environment.noteLock, beforeMoving: saveText)
                }
            }
            .sheet(isPresented: $isAddingToShopping) {
                RecipeSheet(model: environment.shopping, onFinished: { notice = $0 }, start: .note(noteID))
            }
            .sheet(item: $translation) { model in
                RecipeTranslationSheet(model: model, store: store) { copy in
                    let title = NoteText.title(copy.text)
                    let shown = title.isEmpty ? String(localized: "Ohne Titel") : title
                    notice = String(localized: "Als „\(shown)“ gesichert.")
                }
            }
    }

    private func editorBody(_ note: NoteRecord?) -> some View {
        return ZStack {
            if let conflict = editor.conflict {
                conflictView(conflict).id(conflict)
            } else {
                editorContent(note)
            }
        }
            .alert(failureText ?? "", isPresented: failureBinding) { Button("OK", role: .cancel) {} }
            .onAppear {
                store.registerFlush(id: flushID, noteID: noteID, saveText)
                let firstLoad = !isLoaded
                isLoaded = true
                synchronize(.refresh)
                guard firstLoad, isLoaded, !wasDeleted else { return }
                // A new or empty note, a journal entry that is still the template and a running Bible Study session
                // open for writing; a note with text opens as a page.
                let isRunningSession = store.openSession(noteID: noteID) != nil
                let isUntouched = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    || (note?.kind == .journal && JournalTemplate.isOnlyTemplate(text))
                    || (note?.kind == .free && RecipeNote.isOnlyTemplate(text))
                mode = isRunningSession || isUntouched ? .edit : .view
                guard !hasConflict else { return }
                // A running Bible Study session starts with the cursor below its new section.
                if isRunningSession { selection = TextSelection(insertionPoint: text.endIndex) }
                if let initialEditingLine { beginEditing(atLine: initialEditingLine) }
                resumeTextRecognition()
            }
            .onChange(of: text) { _, value in inserts.finishAttachmentUndo(environment.undo, unlessUnchanged: value) }
            // Debounced saving: every keystroke restarts the wait.
            .task(id: text) {
                guard isLoaded, !wasDeleted, !hasConflict, text != lastSavedText else { return }
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { saveText() }
            }
            .onChange(of: store.revision) { synchronize(.refresh) }
            .onChange(of: note?.text) { synchronize(.refresh) }
            .onDisappear {
                inserts.finishAttachmentUndo(environment.undo)
                NotesNavigationLog.editorDisappeared(noteID: noteID, pathHoldsNote: environment.pluginPath.contains(.note(noteID)))
                store.unregisterFlush(id: flushID)
                guard isLoaded, !wasDeleted else { return }
                let ready = synchronize(.save, leaving: true)
                // A cover or picker can make the editor disappear briefly.
                guard !isTakingPhoto, previewURL == nil, !inserts.isPresenting, !isMovingNote,
                      !showsLearningOutline, !showsLearningMedia, recallProposal == nil else { return }
                imports.cancelAll()
                if ready {
                    updateLearningCards()
                    store.finishEditing(noteID)
                }
            }
    }

    private func conflictView(_ conflict: NoteEditorSync.Conflict) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Dein Entwurf weicht von der gespeicherten Notiz ab. Wähle eine Fassung aus. Die andere wird verworfen.")
                if store.editorDrafts.isTemporary(noteID) {
                    Text("Der Entwurf bleibt nur verfügbar, solange die App läuft.").font(.footnote).foregroundStyle(.secondaryText)
                }
                Text("Dein Entwurf").font(.headline).accessibilityAddTraits(.isHeader)
                versionText(conflict.local)
                Text("Gespeicherte Fassung").font(.headline).accessibilityAddTraits(.isHeader)
                versionText(conflict.stored)
                Button("Entwurf übernehmen") { synchronize(.useDraft(conflict)) }
                    .secondaryFormAction()
                Button("Gespeicherte Fassung behalten") { synchronize(.useStored(conflict)) }
                    .secondaryFormAction()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle("Konflikt")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func versionText(_ value: String) -> some View {
        Text(verbatim: value.isEmpty ? String(localized: "Leer") : value)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    }

    /// A lock or conflict replaces the editor. Its old covers and sheets must not reopen over another version.
    private func resetPresentations() {
        previewURL = nil
        isTakingPhoto = false
        isChoosingPhotos = false
        isChoosingFile = false
        photoItems = []
        isMovingNote = false
        isAddingToShopping = false
        translation = nil
        showsLearningMedia = false
        editedLearningText = nil
        showsLearningOutline = false
        recallProposal = nil
        checkboxTask = nil
        inserts.dismissAll()
        failureText = nil
        notice = nil
    }

    /// The bar above the keyboard; a Bible Study note adds "Als Aufgabe" (#307).
    private func formattingBar(isBibleStudy: Bool) -> some View {
        let onTask: (() -> Void)? = isBibleStudy ? { createTaskAtCursor() } : nil
        return NoteFormattingBar(onFormat: applyFormatting, onHideKeyboard: { isTextFocused = false },
                                 attachments: store.attachments != nil ? AnyView(insertMenu) : nil,
                                 isInTable: isInTableAtCursor, onTable: openTableAtCursor,
                                 onTask: onTask, canCreateTask: isBibleStudy && checkboxTaskTitleAtCursor != nil)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch mode {
        case .edit:
            VStack(alignment: .leading, spacing: 0) {
                gratitudeHeader
                TextEditor(text: $editor.text, selection: $selection)
                    .focused($isTextFocused)
                    .replaceDisabled()
                    .findNavigator(isPresented: $isFinding)
                    // A request from the rendered page needs a mounted text view first.
                    .task(id: pendingFind) {
                        guard pendingFind else { return }
                        await Task.yield()
                        guard !Task.isCancelled, pendingFind else { return }
                        pendingFind = false
                        guard scenePhase == .active, mode == .edit, mayFind else { return }
                        isFinding = true
                    }
                    .onDisappear {
                        pendingFind = false
                        isFinding = false
                    }
                    .submitLabel(.return)
                    .padding(.horizontal, 12)
            }
        case .view:
            VStack(alignment: .leading, spacing: 0) {
                gratitudeHeader
                NoteMarkdownView(markdown: text, attachments: store.attachments,
                                 attachmentDisplays: attachmentDisplays,
                                 onToggleCheckbox: toggleCheckbox, onOpenAttachment: openAttachment,
                                 onEdit: Self.usesTapToEdit ? { beginEditing(atLine: $0) } : nil,
                                 onUnansweredTap: Self.usesTapToEdit ? { fraction in
                                     beginEditing(atLine: NoteEditTarget.approximateLine(fraction: fraction, in: text))
                                 } : nil,
                                 onEditTable: openTable(at:),
                                 contextMenu: pageMenu(for:))
                    .accessibilityAction(named: "Bearbeiten") { if Self.usesTapToEdit { beginEditing(atLine: nil) } }
            }
        }
    }

    /// Name, size and kind of the attachments for the page; read again when recognition of a scan finished (`inserts.revision`).
    private var attachmentDisplays: [UUID: NoteAttachmentDisplay] {
        _ = inserts.revision
        return store.attachments?.displays(of: noteID) ?? [:]
    }

    /// The gratitude of a morning entry stays in the routine record; the editor only shows it as a card above the text.
    @ViewBuilder private var gratitudeHeader: some View {
        let note = store.note(id: noteID)
        let entries = gratitude(of: note)
        if !entries.isEmpty, let day = note?.dayKey.flatMap(NoteDayKey.day) {
            GratitudeCard(entries: entries) { environment.routines.openStart(day) }
                .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private var noticeBinding: Binding<Bool> {
        Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })
    }

    // MARK: Actions

    func saveText() { _ = saveIfCurrent() }

    func saveIfCurrent() -> Bool { synchronize(.save) }

    @discardableResult
    private func synchronize(_ action: NoteEditorSync.Action, leaving: Bool = false) -> Bool {
        guard isLoaded, !wasDeleted else { return false }
        let previous = text
        let changed = text != lastSavedText
        let result = editor.synchronize(action, noteID: noteID, store: store, lock: environment.noteLock)
        switch result {
        case .ready:
            if case .save = action, changed, text == previous { editedLearningText = text }
            if text != previous {
                if mode == .edit {
                    let offset = selection.flatMap { Self.insertionOffset(of: $0, in: previous) } ?? text.count
                    selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: min(offset, text.count)))
                } else {
                    selection = nil
                }
            }
            return true
        case .pending, .concealed:
            if result == .concealed { isLoaded = false }
            inserts.finishAttachmentUndo(environment.undo)
            isTextFocused = false
            selection = nil
            imports.cancelAll()
            resetPresentations()
        case .close:
            NotesNavigationLog.editorClosed(noteID: noteID, reason: "note missing or in the trash")
            imports.cancelAll()
            wasDeleted = true
            if !leaving { dismiss() }
        case .failed:
            failureText = String(localized: "Die Notiz konnte nicht gelesen oder gesichert werden.")
        }
        return false
    }

    /// The character offset of a cursor (a selection of a range counts by its start), or `nil` without one.
    private static func insertionOffset(of selection: TextSelection, in text: String) -> Int? {
        switch selection.indices {
        case .selection(let range): text.distance(from: text.startIndex, to: range.lowerBound)
        default: nil
        }
    }

    private var mayFind: Bool {
        guard isLoaded, !wasDeleted, let note = store.note(id: noteID), note.deletedAt == nil else { return false }
        return !environment.noteLock.isConcealed(note, in: store)
    }

    /// Search the current draft. Unlike a tap on the page, find gives the keyboard to the system search field.
    func findInNote() {
        guard mayFind else { return }
        if mode == .view {
            selection = nil
            mode = .edit
        }
        pendingFind = true
    }

    /// Opens the editor with the cursor at the end of the source line (`nil`: end of the text) and focuses it. The page
    /// shows the same text, so nothing needs saving first and `lastSavedText` stays as it is.
    func beginEditing(atLine line: Int?) {
        let offset = min(line.map { NoteEditTarget.offset(endOfLine: $0, in: text) } ?? text.count, text.count)
        selection = TextSelection(insertionPoint: text.index(text.startIndex, offsetBy: offset))
        mode = .edit
        // The text field exists only after this update; focusing it then brings up the keyboard at the cursor.
        Task { @MainActor in isTextFocused = true }
    }

    /// A button of the formatting bar: changes the text and the selection and saves like any other write of this page, so
    /// the stored text is the one this page wrote itself and no "adopt" follows (`NoteEditorSync`).
    func applyFormatting(_ action: MarkdownFormatting.Action) {
        let offsets: Range<Int> = switch selection?.indices {
        case .selection(let range)?: text.distance(from: text.startIndex, to: range.lowerBound) ..< text.distance(from: text.startIndex, to: range.upperBound)
        default: text.count ..< text.count
        }
        let edit = MarkdownFormatting.apply(action, to: text, selection: offsets)
        text = edit.text
        let lower = edit.text.index(edit.text.startIndex, offsetBy: edit.selection.lowerBound)
        let upper = edit.text.index(edit.text.startIndex, offsetBy: edit.selection.upperBound)
        selection = lower == upper ? TextSelection(insertionPoint: lower) : TextSelection(range: lower ..< upper)
        saveText()
    }

    /// "Fertig" switches to the rendered page only after the save succeeds.
    private func updateLearningCards() {
        defer { editedLearningText = nil }
        guard let editedLearningText, let note = store.note(id: noteID),
              note.text.utf8.elementsEqual(editedLearningText.utf8) else { return }
        do { try environment.recall.updateLearningDocument(noteID) }
        catch { failureText = recallMessage(error) }
    }

    func finishEditing() {
        guard saveIfCurrent() else { return }
        updateLearningCards()
        isTextFocused = false
        mode = .view
    }

    /// Stage C: the pencil button of the bar.
    private func switchMode() {
        if mode == .edit { finishEditing() } else { beginEditing(atLine: nil) }
    }

    /// A tap on a checkbox of the page flips it in the text and saves.
    func toggleCheckbox(_ index: Int) {
        let toggled = MarkdownText.togglingCheckbox(at: index, in: text)
        guard toggled != text else { return }
        text = toggled
        saveText()
    }

    /// A drawing opens in its own large view, everything else in Quick Look.
    func openAttachment(_ id: UUID) {
        if store.attachments?.record(id: id)?.roleRaw == NoteAttachmentStore.Role.drawing.rawValue {
            inserts.cover = .drawingViewer(id)
        } else {
            previewURL = store.attachments?.exportURL(for: id)
        }
    }

    // MARK: Texts

    private var failureBinding: Binding<Bool> {
        Binding(get: { failureText != nil }, set: { if !$0 { failureText = nil } })
    }

    private func gratitude(of note: NoteRecord?) -> [String] {
        guard let note, note.kind == .morning, let day = note.dayKey.flatMap(NoteDayKey.day) else { return [] }
        return environment.routines.value(day).gratitude
    }
}
