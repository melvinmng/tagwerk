import Foundation
import RemindersKit
import TagwerkCore

/// Hash these keys before storing a receipt. The displayed start can change independently
/// of the original occurrence, and detached exceptions can lose the recurrence flag.
enum MeetingFollowUpIdentity {
    static func originalKey(_ event: CalendarEvent) -> String {
        "\(event.calendarID.utf8.count):\(event.calendarID)\(event.id)"
    }

    static func key(_ event: CalendarEvent) -> String {
        let base = SearchEventID.base(event.id)
        guard !base.isEmpty, let original = CalendarBlockRules.parseOccurrenceID(event.id).1 else {
            return originalKey(event)
        }
        let series: String
        if let external = event.externalID, !external.isEmpty {
            series = "external:" + external
        } else {
            series = "local:" + base
        }
        return "occurrence:\(original.timeIntervalSince1970):\(event.calendarID.utf8.count):\(event.calendarID)\(series)"
    }
}
