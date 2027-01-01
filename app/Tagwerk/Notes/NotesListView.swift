import SwiftUI
import TagwerkCore

/// The notes of one folder (or of "Alle Notizen", "Zuletzt gelöscht"): search, sorting, selection, quick
/// capture at the bottom, pinning, moving and deleting. It has no navigation stack of its own.
struct NotesListView: View {
    @Environment(AppEnvironment.self) var environment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.locale) private var locale
    let store: NoteStore
    let scope: NotesScope

    @State private var draft = ""
    @State private var draftWasDictated = false
    @State private var voice: VoiceInputModel?
    @State private var searchText = ""
    @State var editMode: EditMode = .inactive
    @State var selection = Set<UUID>()
    @State var movingNoteIDs: [UUID] = []
    @State private var duplicationFailed = false
    @State private var searchPresented = false
    @State private var deletingForGood: NoteTrashDeletion?
    @State private var isStartingBibleStudy = false
    @State private var isCreatingReadingPlan = false
    @State private var endingSession: BibleSessionEndModel?
    @State private var isCreatingRecipe = false
    @State private var importTarget: NotionImportTarget?
    /// Notes that wait for the explanation before their first lock (`NoteLockIntroSheet`).
    @State var lockIntroIDs: [UUID] = []

    init(store: NoteStore, scope: NotesScope = .all) {
        self.store = store
        self.scope = scope
    }

    var isTrash: Bool { scope == .trash }
    private var isSearching: Bool { searchPresented || !searchText.isEmpty }

    /// The system folder of the journal: it opens with "Heute schreiben".
    private var isJournal: Bool {
        if case .folder(let id) = scope { return store.folder(id: id)?.role == .journal }
        return false
    }

    /// The system folder of Bible Study: it opens with "Bible Study starten".
    private var isBibleStudy: Bool {
        if case .folder(let id) = scope { return store.folder(id: id)?.role == .bibleStudy }
        return false
    }

    /// The role of the shown folder, if it is a system folder.
    var folderRole: NoteFolderRole? {
        if case .folder(let id) = scope { return store.folder(id: id)?.role }
        return nil
    }

    /// Whether the quick capture bar is offered: not in the trash and not in folders that only the routines fill.
    private var allowsCapture: Bool { scope.allowsCapture && (folderRole?.acceptsOwnNotes ?? true) }

    private var isFolderProtected: Bool {
        guard case .folder(let id) = scope else { return false }
        return NoteProtection.isProtectedFolder(isPrivateFolder: store.privateFolderIDs().contains(id),
                                                settings: environment.noteLock.protection)
    }

    private var isFolderConcealed: Bool { isFolderProtected && !environment.noteLock.isUnlocked }

    /// A private folder behind the lock shows the lock screen instead of its notes (NO10c, NL3a).
    var body: some View {
        let lock = environment.noteLock
        let notes = visibleNotes
        let visibleIDs = Set(notes.map(\.id))
        Group {
            if isFolderConcealed {
                LockedContentView(kind: .folder) { _ = await lock.unlock(reason: NoteLock.reason) }
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                listBody(notes, visibleIDs: visibleIDs)
            }
        }
        // The app switcher shows no list of a protected folder.
        .overlay { if isFolderProtected, scenePhase != .active { LockCoverView() } }
        // A hidden folder asks once when it appears; a failed or cancelled check leaves the lock screen standing (the system sheet
        // may move the scene to inactive, so the scene phase is not part of the task id).
        .task(id: isFolderConcealed) {
            guard isFolderConcealed, scenePhase == .active else { return }
            _ = await lock.unlock(reason: NoteLock.reason)
        }
        .onChange(of: visibleIDs) { _, visible in
            // Removing a filter must not reselect notes that disappeared from the list.
            selection.formIntersection(visible)
            movingNoteIDs.removeAll { !visible.contains($0) }
            lockIntroIDs.removeAll { !visible.contains($0) }
        }
        .noteLockIntro(ids: visibleLockIntroIDs, store: store)
        .alert(NoteStore.duplicateFailure, isPresented: $duplicationFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder private func listBody(_ notes: [NoteRecord], visibleIDs: Set<UUID>) -> some View {
        let privateFolderIDs = store.privateFolderIDs()
        // "Tagesstart" also lists the days that only have gratitude (NO14); they are display entries, not notes.
        let gratitudeDays = folderRole == .morningRoutine && !isTrash ? environment.routines.gratitudeDays() : [:]
        let morningEntries = folderRole == .morningRoutine && !isTrash
            ? Self.morningEntries(notes: notes, gratitudeDays: gratitudeDays, query: searchText) : []
        let notesByID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let visibleSelection = selection.intersection(visibleIDs)
        let chosen = notes.filter { visibleSelection.contains($0.id) }
        let settings = environment.settings
        let sections = Self.sections(of: notes, order: settings.noteSortOrder,
                                     groupsByDate: settings.noteGroupsByDate && !isTrash && folderRole?.noteKind == nil,
                                     now: .now, calendar: environment.planning.calendar)
        let attachmentIndex = store.attachments?.index() ?? [:]
        let listSelection = Binding(get: { selection.intersection(visibleIDs) },
                                    set: { selection = Set(visibleNotes(withIDs: $0).map(\.id)) })
        List(selection: listSelection) {
            if isJournal, !editMode.isEditing {
                Section {
                    Button { writeToday() } label: {
                        FormActionLabel("Heute schreiben", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.plain)
                }
            }
            if isBibleStudy, !editMode.isEditing {
                bibleStudySection
            }
            if folderRole == .recipes, !editMode.isEditing {
                Section {
                    Button { newRecipe() } label: {
                        FormActionLabel("Neues Rezept", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.plain)
                    Button { isCreatingRecipe = true } label: {
                        FormActionLabel("Rezept mit ChatGPT anlegen", systemImage: "sparkles", tint: .assistantAccent)
                    }
                    .buttonStyle(.plain)
                }
            }
            if notes.isEmpty, morningEntries.isEmpty {
                WrappingTextLabel(text: emptyText, color: UIColor(Color.secondaryText), alignment: .center)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .listRowBackground(Color.clear)
                if let target = notionImportTarget {
                    Section {
                        Button { importTarget = target } label: {
                            FormActionLabel("Aus Notion importieren", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            ForEach(sections) { section in
                Section {
                    if folderRole == .morningRoutine, !isTrash {
                        ForEach(morningEntries, id: \.self) { entry in
                            switch entry {
                            case .note(let id, _):
                                if let note = notesByID[id] {
                                    card(note, attachmentIndex: attachmentIndex, privateFolderIDs: privateFolderIDs).groupedListRow()
                                }
                            case .gratitudeOnly(let day):
                                gratitudeOnlyCard(day, gratitude: gratitudeDays[day] ?? [])
                                    .groupedListRow()
                            }
                        }
                    } else {
                        ForEach(section.notes, id: \.id) {
                            card($0, attachmentIndex: attachmentIndex, privateFolderIDs: privateFolderIDs).groupedListRow()
                        }
                    }
                } header: {
                    if let group = section.group {
                        let order = (isJournal || isBibleStudy) ? settings.noteSortOrder : nil
                        let heading = Self.groupTitle(group, calendar: environment.planning.calendar, order: order)
                        WrappingTextLabel(text: heading, style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
                            .accessibilityAddTraits(.isHeader)
                    } else if isTrash, !notes.isEmpty {
                        Text(Self.trashHeader).textCase(nil)
                    }
                } footer: {
                    if !isTrash, section.id == sections.last?.id {
                        WrappingTextLabel(text: Self.listFootnote(scope: scope, privateFolderIDs: privateFolderIDs),
                                          style: .footnote, color: UIColor(Color.secondaryText))
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(editMode.isEditing ? Self.selectionTitle(visibleSelection.count) : title)
        .navigationBarBackButtonHidden(editMode.isEditing)
        .adaptiveListSearch(text: $searchText, prompt: searchPrompt, isPresented: isTrash ? $searchPresented : nil)
        .onChange(of: searchText) { _, _ in
            if isTrash { deletingForGood = nil }
        }
        .navigationBarTitleDisplayMode(dynamicTypeSize.isAccessibilitySize ? .inline : .automatic)
        .opaqueNavigationBar()
        .scrollEdgeEffectStyle(.hard, for: .top)
        .environment(\.editMode, $editMode)
        .toolbar {
            if editMode.isEditing {
                ToolbarItem(placement: .topBarLeading) {
                    Button(selectAllTitle(visibleIDs)) {
                        toggleSelectAll()
                    }
                    .disabled(visibleIDs.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fertig") { endSelection() }.fontWeight(.semibold)
                }
            } else {
                if isTrash, !isSearching, !notes.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Alle löschen", role: .destructive) { requestTrashDeletion(.all) }
                    }
                }
                if !isTrash || !notes.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { optionsMenu }
                }
            }
        }
        // The notes chat from this list; not in "Zuletzt gelöscht" and not in a private folder.
        .noteAssistantEntry(NoteAssistantEntry.Target(scope: scope), store: store)
        .undoCapsuleHost(.sheet)
        .safeAreaInset(edge: .bottom) {
            if allowsCapture, !editMode.isEditing { captureBar }
            if editMode.isEditing {
                // A bottom toolbar can overlap the tab bar and route taps to a different tab.
                VStack(spacing: 4) {
                    if !isTrash && !chosen.isEmpty {
                        lockSelectionButton(chosen)
                            .buttonStyle(.borderedProminent)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { selectionActions(chosen) }
                            .labelStyle(.titleOnly)
                            .fixedSize(horizontal: true, vertical: false)
                        HStack { selectionActions(chosen) }
                            .labelStyle(.iconOnly)
                            .imageScale(.large)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal).padding(.vertical, 6).background(.bar)
            }
        }
        .noteTrashConfirmation($deletingForGood) { deletion in
            guard let current = deletion.restricted(to: visibleNotes) else { return }
            let removed = store.deleteFromTrash(current, lock: environment.noteLock)
            selection.subtract(removed)
        }
        .sheet(isPresented: $isCreatingRecipe) {
            RecipeNoteSaveSheet(store: store) { noteID in environment.pluginPath.append(.note(noteID)) }
        }
        .sheet(item: $endingSession) { model in
            BibleSessionEndSheet(model: model) {}
        }
        .sheet(isPresented: $isStartingBibleStudy) {
            BibleStudyStartSheet(store: store) { noteID in environment.pluginPath.append(.note(noteID)) }
        }
        .sheet(isPresented: $isCreatingReadingPlan) {
            BibleReadingPlanSheet(store: store) { _ in environment.pluginPath.append(.readingPlan) }
        }
        .sheet(item: $importTarget) { target in
            // The list is already the folder, so "Zum Tagebuch" only closes the sheet.
            NotionImportView(fixedTarget: target)
        }
        .sheet(isPresented: movingBinding) {
            NoteFolderPickerSheet(store: store, title: "Bewegen nach") { target in
                withUnlockedNoteIDs(visibleNotes(withIDs: Set(movingNoteIDs))) { ids in
                    store.move(noteIDs: ids, to: target)
                    selection.subtract(ids)
                    if selection.isEmpty { editMode = .inactive }
                }
            }
        }
        .onAppear {
            store.purgeExpired(calendar: environment.planning.calendar)
            prepareVoice()
            startRequestedDictation()
            openRequestedBibleStudyStart()
        }
        .onChange(of: environment.router.dictationRequested) { _, _ in startRequestedDictation() }
        .onChange(of: environment.router.bibleStudyStartRequested) { _, _ in openRequestedBibleStudyStart() }
        .onDisappear { voice?.cancel() }
    }

    // MARK: Content

    /// "Bible Study starten" and the sessions that are still open.
    @ViewBuilder private var bibleStudySection: some View {
        Section {
            Button { isStartingBibleStudy = true } label: {
                FormActionLabel("Bible Study starten", systemImage: "book.pages")
            }
            .buttonStyle(.plain)
            readingPlanRow
            ForEach(store.openSessions().sorted { $0.startedAt > $1.startedAt }, id: \.id) { session in
                HStack {
                    Button { environment.pluginPath.append(.note(session.noteID)) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.sessionTitle(session)).foregroundStyle(.primary)
                            Text("Sitzung läuft").font(.caption).foregroundStyle(.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button("Abschließen") { complete(session) }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    /// The reading plan (#239) under "Bible Study starten": the overview while a plan exists, else the way to create one.
    @ViewBuilder private var readingPlanRow: some View {
        let calendar = environment.planning.calendar
        let offer = store.readingPlanOffer(today: environment.routines.eveningDay, calendar: calendar)
        let existing = store.activeReadingPlan ?? store.latestClosedReadingPlan
        let title = existing == nil ? String(localized: "Leseplan anlegen") : String(localized: "Leseplan")
        let subtitle = readingPlanSubtitle(offer: offer, existing: existing, calendar: calendar)
        Button {
            if existing == nil { isCreatingReadingPlan = true } else { environment.pluginPath.append(.readingPlan) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                FormActionLabel(verbatim: title, systemImage: "list.bullet.rectangle")
                if let subtitle {
                    WrappingTextLabel(text: subtitle, style: .subheadline, color: UIColor(Color.secondaryText))
                        .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 38)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The name stays the label and the second line is the value, like the rows of "Zeit mit Gott".
        .accessibilityLabel(title)
        .accessibilityValue(subtitle ?? "")
        .accessibilityIdentifier("readingPlan.row")
    }

    private func readingPlanSubtitle(offer: ReadingPlanOffer?, existing: BibleReadingPlanRecord?, calendar: Calendar) -> String? {
        guard let existing else { return String(localized: "Ein Buch in festen Abschnitten lesen") }
        if let offer { return BibleReadingPlanText.rowSubtitle(offer, calendar: calendar, locale: locale) }
        guard let book = BibleBooks.book(key: existing.book) else { return nil }
        return BibleReadingPlanText.closedRowSubtitle(book: book, isFinished: existing.plan?.isFinished ?? false, locale: locale)
    }

    /// "Abschließen" of an open session asks "Bis wohin gelesen?" like the bar in the note; a passage typed as free text has
    /// nothing to ask for.
    private func complete(_ session: BibleStudySessionRecord) {
        guard let model = BibleSessionEndModel(session: session, store: store) else {
            store.completeSession(session.id)
            return
        }
        if model.asksForEnd { endingSession = model } else { model.complete() }
    }

    /// "Römer 3,21-31".
    static func sessionTitle(_ session: BibleStudySessionRecord, locale: Locale = .current) -> String {
        let name = BibleBooks.book(key: session.book)?.name(locale: locale) ?? ""
        return session.passage.isEmpty ? name : name + " " + session.passage
    }

    /// "Neues Rezept": a note with the skeleton of a recipe in the folder "Rezepte", opened for writing.
    private func newRecipe() {
        guard let note = RecipeNoteWriter.createBlank(language: environment.settings.resolvedRecipeLanguage, store: store) else { return }
        environment.pluginPath.append(.note(note.id))
    }

    /// Opens the entry of today (rule 10: before 04:00 it is still yesterday's), created from the template if needed.
    private func writeToday() {
        let day = RoutineSchedule.routineDay(at: .now, calendar: environment.planning.calendar)
        let entry = store.openJournalEntry(dayKey: NoteDayKey.string(day))
        environment.pluginPath.append(.note(entry.id))
    }

    private var visibleNotes: [NoteRecord] {
        guard !isFolderConcealed else { return [] }
        let privateFolderIDs = store.privateFolderIDs()
        let notes = store.notes(scope.filter, sortedBy: environment.settings.noteSortOrder,
                                ascending: environment.settings.noteSortAscending)
            .filter { matchesSearch($0, privateFolderIDs: privateFolderIDs) }
        // The entries of a routine folder are days: newest day first, not by change date.
        return folderRole?.noteKind == nil ? notes : Self.byDayDescending(notes)
    }

    private func visibleNotes(withIDs ids: Set<UUID>) -> [NoteRecord] {
        guard !ids.isEmpty else { return [] }
        return visibleNotes.filter { ids.contains($0.id) }
    }

    var selectedNotes: [NoteRecord] { visibleNotes(withIDs: selection) }

    private func selectAllTitle(_ visibleIDs: Set<UUID>) -> LocalizedStringKey {
        if !visibleIDs.isEmpty, selection.isSuperset(of: visibleIDs) { return "Keine auswählen" }
        return searchText.isEmpty ? "Alle auswählen" : "Treffer auswählen"
    }

    private func toggleSelectAll() {
        let ids = Set(visibleNotes.map(\.id))
        selection = selection.isSuperset(of: ids) ? [] : ids
    }

    /// The search field of the list: a hidden note matches by its title only (NL4a), everything else by its text.
    private func matchesSearch(_ note: NoteRecord, privateFolderIDs: Set<UUID>) -> Bool {
        let isConcealed = environment.noteLock.isConcealed(note, privateFolderIDs: privateFolderIDs)
        return Self.matchesSearch(note, gratitude: isConcealed ? [] : gratitude(of: note), query: searchText, titleOnly: isConcealed)
    }

    private var title: String {
        switch scope {
        case .all: String(localized: "Alle Notizen")
        case .standard: String(localized: "Notizen")
        case .trash: String(localized: "Zuletzt gelöscht")
        case .folder(let id): store.folder(id: id)?.name ?? String(localized: "Notizen")
        }
    }

    /// TB4b: the empty journal or Bible Study folder offers the import with its target already chosen.
    private var notionImportTarget: NotionImportTarget? {
        guard searchText.isEmpty, !isTrash, !editMode.isEditing else { return nil }
        return isJournal ? .journal : isBibleStudy ? .bibleStudy : nil
    }

    private var searchPrompt: Text {
        switch folderRole {
        case .recipes: Text("Rezepte durchsuchen")
        case .journal: Text("Tagebuch durchsuchen")
        default: Text("Notizen durchsuchen")
        }
    }

    private var emptyText: String {
        if !searchText.isEmpty {
            return folderRole == .recipes ? String(localized: "Keine Rezepte gefunden.") : String(localized: "Keine Notizen gefunden.")
        }
        if isTrash { return String(localized: "Keine gelöschten Notizen.") }
        if editMode.isEditing { return String(localized: "Noch keine Einträge") }
        switch folderRole {
        case .recipes: return String(localized: "Hier findest du deine gespeicherten Rezepte.")
        case .morningRoutine: return String(localized: "Hier siehst du deine Morgennotizen und wofür du dankbar bist.")
        case .eveningRoutine: return String(localized: "Hier erscheinen deine Gedanken aus dem Tagesabschluss.")
        case .dreamLog: return String(localized: "Hier erscheinen die Träume, die du im Tagesstart festhältst.")
        case .journal, .bibleStudy: return String(localized: "Noch keine Einträge")
        case .brainDump, nil: return String(localized: "Noch keine Notizen. Schreib oder diktiere unten die erste.")
        }
    }

    // MARK: Cards

    private func card(_ note: NoteRecord, attachmentIndex: [UUID: NoteAttachmentRecord], privateFolderIDs: Set<UUID>) -> some View {
        let lock = environment.noteLock
        // A hidden note shows its title only: no preview, no thumbnail, no count of attachments (NL3a).
        let isConcealed = lock.isConcealed(note, privateFolderIDs: privateFolderIDs)
        let attachmentInfo = isConcealed ? NoteAttachmentStore.CardInfo() : NoteAttachmentStore.cardInfo(text: note.text, index: attachmentIndex)
        let isJournalEntry = note.kind == .journal
        // The entries of the routine folders are named by their day.
        let isRoutineEntry = folderRole?.noteKind != nil
        let calendar = environment.planning.calendar
        let title = isJournalEntry ? Self.journalTitle(note, calendar: calendar)
            : isRoutineEntry ? Self.routineTitle(note, calendar: calendar) : NoteText.title(note.text)
        let preview = isConcealed ? Self.lockedPreview()
            : isJournalEntry ? JournalTemplate.contentLines(note.text).prefix(2).joined(separator: "\n")
            : isRoutineEntry ? Self.routinePreview(note, gratitude: gratitude(of: note))
            : textPreview(note, query: searchText)
        return Button {
            // In selection mode the list itself toggles the row; a tap must not also open the note.
            guard !editMode.isEditing, !isTrash else { return }
            environment.pluginPath.append(.note(note.id))
        } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        WrappingTextLabel(text: title, bold: true, lineLimit: dynamicTypeSize.isAccessibilitySize ? 0 : 2)
                        // The open lock marks a locked note that is unlocked (or whose protection is off) right now.
                        if note.isLocked, !isConcealed {
                            Image(systemName: "lock.open").font(.footnote).foregroundStyle(.secondaryText).accessibilityHidden(true)
                        }
                        if isTrash, let deletedAt = note.deletedAt { trashBadge(deletedAt: deletedAt) }
                        if attachmentInfo.fileCount > 0 {
                            Label("\(attachmentInfo.fileCount)", systemImage: "paperclip")
                                .font(.footnote).foregroundStyle(.secondaryText).labelStyle(.titleAndIcon)
                                .accessibilityLabel("Dateien angehängt: \(attachmentInfo.fileCount)")
                        }
                        if note.isPinned {
                            Image(systemName: "pin.fill").font(.footnote).foregroundStyle(.secondaryText)
                                .accessibilityLabel("Angeheftet")
                        }
                    }
                    if isConcealed {
                        Label(preview, systemImage: "lock.fill").font(.subheadline).foregroundStyle(.secondaryText)
                    } else if !preview.isEmpty {
                        WrappingTextLabel(text: preview, style: .subheadline, color: UIColor(Color.secondaryText),
                                          lineLimit: dynamicTypeSize.isAccessibilitySize ? 0 : 3)
                    }
                    WrappingTextLabel(text: footerText(for: note), style: .caption1, color: UIColor(Color.secondaryText))
                }
                if let imageID = attachmentInfo.firstImageID, let thumbnail = store.attachments?.thumbnail(for: imageID) {
                    Image(uiImage: thumbnail).resizable().scaledToFill().frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
                }
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        // Without this the whole row takes the accent colour of a button (#173).
        .buttonStyle(.plain)
        .tag(note.id)
        .accessibilityValue(note.isLocked ? (isConcealed ? Text("gesperrt") : Text("entsperrt")) : Text(""))
        .swipeActions(edge: .trailing) {
            if isTrash {
                Button { requestTrashDeletion(.selected([note.id])) } label: { Label("Löschen", systemImage: "trash") }.tint(.red)
            } else {
                // The trash is the way back, so deleting does not ask; a hidden note asks the device owner first (rule 7).
                Button { lock.afterUnlock(whenConcealed: isConcealed) { store.trash(note.id, undo: environment.undo) } } label: { Label("Löschen", systemImage: "trash") }.tint(.red)
                if note.kind == .free {
                    Button { lock.afterUnlock(whenConcealed: isConcealed) { movingNoteIDs = [note.id] } } label: { Label("Bewegen", systemImage: "folder") }.tint(.indigo)
                }
            }
        }
        .swipeActions(edge: .leading) {
            if isTrash {
                Button { store.restore(note.id) } label: { Label("Wiederherstellen", systemImage: "arrow.uturn.backward") }.tint(.green)
            } else {
                Button {
                    store.setPinned(note.id, !note.isPinned)
                } label: {
                    Label(note.isPinned ? "Anheftung lösen" : "Anheften", systemImage: note.isPinned ? "pin.slash" : "pin")
                }
                .tint(.orange)
            }
        }
        .contextMenu {
            if isTrash {
                Button { store.restore(note.id) } label: { Label("Wiederherstellen", systemImage: "arrow.uturn.backward") }
                Button(role: .destructive) { requestTrashDeletion(.selected([note.id])) } label: { Label("Endgültig löschen", systemImage: "trash") }
            } else {
                Button { store.setPinned(note.id, !note.isPinned) } label: {
                    Label(note.isPinned ? "Anheftung lösen" : "Anheften", systemImage: note.isPinned ? "pin.slash" : "pin")
                }
                if note.kind == .free {
                    Button { lock.afterUnlock(whenConcealed: isConcealed) { movingNoteIDs = [note.id] } } label: { Label("Bewegen", systemImage: "folder") }
                }
                if !editMode.isEditing, store.canDuplicate(note) {
                    Button("Duplizieren", systemImage: "plus.square.on.square") {
                        if let copy = store.duplicate(note.id) {
                            environment.pluginPath.append(.note(copy.id))
                        } else {
                            duplicationFailed = true
                        }
                    }
                }
                lockItems(note, privateFolderIDs: privateFolderIDs)
                // The text of a hidden note is not shared.
                if !isConcealed {
                    ShareLink(item: note.text) { Label("Teilen", systemImage: "square.and.arrow.up") }
                }
                Button(role: .destructive) { lock.afterUnlock(whenConcealed: isConcealed) { store.trash(note.id, undo: environment.undo) } } label: { Label("Löschen", systemImage: "trash") }
            }
        }
    }

    /// The card of a day that only has gratitude: the day, the gratitude and where it comes from. A tap opens its page;
    /// the entry cannot be pinned, moved, selected or deleted (the gratitude is cleared in the morning routine).
    private func gratitudeOnlyCard(_ day: PlanDay, gratitude: [String]) -> some View {
        let calendar = environment.planning.calendar
        return Button {
            guard !editMode.isEditing else { return }
            environment.pluginPath.append(.morningDay(day))
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.routineTitle(day: day, calendar: calendar)).font(.body.weight(.semibold)).foregroundStyle(.primary)
                Text(Self.gratitudeLine(gratitude)).font(.subheadline).foregroundStyle(.secondaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                Text(Self.gratitudeOnlyFooter(day: day, calendar: calendar)).font(.caption).foregroundStyle(.secondaryText)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .selectionDisabled()
    }

    private func gratitude(of note: NoteRecord) -> [String] {
        guard note.kind == .morning, let day = note.dayKey.flatMap(NoteDayKey.day) else { return [] }
        return environment.routines.value(day).gratitude
    }

    /// In the trash the footer names the day of the deletion and the folder; elsewhere the usual change date or origin.
    private func footerText(for note: NoteRecord) -> String {
        guard isTrash else { return Self.footer(for: note, now: .now, calendar: environment.planning.calendar) }
        let folderName = note.folderID.flatMap { store.folder(id: $0)?.name } ?? String(localized: "Notizen")
        return Self.trashFooter(for: note, folderName: folderName, now: .now, calendar: environment.planning.calendar)
    }

    /// "noch 3 Tage"; from the last week on with the clock and in the warning colour, so the colour is not the only sign.
    private func trashBadge(deletedAt: Date) -> some View {
        let days = NoteFolderRules.daysLeft(deletedAt: deletedAt, now: .now, calendar: environment.planning.calendar)
        let isUrgent = days < Self.trashWarningDays
        return HStack(spacing: 3) {
            if isUrgent { Image(systemName: "clock") }
            Text(Self.daysLeftText(days))
        }
        .font(.footnote)
        .foregroundStyle(isUrgent ? Color.orangeText : Color.secondaryText)
        .accessibilityElement(children: .combine)
    }

    // MARK: Quick capture

    /// The top action opens a template or session. Quick capture always creates a free note.
    private var capturePrompt: LocalizedStringResource {
        switch folderRole {
        case .journal, .recipes: "Notiz ohne Vorlage"
        case .bibleStudy: "Notiz ohne Sitzung"
        default: "Neue Notiz"
        }
    }

    private var captureBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let voice { VoiceNoticeRow(voice: voice) }
            if let voice, voice.isRecording {
                VoiceRecordingBar(voice: voice)
            } else {
                HStack(alignment: .bottom, spacing: 4) {
                    WrappingFieldPrompt(capturePrompt, isEmpty: draft.isEmpty) {
                        TextField("", text: $draft, axis: .vertical)
                            .lineLimit(1...5)
                            .padding(.vertical, 8)
                    }
                    if environment.settings.voiceInputEnabled, let voice {
                        VoiceMicrophoneButton(voice: voice, isEnabled: true,
                                              language: environment.settings.dictationLanguage(at: .notes))
                    }
                    if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            save(draft, dictated: draftWasDictated)
                        } label: {
                            Image(systemName: "arrow.up.circle.fill").font(.title)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .touchTargetLabel()
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Notiz sichern")
                    }
                }
                .padding(.leading, 14).padding(.trailing, 6)
                .background(Color.secondaryText.opacity(0.10), in: RoundedRectangle(cornerRadius: 22))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color(uiColor: .systemGroupedBackground))
        .keepsKeyboardOnTap()
        .onChange(of: draft) { _, newValue in
            if newValue.isEmpty { draftWasDictated = false }
        }
    }

    /// "Notiz diktieren" (control): the recording starts as if the microphone was tapped. The request is used up even
    /// when dictation is off, so it cannot start a recording later.
    private func startRequestedDictation() {
        // Only the list of Brain Dump takes the request; another list that is still on screen while the path changes
        // must not start a recording into the wrong folder.
        guard folderRole == .brainDump, environment.router.dictationRequested else { return }
        let wanted = environment.router.takeDictationRequest()
        if wanted, allowsCapture, environment.settings.voiceInputEnabled { voice?.tapMicrophone() }
    }

    /// The Bible Study reminder was tapped: the list of the Bible Study folder opens the start sheet. Another list that is still
    /// on screen while the path changes leaves the request alone.
    private func openRequestedBibleStudyStart() {
        guard isBibleStudy, environment.router.bibleStudyStartRequested else { return }
        if environment.router.takeBibleStudyStartRequest() { isStartingBibleStudy = true }
    }

    private func prepareVoice() {
        guard voice == nil else { return }
        let model = VoiceInputFactory.make(environment, place: .notes)
        model.readDraft = { draft }
        model.writeDraft = { spoken in
            draft = spoken
            draftWasDictated = true
        }
        // ↑ in the recording bar is the tap that saves the dictated note.
        model.onSend = { spoken in save(spoken, dictated: true) }
        voice = model
    }

    private func save(_ text: String, dictated: Bool) {
        guard store.create(text: text, wasDictated: dictated, folderID: scope.captureFolderID) != nil else { return }
        draft = ""
        draftWasDictated = false
    }

    private var movingBinding: Binding<Bool> {
        Binding(get: { !movingNoteIDs.isEmpty }, set: { if !$0 { movingNoteIDs = [] } })
    }

    private var visibleLockIntroIDs: Binding<[UUID]> {
        Binding(get: { visibleNotes(withIDs: Set(lockIntroIDs)).map(\.id) }, set: { lockIntroIDs = $0 })
    }

    /// Authentication can change search results while an action is pending.
    func withUnlockedNoteIDs(_ notes: [NoteRecord], perform: @escaping ([UUID]) -> Void) {
        guard !notes.isEmpty else { return }
        let ids = Set(notes.map(\.id))
        let query = searchText
        let lock = environment.noteLock
        lock.afterUnlock(whenConcealed: notes.contains { lock.isConcealed($0, in: store) }) {
            guard searchText == query else { return }
            let current = visibleNotes(withIDs: ids).filter { !lock.isConcealed($0, in: store) }
            guard !current.isEmpty else { return }
            perform(current.map(\.id))
        }
    }

    func requestTrashDeletion(_ scope: NoteTrashDeletion.Scope) {
        guard isTrash, let deletion = NoteTrashDeletion(notes: visibleNotes, scope: scope, isSearching: isSearching) else { return }
        let lock = environment.noteLock
        let query = searchText
        lock.afterUnlock(whenConcealed: deletion.requiresUnlock(in: store, lock: lock)) {
            // Unlocking can reveal additional search results. They were never part of this action.
            guard searchText == query else { return }
            deletingForGood = deletion.restricted(to: visibleNotes)
        }
    }
}

// MARK: Texts

extension NotesListView {
    static func listFootnote(scope: NotesScope, privateFolderIDs: Set<UUID>) -> String {
        if case .folder(let id) = scope, privateFolderIDs.contains(id) {
            return String(localized: "Notizen in diesem privaten Ordner werden nicht an ChatGPT gesendet.")
        }
        return String(localized: "Nur mit „Notizen mit ChatGPT“ kann der Assistent auf Notizen zugreifen. Du kannst einzelne Inhalte auch für Vorschläge, Rezepte oder Übersetzungen freigeben. Private Ordner bleiben ausgeschlossen.")
    }

    /// Only visible, ordinary notes get a search excerpt. In "All Notes" the folder belongs to the row.
    func textPreview(_ note: NoteRecord, query: String) -> String {
        let role = folderRole
        guard !query.isEmpty, !isTrash, note.kind == .free, role == nil else {
            return Self.notePreview(note.text, isRecipeFolder: role == .recipes)
        }
        if scope == .all, let id = note.folderID, store.folder(id: id)?.role != nil {
            return NoteText.preview(note.text)
        }
        return NoteText.preview(note.text, matching: query)
    }

    /// Structured recipes would otherwise show the heading "Ingredients" in place of a preview.
    /// This is called only after checking whether the note is concealed.
    static func notePreview(_ text: String, isRecipeFolder: Bool) -> String {
        guard isRecipeFolder, let recipe = RecipeNote.parse(text) else { return NoteText.preview(text) }
        var parts: [String] = []
        if let count = recipe.servings {
            parts.append(count == 1 ? String(localized: "1 Portion") : String(localized: "\(count) Portionen"))
        }
        let count = recipe.ingredients.count
        parts.append(count == 1 ? String(localized: "1 Zutat") : String(localized: "\(count) Zutaten"))
        let steps = recipe.steps.count
        if steps > 0 {
            parts.append(steps == 1 ? String(localized: "1 Schritt") : String(localized: "\(steps) Schritte"))
        }
        return parts.joined(separator: " · ")
    }

    /// Own notes: when they were changed last ("heute 08:12", "Dienstag" within the last six days, "12. Nov."),
    /// with "· diktiert" for dictated ones. Thought notes: their origin and day ("Tagesabschluss · 18.11.").
    static func footer(for note: NoteRecord, now: Date, calendar: Calendar) -> String {
        let header = editorHeading(for: note, now: now, calendar: calendar)
        return note.kind == .free ? header.detail : "\(header.title) · \(header.detail)"
    }

    /// Keep the origin and date separate in the editor toolbar, while the list still shows a single line.
    static func editorHeading(for note: NoteRecord, now: Date, calendar: Calendar) -> (title: String, detail: String) {
        switch note.kind {
        case .free:
            let date = relativeDate(note.updatedAt, now: now, calendar: calendar)
            return (String(localized: "Notiz"), note.wasDictated ? String(localized: "\(date) · diktiert") : date)
        case .journal, .dream:
            let day = note.dayKey.flatMap(NoteDayKey.day) ?? PlanDay(date: note.createdAt, calendar: calendar)
            let title = note.kind == .journal ? String(localized: "Tagebuch") : String(localized: "Dream Log")
            return (title, DateText.numericDay(day, calendar: calendar))
        case .bibleStudy:
            return (String(localized: "Bible Study"), relativeDate(note.updatedAt, now: now, calendar: calendar))
        case .morning, .evening:
            let origin = note.kind == .morning ? String(localized: "Tagesstart") : String(localized: "Tagesabschluss")
            let day = note.dayKey.flatMap(NoteDayKey.day) ?? PlanDay(date: note.createdAt, calendar: calendar)
            let date = DateText.numericDay(day, calendar: calendar)
            switch note.derivedActionCount {
            case ...0: return (origin, date)
            case 1: return (origin, date + " · " + String(localized: "1 Aufgabe daraus"))
            default: return (origin, date + " · " + String(localized: "\(note.derivedActionCount) Aufgaben daraus"))
            }
        }
    }

    /// The title of a journal entry in a list: its weekday and day ("Donnerstag, 19. November 2026").
    static func journalTitle(_ note: NoteRecord, calendar: Calendar) -> String {
        let day = note.dayKey.flatMap(NoteDayKey.day) ?? PlanDay(date: note.createdAt, calendar: calendar)
        let style = Date.FormatStyle(locale: .current, calendar: calendar, timeZone: calendar.timeZone)
        return day.startDate(in: calendar).formatted(style.weekday(.wide).day().month(.wide).year())
    }

    /// The title of an entry in a routine folder: its day ("Do., 19. Nov.").
    static func routineTitle(_ note: NoteRecord, calendar: Calendar) -> String {
        routineTitle(day: note.dayKey.flatMap(NoteDayKey.day) ?? PlanDay(date: note.createdAt, calendar: calendar), calendar: calendar)
    }

    /// The title of a day in a routine folder ("Do., 19. Nov.").
    static func routineTitle(day: PlanDay, calendar: Calendar) -> String {
        let style = Date.FormatStyle(locale: .current, calendar: calendar, timeZone: calendar.timeZone)
        return day.startDate(in: calendar).formatted(style.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// A note matches by its text; an entry of "Tagesstart" also by the gratitude of its day.
    /// `titleOnly` is for a hidden note: only its first line is searched.
    static func matchesSearch(_ note: NoteRecord, gratitude: [String], query: String, titleOnly: Bool = false) -> Bool {
        if titleOnly { return NoteText.matches(NoteText.title(note.text), query: query) }
        // Text and gratitude are searched together, so a query of two words may find one in each.
        return NoteText.matches(([note.text] + gratitude).joined(separator: "\n"), query: query)
    }

    /// Whether the gratitude of a day matches the search of the list; an empty search matches every day with gratitude.
    static func matchesSearch(gratitude: [String], query: String) -> Bool {
        !gratitude.isEmpty && NoteText.matches(gratitude.joined(separator: "\n"), query: query)
    }

    /// The entries of "Tagesstart" for the list: the notes (already filtered by the search) and the days with gratitude only
    /// whose gratitude matches the search, days descending.
    static func morningEntries(notes: [NoteRecord], gratitudeDays: [PlanDay: [String]], query: String) -> [RoutineFolderEntry<UUID>] {
        let matching = Set(gratitudeDays.filter { matchesSearch(gratitude: $0.value, query: query) }.keys)
        return RoutineFolderEntries.merge(notes: notes.map { (id: $0.id, day: $0.dayKey.flatMap(NoteDayKey.day)) }, gratitudeDays: matching)
    }

    /// "Tagesstart · 19.11. · nur Dankbarkeit".
    static func gratitudeOnlyFooter(day: PlanDay, calendar: Calendar) -> String {
        String(localized: "Tagesstart") + " · " + DateText.numericDay(day, calendar: calendar) + " · " + String(localized: "nur Dankbarkeit")
    }

    /// "Dankbar für: A · B · C"; empty without entries. Gratitude stays in the routine record, the card only shows it.
    static func gratitudeLine(_ gratitude: [String]) -> String {
        let entries = gratitude.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !entries.isEmpty else { return "" }
        return String(localized: "Dankbar für: \(entries.joined(separator: " · "))")
    }

    /// The two lines under the day title: the gratitude of a morning entry, then the first lines of its text.
    static func routinePreview(_ note: NoteRecord, gratitude: [String]) -> String {
        let line = note.kind == .morning ? gratitudeLine(gratitude) : ""
        let lines = note.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return ([line].filter { !$0.isEmpty } + lines).prefix(2).joined(separator: "\n")
    }

    /// Routine entries newest day first; the change date breaks ties.
    static func byDayDescending(_ notes: [NoteRecord]) -> [NoteRecord] {
        notes.sorted { first, second in
            let (a, b) = (first.dayKey ?? "", second.dayKey ?? "")
            return a != b ? a > b : first.updatedAt > second.updatedAt
        }
    }

    /// The days left from which a deleted note is marked as about to go.
    static let trashWarningDays = 7

    /// The hint at the top of "Zuletzt gelöscht".
    static var trashHeader: String {
        String(localized: "Notizen bleiben \(NoteFolderRules.retentionDays) Tage hier und werden dann endgültig gelöscht, mit ihren Anhängen.")
    }

    /// "Gelöscht am 23.10. · aus „Notizen“"; `folderName` is the folder the note lay in.
    static func trashFooter(for note: NoteRecord, folderName: String, now: Date, calendar: Calendar) -> String {
        guard let deletedAt = note.deletedAt else { return "" }
        let date = DateText.numericDay(PlanDay(date: deletedAt, calendar: calendar), calendar: calendar)
        return String(localized: "Gelöscht am \(date) · aus „\(folderName)“")
    }

    /// "noch 3 Tage", "noch 1 Tag".
    static func daysLeftText(_ days: Int) -> String {
        days == 1 ? String(localized: "noch 1 Tag") : String(localized: "noch \(days) Tage")
    }

    /// The line under "Notizen" in the task list: the note changed last, or that there is none.
    static func entrySubtitle(latest: NoteRecord?, now: Date, calendar: Calendar) -> String {
        guard let latest else { return String(localized: "Noch keine Notizen") }
        return String(localized: "zuletzt: „\(NoteText.title(latest.text))“ · \(relativeDate(latest.updatedAt, now: now, calendar: calendar))")
    }

    static func relativeDate(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return String(localized: "heute \(DateText.time(date, calendar: calendar))") }
        let style = Date.FormatStyle(locale: .current, calendar: calendar, timeZone: calendar.timeZone)
        if (1...6).contains(days) { return date.formatted(style.weekday(.wide)) }
        return date.formatted(style.day().month(.abbreviated))
    }
}
