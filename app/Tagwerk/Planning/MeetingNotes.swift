import CryptoKit
import Foundation
import RemindersKit
import SwiftData
import TagwerkCore

/// Device-local index. Only opaque identifiers, occurrence dates and note IDs leave memory.
/// Titles, attendees, URLs and calendar descriptions are never copied into notes or preferences.
@MainActor
struct MeetingNotes {
    struct Editor: Identifiable, Hashable {
        let id: UUID
        let line: Int?
    }

    private struct Entry: Codable {
        let start: Date
        let noteID: UUID
    }

    private let defaults: UserDefaults
    private let key: String
    private let occurrence: String
    private let start: Date
    private let recurring: Bool
    private let store: NoteStore
    private let lock: NoteLock
    var fetchFolders: @MainActor (ModelContext) throws -> [NoteFolderRecord] = {
        try $0.fetch(FetchDescriptor<NoteFolderRecord>())
    }

    init(event: CalendarEvent, store: NoteStore, lock: NoteLock, defaults: UserDefaults) {
        self.defaults = defaults
        self.store = store
        self.lock = lock
        start = event.start
        let base = SearchEventID.base(event.id)
        let date = CalendarBlockRules.parseOccurrenceID(event.id).1
        recurring = (event.isRecurring || event.isDetached) && date != nil && !base.isEmpty
        let series: String
        if recurring, let external = event.externalID, !external.isEmpty {
            series = "external:" + external
        } else {
            series = "local:" + base
        }
        let scope = "\(recurring):\(event.calendarID.utf8.count):\(event.calendarID)\(series)"
        key = "meetingNotes.v1." + Self.digest(scope)
        // The original occurrence survives changes to the displayed start and calendar-scoped ID.
        occurrence = Self.digest(date.map { String($0.timeIntervalSince1970) } ?? event.id)
    }

    private static func digest(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    private func read() throws -> [String: Entry] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return try JSONDecoder().decode([String: Entry].self, from: data)
    }

    private func visible(_ note: NoteRecord, folders: [NoteFolderRecord]) -> Bool {
        guard note.deletedAt == nil, note.kindRaw == NoteKind.free.rawValue, !note.isLocked else { return false }
        // Never interpret a missing, duplicated or cyclic ancestor as a public folder.
        let byID = Dictionary(grouping: folders, by: \.id)
        var parent = note.folderID
        var seen = Set<UUID>()
        while let id = parent {
            guard seen.insert(id).inserted, let rows = byID[id], rows.count == 1, let folder = rows.first,
                  folder.roleRaw == nil || folder.role != nil else { return false }
            parent = folder.parentID
        }
        let privateIDs = NoteFolderRules.privateFolderIDs(in: folders.map(\.info))
        return !lock.isConcealed(note, privateFolderIDs: privateIDs)
            && NoteFolderRules.mayLeaveDevice(kind: note.kind, folderID: note.folderID, privateFolderIDs: privateIDs)
    }

    func previous(before now: Date) -> NoteRecord? {
        guard recurring, let entries = try? read(), !entries.isEmpty,
              let folders = try? fetchFolders(store.context) else { return nil }
        let others = entries.filter { $0.key != occurrence }.values.map { (start: $0.start, id: $0.noteID) }
        for id in MeetingMatcher.earlierNotes(others, start: start, now: now) {
            guard case .present(let note) = store.noteState(id: id), visible(note, folders: folders),
                  !note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            return note
        }
        return nil
    }

    /// Refuse to replace an inaccessible note. A permanently deleted note can be started again.
    func open() -> Editor? {
        guard var entries = try? read() else { return nil }
        if let current = entries[occurrence] {
            switch store.noteState(id: current.noteID) {
            case .present(let note):
                guard let folders = try? fetchFolders(store.context), visible(note, folders: folders) else { return nil }
                return Editor(id: note.id, line: nil)
            case .unreadable: return nil
            case .absent: break
            }
        }
        let title = String(localized: "Meeting-Notiz") + " · " + start.formatted(date: .abbreviated, time: .shortened)
        let headings = [String(localized: "Agenda"), String(localized: "Entscheidungen"), String(localized: "Offene Punkte")]
        let text = title + "\n\n## " + headings.joined(separator: "\n\n\n## ")
        let note = NoteRecord(text: text, now: store.now())
        entries[occurrence] = Entry(start: start, noteID: note.id)
        guard let data = try? JSONEncoder().encode(entries) else { return nil }
        store.context.insert(note)
        guard store.save() else {
            store.context.delete(note)
            return nil
        }
        defaults.set(data, forKey: key)
        return Editor(id: note.id, line: 4)
    }
}
