import Foundation
import SwiftData
import TagwerkCore

extension NoteStore {
    /// Capture values only. A deleted folder's SwiftData record is invalid after the save.
    private struct RemovedFolder {
        let info: NoteFolderInfo
        let createdAt: Date
        let learningData: Data?
    }

    /// A note remains in the trash with its attachments and lock. The capsule can outlive
    /// the editor or the unlock session. Its label must never reveal the note or folder name.
    func moveToTrash(_ notes: [NoteRecord], removing folders: [NoteFolderRecord] = [], undo: UndoCenter?) {
        guard !notes.isEmpty || !folders.isEmpty else { return }
        let date = now()
        let pins = Dictionary(notes.map { ($0.id, $0.isPinned) }, uniquingKeysWith: { first, _ in first })
        let removed = folders.map { RemovedFolder(info: $0.info, createdAt: $0.createdAt, learningData: $0.learningData) }
        for note in notes {
            note.deletedAt = date
            note.isPinned = false
        }
        for folder in folders { context.delete(folder) }
        let previous = revision
        save(affectsBibleStudy: notes.contains { $0.kind == .bibleStudy })
        guard revision != previous, let undo else { return }

        let title = removed.isEmpty
            ? (pins.count == 1 ? String(localized: "Notiz") : String(localized: "\(pins.count) Notizen"))
            : String(localized: "Ordner")
        undo.showDeletion(title) { [weak self] in
            self?.undoTrash(deletedAt: date, pins: pins, folders: removed)
        }
    }

    private func undoTrash(deletedAt: Date, pins: [UUID: Bool], folders removed: [RemovedFolder]) {
        let existing = folders().map(\.info)
        var names: [UUID?: Set<String>] = [:]
        for folder in existing { names[folder.parentID, default: []].insert(SearchText.fold(folder.name)) }
        let restoreIDs = Set(removed.map(\.info.id))
        let currentIDs = Set(existing.map(\.id))
        let tree = existing + removed.map(\.info).filter { !currentIDs.contains($0.id) }
        var changed = false
        var affectsBibleStudy = false
        for item in removed where !currentIDs.contains(item.info.id) {
            var info = item.info
            // A parent outside the removed subtree may have been moved or deleted in the meantime.
            if let parent = info.parentID, !restoreIDs.contains(parent) {
                do { try NoteFolderRules.validateMove(info.id, to: parent, in: tree) }
                catch { info.parentID = nil }
            }
            info.name = restoredFolderName(info, names: &names[info.parentID, default: []])
            let folder = NoteFolderRecord(name: info.name, parentID: info.parentID, order: info.order,
                                          role: info.role, now: item.createdAt)
            folder.id = info.id
            folder.learningData = item.learningData
            context.insert(folder)
            changed = true
        }

        // Skip notes already restored by hand or deleted for good. Never replace a newer edit.
        let available = currentIDs.union(restoreIDs)
        for note in allNotes() where note.deletedAt == deletedAt {
            guard let pinned = pins[note.id] else { continue }
            if let id = note.folderID, !available.contains(id) { note.folderID = nil }
            note.deletedAt = nil
            note.isPinned = pinned
            affectsBibleStudy = affectsBibleStudy || note.kind == .bibleStudy
            changed = true
        }
        if changed { save(affectsBibleStudy: affectsBibleStudy) }
    }

    /// Preserve an independently created sibling with the same name.
    private func restoredFolderName(_ folder: NoteFolderInfo, names: inout Set<String>) -> String {
        let base = folder.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var candidate = base
        var index = 2
        while !names.insert(SearchText.fold(candidate)).inserted {
            let suffix = " (\(index))"
            candidate = String(base.prefix(NoteFolderRules.nameLimit - suffix.count)) + suffix
            index += 1
        }
        return candidate
    }
}
