import SwiftUI
import TagwerkCore

/// The "⋯" menu, the selection mode and the date groups of the notes list (design NO7b, NO8b).
extension NotesListView {
    /// One block of the list: a date group, or all notes when nothing is grouped.
    struct NoteListSection: Identifiable {
        let id: String
        let group: NoteDateGroups.Group?
        let notes: [NoteRecord]
    }

    // MARK: Groups

    /// The notes cut into date groups by the date the list is sorted by; one section without a group for the title order
    /// and when grouping is off. The notes keep their order.
    static func sections(of notes: [NoteRecord], order: NoteSortOrder, groupsByDate: Bool, now: Date,
                         calendar: Calendar) -> [NoteListSection] {
        guard groupsByDate, order != .title else { return [NoteListSection(id: "all", group: nil, notes: notes)] }
        let byID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let items = notes.compactMap { note -> (id: UUID, date: Date, isPinned: Bool)? in
            order.groupingDate(of: NoteStore.sortKey(note)).map { (note.id, $0, note.isPinned) }
        }
        return NoteDateGroups.grouped(items, now: now, calendar: calendar).map { entry in
            NoteListSection(id: String(describing: entry.group), group: entry.group, notes: entry.ids.compactMap { byID[$0] })
        }
    }

    /// "Angeheftet", "Heute", "Letzte 7 Tage" or the month and year ("Oktober 2026").
    static func groupTitle(_ group: NoteDateGroups.Group, calendar: Calendar, locale: Locale = .current,
                           order: NoteSortOrder? = nil) -> String {
        let period = periodTitle(group, calendar: calendar, locale: locale)
        if case .pinned = group { return period }
        switch order {
        case .modified: return String(localized: "Bearbeitet · \(period)", locale: locale)
        case .created: return String(localized: "Erstellt · \(period)", locale: locale)
        case .title, nil: return period
        }
    }

