import Foundation
import TagwerkCore

/// Remember civil dates, not just instants. Reinterpreting the time of departure
/// in the destination zone can change which day the reader was following.
struct PlanLocalDay {
    private(set) var day: PlanDay
    private(set) var zoneID: String
    private(set) var hiddenSince: Date?
    var pinned = false

    init(at time: Date, calendar: Calendar) {
        day = PlanDay(date: time, calendar: calendar)
        zoneID = calendar.timeZone.identifier
    }

    mutating func follow(_ today: PlanDay) {
        day = today
        pinned = false
    }

    mutating func hide(at time: Date, calendar: Calendar) {
        guard hiddenSince == nil else { return }
        hiddenSince = time
        if calendar.timeZone.identifier == zoneID {
            day = PlanDay(date: time, calendar: calendar)
        }
    }

    /// A time-zone change needs fresh page data even if the date stays the same.
    /// Return the day to align to, or nil to preserve the current selection.
    mutating func update(at time: Date, calendar: Calendar, anchor: PlanDay,
                         isDay: Bool, becameVisible: Bool) -> PlanDay? {
        let changedZone = zoneID != calendar.timeZone.identifier
        let followsToday = isDay && !pinned && anchor == day
        let realign = becameVisible && NowMarker.realignsOnReturn(hiddenSince: hiddenSince, now: time)
        if becameVisible { hiddenSince = nil }
        day = PlanDay(date: time, calendar: calendar)
        zoneID = calendar.timeZone.identifier
        guard followsToday, changedZone || anchor != day || realign else { return nil }
        return day
    }
}
