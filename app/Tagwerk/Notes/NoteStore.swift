import Foundation
import Observation
import OSLog
import SwiftData
import TagwerkCore

/// The notes on this device. The only place that writes `NoteRecord`; the notes pages and, later, the
/// thought notes of the daily routines use it. Nothing here leaves the device.
@MainActor
@Observable
final class NoteStore {
    enum Filter: Equatable {
        /// Every note that is not in the trash.
        case all
        /// The user's own notes in the default folder "Notizen".
        case own
        /// The notes lying directly in one folder.
        case folder(UUID)
        /// "Zuletzt gelöscht".
        case trash
    }

    /// Internal, so the extensions for journal and Bible Study in other files write through the same context.
    @ObservationIgnored let context: ModelContext
    @ObservationIgnored private let saveContext: (ModelContext) throws -> Void
    @ObservationIgnored private let logger = Logger(subsystem: "local.tagwerk", category: "notes")
    @ObservationIgnored let now: () -> Date
    /// Bumped by every write; views read it to follow changes.
    private(set) var revision = 0
    /// Bumped by every write that can change what the habits read (a journal entry, a Bible Study session, a folder), but not by the
    /// autosave of a free note or of a Bible Study note: the habits do not read their text, and the refresh writes the widget snapshot.
    private(set) var habitRevision = 0

    /// What the last read of the store returned; invalidated by every save, also one of another writer on this context.
    @ObservationIgnored let notesCache = NoteFetchCache<NoteRecord>()
    @ObservationIgnored let foldersCache = NoteFetchCache<NoteFolderRecord>()
    @ObservationIgnored let sessionsCache = NoteFetchCache<BibleStudySessionRecord>()
    @ObservationIgnored var dismissReadingPlanUndo: (@MainActor () -> Void)?
    @ObservationIgnored var redistributionUndo: (planID: UUID, noticeID: UUID, dismiss: @MainActor () -> Void)?
    @ObservationIgnored let readingPlansCache = NoteFetchCache<BibleReadingPlanRecord>()
    @ObservationIgnored private var privateFolderIDsCache: Set<UUID>?
    @ObservationIgnored private var pendingFlushes: [UUID: (noteID: UUID?, flush: @MainActor () -> Void)] = [:]
    /// Unresolved versions belong to the note across navigation and lock sessions. Keep them out of
    /// SwiftData, search, backup and cloud sync. Concurrent editors can leave distinct drafts.
    @ObservationIgnored let editorDrafts: NoteEditorDrafts
    @ObservationIgnored nonisolated(unsafe) private var didSaveObserver: (any NSObjectProtocol)?

    /// Called when Bible Study sessions or their availability change: the reminder names the next verse and drops the day of a
    /// completed session, so the app plans it again (BS7). Set by the app environment; the store knows nothing of notifications.
    @ObservationIgnored var onBibleStudyChanged: (() -> Void)?

    /// The pictures and files of the notes; `nil` where nothing needs them (most tests). A note that goes for good takes
    /// its attachments with it.
    @ObservationIgnored let attachments: NoteAttachmentStore?

