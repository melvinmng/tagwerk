import Foundation
import RemindersKit
import TagwerkCore

/// Only digests of these keys belong in the receipt. An exception can lose its
/// recurrence flag and local identifier while retaining its original occurrence.
struct MeetingFollowUpIdentity {
    private let exact: String
    let local: String
    let external: String?
    /// A calendar and time can flag a potential collision but can never prove a match.
    let slot: String
    private let scope: String
    private let calendarID: String
    private let original: Date?
    private let externalID: String?
    private let base: String
    let needsSeriesLookup: Bool

    init(_ event: CalendarEvent) {
        scope = "\(event.calendarID.utf8.count):\(event.calendarID)"
        calendarID = event.calendarID
        exact = scope + event.id
        base = SearchEventID.base(event.id)
        original = CalendarBlockRules.parseOccurrenceID(event.id).1
        externalID = event.externalID.flatMap { $0.isEmpty ? nil : $0 }
        if let original, !base.isEmpty {
            let prefix = "occurrence:\(original.timeIntervalSince1970):\(scope)"
            slot = prefix
            local = prefix + "local:" + base
            external = externalID.map { prefix + "external:" + $0 }
            needsSeriesLookup = event.isDetached || abs(event.start.timeIntervalSince(original)) >= 1
        } else {
            slot = exact
            local = exact
            external = nil
            needsSeriesLookup = false
        }
    }

    static func key(_ event: CalendarEvent) -> String {
        let identity = Self(event)
        return identity.external ?? identity.local
    }

    var keys: Set<String> {
        var keys: Set<String> = [exact, local]
        if let external { keys.insert(external) }
        if let original, !base.isEmpty { keys.formUnion(aliases(base, original)) }
        return keys
    }

    private func aliases(_ identifier: String, _ date: Date) -> Set<String> {
        guard let seconds = Int(exactly: date.timeIntervalSince1970) else { return [] }
        let suffix = "|\(seconds)"
        return [scope + identifier + suffix, scope + identifier + "#" + calendarID + suffix,
                slot + "local:" + identifier]
    }

    /// A legacy digest does not contain a recoverable series ID. A regular occurrence
    /// in this calendar can establish the old base, but a title or a date alone cannot.
    func legacySeriesKeys(events: (DateInterval) -> [CalendarEvent]) throws -> Set<String> {
        guard needsSeriesLookup, let original, let externalID else { return [] }
        // Include annual meetings on either side of the original date.
        let radius: TimeInterval = 370 * 86_400
        let interval = DateInterval(start: original.addingTimeInterval(-radius), end: original.addingTimeInterval(radius))
        var bases = Set<String>()
        for event in events(interval) {
            guard event.calendarID == calendarID, event.externalID == externalID, !event.isCancelled,
                  let date = CalendarBlockRules.parseOccurrenceID(event.id).1 else { continue }
            let identifier = SearchEventID.base(event.id)
            // Two live events claiming the same original instance are not siblings.
            if date == original, identifier != base { throw TaskBatchError.mismatchedRecord }
            guard event.isRecurring, !event.isDetached, !identifier.isEmpty else { continue }
            bases.insert(identifier)
            guard bases.count == 1 else { throw TaskBatchError.mismatchedRecord }
        }
        guard let identifier = bases.first else { return [] }
        return aliases(identifier, original)
    }
}
