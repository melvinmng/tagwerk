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

    /// The label of a value in the picker.
    static func title(days: Int) -> String {
        switch days {
        case 0: String(localized: "Ohne")
        case 1: String(localized: "Morgen")
        case 3: String(localized: "In 3 Tagen")
        case 7: String(localized: "In 1 Woche")
        case 14: String(localized: "In 2 Wochen")
        default: String(localized: "In \(days) Tagen")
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

/// Identifiers of the waiting rows in the settings.
extension AccessibilityID {
    enum SettingsWaiting {
        static let followUpSwitch = "settings.waitingFollowUps"
        static let defaultFollowUp = "settings.waitingDefaultFollowUp"
    }
}