    init(context: ModelContext, saveContext: @escaping (ModelContext) throws -> Void = { try $0.save() },
         now: @escaping () -> Date = Date.init, attachments: NoteAttachmentStore? = nil,
         draftDirectory: URL? = nil) {
        editorDrafts = NoteEditorDrafts(directory: draftDirectory)
        self.context = context
        self.saveContext = saveContext
        self.now = now
        self.attachments = attachments
        // Code that saves the context without the store (the backup restore) leaves the caches stale; its save invalidates them.
        didSaveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.invalidateCaches() }
            } else {
                Task { @MainActor in self?.invalidateCaches() }
            }
        }
    }

    deinit {
        if let didSaveObserver { NotificationCenter.default.removeObserver(didSaveObserver) }
    }

    /// The next read of notes, folders and sessions goes to the store.
    func invalidateCaches() {
        notesCache.invalidate()
        foldersCache.invalidate()
        sessionsCache.invalidate()
        readingPlansCache.invalidate()
        privateFolderIDsCache = nil
    }

    /// A separate SwiftData transaction inserted a free note. Leave unsaved editor changes alone.
    func noteExternalInsert() {
        invalidateCaches()
        revision += 1
    }

    func registerFlush(id: UUID, noteID: UUID? = nil, _ action: @escaping @MainActor () -> Void) {
        pendingFlushes[id] = (noteID, action)
    }

    func unregisterFlush(id: UUID) {
        pendingFlushes.removeValue(forKey: id)
    }

    func flushPendingEdits() {
        for entry in pendingFlushes.values { entry.flush() }
    }

    func privateFolderIDs() -> Set<UUID> {
        _ = revision
        if let privateFolderIDsCache { return privateFolderIDsCache }
        let ids = NoteFolderRules.privateFolderIDs(in: folders().map(\.info))
        privateFolderIDsCache = ids
        return ids
    }

    // MARK: Reading

    /// The notes of a filter. Pinned notes first, then by `order`; `ascending` turns the order inside the pinned and the
    /// unpinned notes around (oldest first, "Z bis A"). The trash lists the newest deletion first.
    func notes(_ filter: Filter = .all, sortedBy order: NoteSortOrder = .modified, ascending: Bool = false) -> [NoteRecord] {
        let folderIDs = Set(folders().map(\.id))
        let matching = all().filter { note in
            if case .trash = filter { return note.deletedAt != nil }
            guard note.deletedAt == nil else { return false }
            switch filter {
            case .all: return true
            // A note whose folder is gone reads as lying in the default folder.
            case .own: return note.kind == .free && (note.folderID.map { !folderIDs.contains($0) } ?? true)
            case .folder(let id): return note.folderID == id
            case .trash: return false
            }
        }
        if case .trash = filter {
            return matching.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        }
        return Self.sorted(matching, by: order, ascending: ascending)
    }

    /// Extract titles once per note for title ordering. Date ordering and grouping never need the text.
    static func sorted(_ notes: [NoteRecord], by order: NoteSortOrder, ascending: Bool,
                       title: (String) -> String = { NoteText.title($0) }) -> [NoteRecord] {
        let keyed = notes.map { note in
            (note: note, key: sortKey(note, title: order == .title ? title(note.text) : ""))
        }
        return keyed.sorted { order.precedes($0.key, $1.key, reversed: ascending) }.map(\.note)
    }

    static func sortKey(_ note: NoteRecord, title: String = "") -> NoteSortKey {
        NoteSortKey(isPinned: note.isPinned, createdAt: note.createdAt, updatedAt: note.updatedAt, title: title)
    }

    func note(id: UUID) -> NoteRecord? {
        all().first { $0.id == id }
    }

    /// What a lookup of one note found. `unreadable` is a failed read of the store, not a missing note: a page that follows its note
    /// must not treat it as deleted (#305).
    enum NoteState {
        case present(NoteRecord)
        case absent
        case unreadable(any Error)
    }

    /// Looks the note up in the store itself and tells a missing note from a read that failed. A note in the trash is present.
    func noteState(id: UUID) -> NoteState {
        _ = revision
        var descriptor = FetchDescriptor<NoteRecord>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        do {
            if let record = try context.fetch(descriptor).first { return .present(record) }
            return .absent
        } catch {
            return .unreadable(error)
        }
    }

    /// True when the note must not reach ChatGPT right now: a private kind, a note in a private folder or below one (always), or
    /// a note the user locked while it is not unlocked (`lockHoldsBack`). A locked note that is unlocked in the current lock
    /// session is available to the assistant until the app goes to the background or the lock closes (decision of 2026-11-22,
    /// #188); closing the lock ends the assistant's note session (`onNoteLocked` and `NoteLock.onSessionClosed`). The only rule the
    /// assistant's note access, the suggestions, the translations and the recipe picker use (`NoteFolderRules.mayLeaveDevice`).
    func isPrivate(_ note: NoteRecord) -> Bool {
        !NoteFolderRules.mayLeaveDevice(kind: note.kind, folderID: note.folderID,
                                        privateFolderIDs: privateFolderIDs(),
                                        isLocked: lockHoldsBack(note.isLocked))
    }

    @ObservationIgnored var authenticateForTransfer: @MainActor () async -> Bool = { false }

    /// A protected source must still be visible and unchanged after the system prompt.
    func mayTransfer(_ id: UUID, text: String) async -> Bool {
        guard let source = note(id: id), source.deletedAt == nil, !isPrivate(source),
              !ChatRegistry.containsCredential(text) else { return false }
        guard source.isLocked else { return true }
        guard await authenticateForTransfer(), let current = note(id: id) else { return false }
        return !Task.isCancelled && current.deletedAt == nil && !isPrivate(current) && current.text == text
    }

    static var transferDenied: String {
        String(localized: "Öffne die Notiz, entferne mögliche Zugangsdaten und bestätige bei gesperrten Notizen den Gerätezugriff.")
    }

    /// Whether the lock keeps a locked note away from the assistant right now; the argument is the lock mark of the note. The
    /// app wires it to the lock session (`NoteProtection.holdsBack`); a store without a lock keeps every locked note back.
    @ObservationIgnored var lockHoldsBack: @MainActor (_ isLocked: Bool) -> Bool = { $0 }

    /// How many notes carry the lock mark (notes in the trash included: they stay locked there).
    var lockedCount: Int { all().filter(\.isLocked).count }

    /// Called when notes get locked, so the assistant forgets what it read of them (`AssistantModel.endNoteSession`).
    @ObservationIgnored var onNoteLocked: (@MainActor () -> Void)?
    /// Called after any change of a lock mark, so an open search reads the notes again.
    @ObservationIgnored var onLockMarksChanged: (@MainActor () -> Void)?

    /// The thought note of a kind and day, if there is one (a note in the trash does not count).
    func note(kind: NoteKind, dayKey: String) -> NoteRecord? {
        all().first { $0.deletedAt == nil && $0.kind == kind && $0.dayKey == dayKey }
    }

    /// Notes that are not in the trash.
    var count: Int { all().filter { $0.deletedAt == nil }.count }

    /// How many notes are in "Zuletzt gelöscht".
    var trashedCount: Int { all().filter { $0.deletedAt != nil }.count }

    /// The note changed last.
    var latest: NoteRecord? { all().filter { $0.deletedAt == nil }.max { $0.updatedAt < $1.updatedAt } }

    // MARK: Writing

    /// Creates a note from trimmed text; empty text creates nothing. A morning or evening note exists once
    /// per day: a second one for the same kind and day replaces the text of the first.
    @discardableResult
    func create(text: String, kind: NoteKind = .free, dayKey: String? = nil, wasDictated: Bool = false,
                folderID: UUID? = nil) -> NoteRecord? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if kind != .free, let dayKey, let existing = note(kind: kind, dayKey: dayKey) {
            if existing.text != trimmed {
                existing.text = trimmed
                existing.updatedAt = now()
            }
            existing.wasDictated = wasDictated
            save()
            return existing
        }
        let record = NoteRecord(text: trimmed, kind: kind, dayKey: kind == .free ? nil : dayKey, wasDictated: wasDictated, now: now())
        // Thought and dream notes live in the fixed folder of their kind, journal entries in their system folder.
        switch kind {
        case .morning, .evening, .dream:
            if let role = NoteFolderRole.role(for: kind) {
                record.folderID = ensureSystemFolder(role, name: Self.defaultFolderName(for: role)).id
            }
        case .journal: record.folderID = ensureJournalFolder().id
        case .free, .bibleStudy: record.folderID = folderID
        }
        context.insert(record)
        save()
        return record
    }

    /// A new empty free note in a folder (`nil` is "Notizen"), for the editor to fill. `deleteIfEmpty` removes it
    /// again when the editor closes without text.
    @discardableResult
    func createBlank(folderID: UUID? = nil) -> NoteRecord {
        let record = NoteRecord(text: "", kind: .free, now: now())
        record.folderID = folderID
        context.insert(record)
        save()
        return record
    }

    static var duplicateFailure: String {
        String(localized: "Die Notiz ließ sich nicht duplizieren. Prüfe, ob alle Anhänge verfügbar sind.")
    }

    /// The list never offers a copy of a locked note, even while the lock session is open.
    func canDuplicate(_ note: NoteRecord) -> Bool {
        guard note.kindRaw == NoteKind.free.rawValue, note.deletedAt == nil, !note.isLocked, !isPrivate(note),
              note.text.contains(where: { !$0.isWhitespace }) else { return false }
        guard let folderID = note.folderID else { return true }
        guard let folder = folder(id: folderID) else { return false }
        return folder.role?.acceptsOwnNotes ?? true
    }

    /// Recheck the source when the menu action runs. Preserve indentation and final newlines in the stored Markdown.
    @discardableResult
    func duplicate(_ id: UUID, text: String? = nil) -> NoteRecord? {
        guard case .present(let original) = noteState(id: id), canDuplicate(original) else { return nil }
        return insertCopy(of: original, text: text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? original.text)
    }

    /// An authenticated recipe translation may still be saved during the lock session. Its copy keeps the lock mark.
    func duplicateTranslatedRecipe(_ id: UUID, text: String) -> NoteRecord? {
        guard case .present(let original) = noteState(id: id), original.kindRaw == NoteKind.free.rawValue, original.deletedAt == nil,
              !isPrivate(original), let folderID = original.folderID, folder(id: folderID)?.role == .recipes else { return nil }
        return insertCopy(of: original, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func insertCopy(of original: NoteRecord, text: String) -> NoteRecord? {
        guard !text.isEmpty else { return nil }
        let copy = NoteRecord(text: text, now: now())
        copy.folderID = original.folderID
        copy.isLocked = original.isLocked

        func commit(_ mapping: [UUID: UUID]) -> Bool {
            copy.text = MarkdownText.replacingAttachmentIDs(in: text, with: mapping)
            // Markdown escapes and HTML entities can turn into attachment links only when rendered.
            if copy.text.contains("[") || copy.text.contains("<") {
                let rendered = NoteHTMLRenderer.html(markdown: copy.text)
                    .replacingOccurrences(of: "\(HTMLSanitizer.imageScheme)://", with: "\(MarkdownText.attachmentScheme):")
                guard MarkdownText.attachmentIDs(in: rendered).isSubset(of: Set(mapping.values)) else { return false }
            }
            context.insert(copy)
            guard save(affectsHabits: false) else {
                context.delete(copy)
                return false
            }
            return true
        }

        let ids = MarkdownText.attachmentReferences(in: text)
        if ids.isEmpty { return commit([:]) ? copy : nil }
        guard let attachments, attachments.context === context,
              attachments.duplicate(ids: ids, from: original.id, to: copy.id, commit: commit) else { return nil }
        return copy
    }

    /// Replaces the text; the change date moves only when the text differs.
    func updateText(_ id: UUID, text: String) {
        guard let record = note(id: id) else { return }
        _ = saveEditorText(text, to: record)
    }

    func saveEditorText(_ text: String, to record: NoteRecord) -> Bool {
        guard record.text != text else { return true }
        let previous = (record.text, record.updatedAt)
        record.text = text
        record.updatedAt = now()
        // The autosave of a free note or a Bible Study note changes nothing the habits read; a journal entry does (written or not).
        guard save(affectsHabits: record.kind != .free && record.kind != .bibleStudy) else {
            // The context is shared. Revert only this edit before another writer can persist it.
            (record.text, record.updatedAt) = previous
            return false
        }
        return true
    }

    /// Pinning is not a change of the note: the change date stays.
    func setPinned(_ id: UUID, _ pinned: Bool) {
        guard let record = note(id: id), record.isPinned != pinned else { return }
        record.isPinned = pinned
        save()
    }

    /// Sets or clears the lock mark. Locking and unlocking are not changes of the note: the change date stays. Locking ends the
    /// assistant's note session (`onNoteLocked`), so what it read of the note earlier is forgotten; unlocking does not.
    func setLocked(_ ids: [UUID], _ locked: Bool) {
        let wanted = Set(ids)
        var changed = false
        for record in all() where wanted.contains(record.id) && record.isLocked != locked {
            record.isLocked = locked
            changed = true
        }
        guard changed else { return }
        save()
        onLockMarksChanged?()
        if locked { onNoteLocked?() }
    }

    func markProcessed(_ id: UUID, at date: Date) {
        guard let record = note(id: id) else { return }
        record.processedAt = date
        save()
    }

    /// Removes a note for good, without a trip through "Zuletzt gelöscht".
    func delete(_ id: UUID) {
        guard let record = note(id: id) else { return }
        deletePermanently([record])
    }

    /// Never prune files or an empty note while another version may still need them.
    func finishEditing(_ id: UUID) {
        guard !pendingFlushes.values.contains(where: { $0.noteID == id }), editorDrafts.canPrune(id),
              case .present(let note) = noteState(id: id), note.deletedAt == nil else { return }
        let savedText = note.text
        deleteIfEmpty(id)
        if self.note(id: id) != nil { attachments?.removeUnreferenced(noteID: id, text: savedText) }
    }

    /// Removes a note that holds only whitespace, e.g. when the editor closes. A journal entry that still holds only
    /// the unfilled template counts as empty too.
    func deleteIfEmpty(_ id: UUID) {
        guard let record = note(id: id) else { return }
        let isBlank = record.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // A journal entry or a recipe that is still the untouched template counts as empty.
        guard isBlank || (record.kind == .journal && JournalTemplate.isOnlyTemplate(record.text))
                || (record.kind == .free && RecipeNote.isOnlyTemplate(record.text)) else { return }
        deletePermanently([record])
    }

    // MARK: Trash

    /// Moves a note to "Zuletzt gelöscht". It stays there for `NoteFolderRules.retentionDays` days.
    func trash(_ id: UUID, undo: UndoCenter? = nil) {
        trash([id], undo: undo)
    }

    /// The selection is one action, including its confirmation and its undo.
    func trash(_ ids: [UUID], undo: UndoCenter?) {
        let selection = Set(ids)
        let notes = all().filter { $0.deletedAt == nil && selection.contains($0.id) }
        moveToTrash(notes, undo: undo)
    }

    /// Puts a note back into its old folder, or into "Notizen" when that folder is gone.
    func restore(_ id: UUID) {
        guard let record = note(id: id), record.deletedAt != nil else { return }
        record.deletedAt = nil
        if let folderID = record.folderID, folder(id: folderID) == nil { record.folderID = nil }
        save(affectsBibleStudy: record.kind == .bibleStudy)
    }

    /// Recheck the whole batch before touching any attachments. The lock may have closed while the dialog was open.
    @discardableResult
    func deleteFromTrash(_ deletion: NoteTrashDeletion, lock: NoteLock) -> Set<UUID> {
        let records = all().filter { deletion.contains(id: $0.id, deletedAt: $0.deletedAt) }
        guard !records.isEmpty, !records.contains(where: { lock.isConcealed($0, in: self) }) else { return [] }
        let ids = Set(records.map(\.id))
        let files: [URL]
        do {
            files = try attachments?.stageDelete(noteIDs: ids) ?? []
        } catch {
            logger.error("Reading attachments before trash deletion failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
        let affectsBibleStudy = records.contains { $0.kind == .bibleStudy }
        deleteOpenSessions(noteIDs: ids)
        for record in records { context.delete(record) }
        guard save(affectsBibleStudy: affectsBibleStudy) else { return [] }
        for id in ids { editorDrafts.delete(id) }
        attachments?.finishTrashDeletion(at: files)
        return ids
    }

    /// Removes the notes that are past the retention time of the trash; returns how many went.
    @discardableResult
    func purgeExpired(now: Date? = nil, calendar: Calendar = .current) -> Int {
        let reference = now ?? self.now()
        let expired = all().filter { record in
            record.deletedAt.map { NoteFolderRules.isExpired(deletedAt: $0, now: reference, calendar: calendar) } ?? false
        }
        deletePermanently(expired)
        return expired.count
    }

    private func deletePermanently(_ records: [NoteRecord]) {
        guard !records.isEmpty else { return }
        let affectsBibleStudy = records.contains { $0.deletedAt == nil && $0.kind == .bibleStudy }
        let ids = Set(records.map(\.id))
        deleteOpenSessions(noteIDs: ids)
        for record in records {
            attachments?.deleteAll(of: record.id)
            context.delete(record)
        }
        if save(affectsBibleStudy: affectsBibleStudy) {
            for id in ids { editorDrafts.delete(id) }
        }
    }

    // MARK: Folders

    func folders() -> [NoteFolderRecord] {
        _ = revision
        return foldersCache.fetch(in: context)
    }

    func folder(id: UUID) -> NoteFolderRecord? {
        folders().first { $0.id == id }
    }

    /// The system folder of a role, if it was created.
    func folder(role: NoteFolderRole) -> NoteFolderRecord? {
        folders().first { $0.role == role }
    }

    /// The folders as a tree, in display order.
    func folderTree() -> [NoteFolderNode] {
        NoteFolderRules.tree(folders().map(\.info))
    }

    /// Notes per folder including all subfolders (live notes only).
    func folderCounts() -> [UUID: Int] {
        NoteFolderRules.noteCounts(folders: folders().map(\.info),
                                   noteFolderIDs: all().filter { $0.deletedAt == nil }.map(\.folderID))
    }

    /// Creates a folder below `parentID` (`nil` is the top level) at the end of its level.
    /// Throws `NoteFolderRules.NameError` for a bad name and `NoteFolderRules.MoveError` for an invalid parent.
    @discardableResult
    func createFolder(name: String, parentID: UUID? = nil) throws -> NoteFolderRecord {
        let infos = folders().map(\.info)
        let trimmed = try NoteFolderRules.validatedName(name, parentID: parentID, in: infos)
        try NoteFolderRules.validateCreation(under: parentID, in: infos)
        let order = (infos.filter { $0.parentID == parentID }.map(\.order).max() ?? -1) + 1
        let record = NoteFolderRecord(name: trimmed, parentID: parentID, order: order, now: now())
        context.insert(record)
        save()
        return record
    }

    /// The system folder of a role; created with `name` on first use.
    @discardableResult
    func ensureSystemFolder(_ role: NoteFolderRole, name: String) -> NoteFolderRecord {
        if let existing = folder(role: role) { return existing }
        let order = (folders().filter { $0.parentID == nil }.map(\.order).max() ?? -1) + 1
        let record = NoteFolderRecord(name: name, parentID: nil, order: order, role: role, now: now())
        context.insert(record)
        save()
        return record
    }

    func renameFolder(_ id: UUID, to name: String) throws {
        guard let record = folder(id: id) else { return }
        let trimmed = try NoteFolderRules.validatedName(name, parentID: record.parentID, in: folders().map(\.info), excluding: id)
        guard record.name != trimmed else { return }
        record.name = trimmed
        save()
    }

    func moveFolder(_ id: UUID, to parentID: UUID?) throws {
        let infos = folders().map(\.info)
        try NoteFolderRules.validateMove(id, to: parentID, in: infos)
        guard let record = folder(id: id), record.parentID != parentID else { return }
        _ = try NoteFolderRules.validatedName(record.name, parentID: parentID, in: infos, excluding: id)
        record.parentID = parentID
        record.order = (infos.filter { $0.parentID == parentID }.map(\.order).max() ?? -1) + 1
        save()
    }

    /// Deletes a folder with its subfolders; their notes go to "Zuletzt gelöscht". A system folder cannot be deleted.
    func deleteFolder(_ id: UUID, undo: UndoCenter? = nil) throws {
        let folders = folders()
        let infos = folders.map(\.info)
        let removed = NoteFolderRules.subtreeIDs(of: id, in: infos)
        guard !removed.isEmpty else { return }
        let records = folders.filter { removed.contains($0.id) }
        guard records.allSatisfy({ $0.role == nil }) else { throw NoteFolderRules.MoveError.systemFolder }
        guard NoteFolderRules.depth(of: id, in: infos) != nil else { throw NoteFolderRules.MoveError.cycle }
        let notes = all().filter { $0.deletedAt == nil && $0.folderID.map(removed.contains) == true }
        moveToTrash(notes, removing: records, undo: undo)
    }

    /// How many live notes a deletion of the folder would send to the trash (its subfolders included).
    func notesAffectedByDeleting(folder id: UUID) -> Int {
        let removed = NoteFolderRules.subtreeIDs(of: id, in: folders().map(\.info))
        return all().filter { $0.deletedAt == nil && $0.folderID.map(removed.contains) == true }.count
    }

    private static func isMovable(_ note: NoteRecord) -> Bool {
        note.deletedAt == nil && note.kind == .free
    }

    private func acceptsMovedNotes(folderID: UUID?) -> Bool {
        guard let folderID else { return true }
        guard let target = folder(id: folderID) else { return false }
        return target.role?.acceptsOwnNotes ?? true
    }

    func canMoveOpenNote(_ note: NoteRecord, lock: NoteLock) -> Bool {
        Self.isMovable(note) && !lock.isConcealed(note, in: self)
    }

    /// Rechecks the note and its destination when the picker commits the move, before writing the editor's draft.
    func moveOpenNote(_ id: UUID, to folderID: UUID?, lock: NoteLock, beforeMoving: () -> Void) {
        guard case .present(let note) = noteState(id: id), canMoveOpenNote(note, lock: lock), note.folderID != folderID,
              acceptsMovedNotes(folderID: folderID) else { return }
        if let folderID, lock.isConcealed(folderID: folderID, privateFolderIDs: privateFolderIDs()) { return }
        beforeMoving()
        guard editorDrafts.canPrune(id) else { return }
        move(noteIDs: [id], to: folderID)
    }

    /// Moves the user's own notes into a folder (`nil` is "Notizen"). Thought notes stay where they are. A folder that
    /// is filled by the routines only (Tagesstart, Tagesabschluss, Dream Log) refuses the move.
    func move(noteIDs: [UUID], to folderID: UUID?) {
        guard acceptsMovedNotes(folderID: folderID) else { return }
        let wanted = Set(noteIDs)
        var changed = false
        for record in all() where wanted.contains(record.id) && Self.isMovable(record) && record.folderID != folderID {
            record.folderID = folderID
            changed = true
        }
        if changed { save() }
    }

    /// Every note including the trash; internal for the extensions of this store.
    func allNotes() -> [NoteRecord] { all() }

    private func all() -> [NoteRecord] {
        _ = revision
        return notesCache.fetch(in: context)
    }

    /// Saves and bumps `revision`; internal so the routines' extension can write through the same path. `affectsHabits: false` leaves
    /// `habitRevision` alone (see there).
    /// A failed write is logged and leaves both revisions alone: nothing was persisted, so views must not announce a change.
    @discardableResult
    func save(affectsHabits: Bool = true, affectsBibleStudy: Bool = false) -> Bool {
        do {
            try saveContext(context)
        } catch {
            logger.error("Saving notes failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
        invalidateCaches()
        revision += 1
        if affectsHabits { habitRevision += 1 }
        if affectsBibleStudy { onBibleStudyChanged?() }
        return true
    }
}

extension NoteStore {
    /// A reviewed outline becomes a separate free note. Leave the routine entry untouched.
    func saveLocalOutline(_ text: String) -> Bool {
        let note = NoteRecord(text: text, now: now())
        context.insert(note)
        guard save(affectsHabits: false) else {
            context.delete(note)
            return false
        }
        return true
    }
}
