import Foundation
import TagwerkCore

/// The preselected follow-up distance of the waiting sheet, as the settings offer it: the same values as the quick choices of the
/// sheet, plus "Ohne" (0 = no follow-up date).
enum WaitingDefaultFollowUp {
    /// The values the picker offers, in the order shown.
    static let options: [Int] = [0] + WaitingRule.quickFollowUpDays

    /// The value the picker shows for a stored distance. A stored value outside the offered ones (only possible through an older
    /// backup) shows as the next smaller offered value; it is overwritten with that choice on the next change.
    static func shown(for stored: Int) -> Int {
        options.last { $0 <= stored } ?? 0
    }

    /// The creation day anchors undated tasks and prevents a late reminder from moving forward on every reload.
    static func date(days: Int, due: DueDate?, since: PlanDay, calendar: Calendar) -> PlanDay? {
        guard days > 0 else { return nil }
        guard let due else { return since.adding(days: days, calendar: calendar) }
        return max(since, PlanDay(due).adding(days: -days, calendar: calendar))
    }

    static func title(days: Int) -> String {
        switch days {
        case 0: String(localized: "Ohne")
        case 1: String(localized: "1 Tag vorher")
        default: String(localized: "\(days) Tage vorher")
        }
    }
}

extension AppSettings {
    /// The preselected follow-up distance as the picker in the settings reads and writes it.
    var waitingDefaultChoice: Int {
        get { WaitingDefaultFollowUp.shown(for: waitingDefaultFollowUpDays) }
        set { waitingDefaultFollowUpDays = WaitingDefaultFollowUp.shown(for: newValue) }
    }
}
