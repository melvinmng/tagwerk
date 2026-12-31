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

    init(event: CalendarEvent, store: NoteStore, lock: NoteLock, defaults: UserDefaults) {
        self.defaults = defaults
        self.store = store
        self.lock = lock
        start = event.start
        let (base, date) = CalendarBlockRules.parseOccurrenceID(event.id)
        recurring = event.isRecurring && date != nil && !base.isEmpty
        let series = recurring ? base : event.id
        let scope = "\(recurring):\(event.calendarID.utf8.count):\(event.calendarID)\(series)"
        key = "meetingNotes.v1." + Self.digest(scope)
        occurrence = Self.digest(event.id)
    }

    private static func digest(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    private func read() throws -> [String: Entry] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        return try JSONDecoder().decode([String: Entry].self, from: data)
    }

    private func visible(_ note: NoteRecord) -> Bool {
        note.deletedAt == nil && note.kind == .free && !note.isLocked
            && !lock.isConcealed(note, in: store) && !store.isPrivate(note)
    }

    func previous(before now: Date) -> NoteRecord? {
        guard recurring, let entries = try? read() else { return nil }
        let others = entries.filter { $0.key != occurrence }.values.map { (start: $0.start, id: $0.noteID) }
        for id in MeetingMatcher.earlierNotes(others, start: start, now: now) {
            guard case .present(let note) = store.noteState(id: id), visible(note),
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
            case .present(let note): return visible(note) ? Editor(id: note.id, line: nil) : nil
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