    private static func periodTitle(_ group: NoteDateGroups.Group, calendar: Calendar, locale: Locale) -> String {
        switch group {
        case .pinned: return String(localized: "Angeheftet")
        case .today: return String(localized: "Heute")
        case .lastSevenDays: return String(localized: "Letzte 7 Tage")
        case .month(let year, let month):
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return "" }
            return date.formatted(Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.wide).year())
        }
    }

    // MARK: Menu

    /// Whether the menu offers the sort order: not in the trash and not in the routine folders, whose entries are days.
    var offersSortOptions: Bool { !isTrash && folderRole?.noteKind == nil }

    /// The names of the two directions of an order: the default one first.
    static func directionNames(for order: NoteSortOrder) -> (standard: String, reversed: String) {
        order == .title ? (String(localized: "A bis Z"), String(localized: "Z bis A"))
                        : (String(localized: "Neueste zuerst"), String(localized: "Älteste zuerst"))
    }

    static func sortName(_ order: NoteSortOrder) -> String { NotesSettingsView.sortName(order) }

    /// The menu "⋯": selection, sort order, direction and date groups.
    var optionsMenu: some View {
        let settings = Bindable(environment.settings)
        let order = environment.settings.noteSortOrder
        let names = Self.directionNames(for: order)
        return Menu {
            Button { editMode = .active } label: { Label("Notizen auswählen", systemImage: "checkmark.circle") }
            if offersSortOptions {
                Picker("Sortieren nach", selection: settings.noteSortOrder) {
                    ForEach(NoteSortOrder.allCases, id: \.self) { Text(Self.sortName($0)).tag($0) }
                }
                Picker("Richtung", selection: settings.noteSortAscending) {
                    Text(names.standard).tag(false)
                    Text(names.reversed).tag(true)
                }
                Toggle("Nach Datum gruppieren", isOn: settings.noteGroupsByDate)
                    .disabled(order == .title)
            }
        } label: {
            Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Mehr")
        .accessibilityIdentifier("notes.listMenu")
    }

    // MARK: Lock

    /// "Sperren" / "Sperre aufheben" / "Jetzt sperren" of the context menu of a card (NL2a).
    @ViewBuilder
    func lockItems(_ note: NoteRecord, privateFolderIDs: Set<UUID>) -> some View {
        let lock = environment.noteLock
        if note.isLocked {
            Button { lock.removeLock([note.id], store: store) } label: { Label("Sperre aufheben", systemImage: "lock.open") }
        } else if lock.canLock(note, privateFolderIDs: privateFolderIDs) {
            Button {
                lock.requestLock([note.id], store: store, introFor: { lockIntroIDs = $0 })
            } label: { Label("Sperren", systemImage: "lock") }
                .disabled(!lock.canAuthenticate)
        }
        if lock.isUnlocked, lock.isProtected(note, privateFolderIDs: privateFolderIDs) {
            Button { lock.lockNow() } label: { Label("Jetzt sperren", systemImage: "lock") }
        }
    }

    /// The notes of a selection that "Sperren" locks: the ones the rules allow (rule 6), the others are skipped.
    static func lockableIDs(of notes: [NoteRecord], privateFolderIDs: Set<UUID>, settings: NoteProtection.Settings) -> [UUID] {
        notes.filter {
            !$0.isLocked && NoteProtection.canLock(kind: $0.kind, isInPrivateFolder: $0.folderID.map(privateFolderIDs.contains) ?? false,
                                                  settings: settings)
        }.map(\.id)
    }

    /// What a card shows instead of the preview of a hidden note.
    static func lockedPreview() -> String { String(localized: "Gesperrt") }

    // MARK: Selection

    /// "N ausgewählt"; without a selection the title says what to do.
    static func selectionTitle(_ count: Int) -> String {
        count == 0 ? String(localized: "Notizen auswählen") : String(localized: "\(count) ausgewählt")
    }

    /// Whether "Anheften" (true) or "Lösen" (false) is offered: pin as soon as one chosen note is not pinned.
    static func shouldPin(_ notes: [NoteRecord]) -> Bool { notes.contains { !$0.isPinned } }

    func endSelection() {
        selection = []
        editMode = .inactive
    }

    /// The bottom bar of the selection mode.
    @ViewBuilder func selectionActions(_ chosen: [NoteRecord]) -> some View {
        if isTrash {
            Button("Wiederherstellen", systemImage: "arrow.uturn.backward") {
                for note in selectedNotes { store.restore(note.id) }
                selection = []
            }
            .disabled(chosen.isEmpty)
            Spacer()
            Button("Löschen", systemImage: "trash", role: .destructive) {
                requestTrashDeletion(.selected(Set(selectedNotes.map(\.id))))
            }
            .disabled(chosen.isEmpty)
        } else {
            // The entries of a routine folder belong there; moving them is not offered.
            if folderRole?.noteKind == nil {
                Button("Bewegen", systemImage: "folder") {
                    withUnlockedNoteIDs(selectedNotes) { movingNoteIDs = $0 }
                }
                .disabled(chosen.isEmpty)
                Spacer()
            }
            let pins = Self.shouldPin(chosen)
            let pinTitle: LocalizedStringKey = pins ? "Anheften" : "Lösen"
            Button(pinTitle, systemImage: pins ? "pin" : "pin.slash") {
                for note in selectedNotes { store.setPinned(note.id, pins) }
                selection = []
            }
            .disabled(chosen.isEmpty)
            Spacer()
            Button("Löschen", systemImage: "trash", role: .destructive) {
                withUnlockedNoteIDs(selectedNotes) { store.trash($0, undo: environment.undo) }
                selection = []
            }
            .disabled(chosen.isEmpty)
        }
    }

    /// "Sperren" locks the chosen notes the rules allow; when every chosen note is locked already, the button removes the mark.
    @ViewBuilder
    func lockSelectionButton(_ chosen: [NoteRecord]) -> some View {
        let lock = environment.noteLock
        let privateFolderIDs = store.privateFolderIDs()
        let lockable = Self.lockableIDs(of: chosen, privateFolderIDs: privateFolderIDs, settings: lock.protection)
        if !chosen.isEmpty, chosen.allSatisfy(\.isLocked) {
            Button("Entsperren") {
                withUnlockedNoteIDs(selectedNotes.filter(\.isLocked)) { store.setLocked($0, false) }
                selection = []
            }
        } else {
            let locked = chosen.filter(\.isLocked).count
            let excluded = chosen.count - locked - lockable.count
            if locked > 0 { Text("\(locked) bereits gesperrt").font(.footnote) }
            if excluded > 0 { Text("\(excluded) nicht sperrbar").font(.footnote) }
            Button {
                let ids = Self.lockableIDs(of: selectedNotes, privateFolderIDs: store.privateFolderIDs(), settings: lock.protection)
                lock.requestLock(ids, store: store, introFor: { lockIntroIDs = $0 })
                selection = []
            } label: {
                Label("Sperren (\(lockable.count))", systemImage: "lock")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(lockable.isEmpty || !lock.canAuthenticate)
        }
    }
}

extension NoteTrashDeletion {
    init?(notes: [NoteRecord], scope: Scope, isSearching: Bool) {
        self.init(visible: notes.map { ($0.id, $0.deletedAt) }, scope: scope, isSearching: isSearching)
    }

    var title: String {
        String(localized: "\(ids.count) Notizen endgültig löschen?")
    }

    func restricted(to notes: [NoteRecord]) -> Self? {
        restricted(to: notes.map { ($0.id, $0.deletedAt) })
    }

    @MainActor
    func requiresUnlock(in store: NoteStore, lock: NoteLock) -> Bool {
        store.allNotes().contains { contains(id: $0.id, deletedAt: $0.deletedAt) && lock.isConcealed($0, in: store) }
    }
}

extension View {
    func noteTrashConfirmation(_ pending: Binding<NoteTrashDeletion?>, onConfirm: @escaping (NoteTrashDeletion) -> Void) -> some View {
        let presented = Binding(get: { pending.wrappedValue != nil }, set: { if !$0 { pending.wrappedValue = nil } })
        return confirmationDialog(pending.wrappedValue?.title ?? "", isPresented: presented, titleVisibility: .visible,
                                  presenting: pending.wrappedValue) { deletion in
            Button("Endgültig löschen", role: .destructive) { onConfirm(deletion) }
            Button("Abbrechen", role: .cancel) {}
        }
    }
}
