import Foundation
import TagwerkCore

/// Texts of the day panel, list sections and AI button that depend on the shown day (plan-tomorrow, F3):
/// today, tomorrow or a later day. Whole sentences per case, so that translations can inflect them.
enum DayPanelText {
    enum Relation: Equatable {
        case today, tomorrow, later
    }

    /// Past days count as "today": the panel never offers to commit work to them.
    static func relation(of day: PlanDay, today: PlanDay, calendar: Calendar) -> Relation {
        if day <= today { return .today }
        return day == today.adding(days: 1, calendar: calendar) ? .tomorrow : .later
    }

    /// The row button that commits a task to the shown day.
    static func commitTitle(day: PlanDay, today: PlanDay, calendar: Calendar) -> String {
        switch relation(of: day, today: today, calendar: calendar) {
        case .today: String(localized: "Heute")
        case .tomorrow: String(localized: "Morgen")
        case .later: String(localized: "Einplanen")
        }
    }

    /// Section of tasks due on the shown day that are not committed to a day.
    static func dueSectionTitle(day: PlanDay, today: PlanDay, calendar: Calendar) -> String {
        switch relation(of: day, today: today, calendar: calendar) {
        case .today: String(localized: "Heute offen, nicht zugeordnet")
        case .tomorrow: String(localized: "Morgen fällig, nicht zugeordnet")
        case .later: String(localized: "An diesem Tag fällig, nicht zugeordnet")
        }
    }

    /// The bar after moving the lunch break: "Pause morgen 12:00–13:00" or "Morgen keine Pause".
    static func lunchLine(_ range: Range<Int>?, day: PlanDay, today: PlanDay, calendar: Calendar) -> String {
        let isTomorrow = day == today.adding(days: 1, calendar: calendar)
        let weekday = DateText.shortWeekday(day, calendar: calendar)
        guard let range else {
            if day == today { return String(localized: "Heute keine Pause") }
            if isTomorrow { return String(localized: "Morgen keine Pause") }
            return String(localized: "\(weekday) keine Pause")
        }
        let from = DateText.time(minutes: range.lowerBound, calendar: calendar)
        let to = DateText.time(minutes: range.upperBound % (24 * 60), calendar: calendar)
        if day == today { return String(localized: "Pause heute \(from)–\(to)") }
        if isTomorrow { return String(localized: "Pause morgen \(from)–\(to)") }
        return String(localized: "Pause \(weekday) \(from)–\(to)")
    }

    static func removeLunchTitle(day: PlanDay, today: PlanDay) -> String {
        if day == today { return String(localized: "Heute keine Pause") }
        return String(localized: "An diesem Tag keine Pause")
    }

    static func lunchDefaultTime(_ range: Range<Int>, calendar: Calendar) -> String {
        let from = DateText.time(minutes: range.lowerBound, calendar: calendar)
        let to = DateText.time(minutes: range.upperBound % (24 * 60), calendar: calendar)
        return String(localized: "Neuer Standard von \(from) bis \(to)")
    }

    /// The date is already in the toolbar. Always identify the planning method and keep the carryover count.
    static func planTitle(scope: PlanScope, day: PlanDay, today: PlanDay, leftCount: Int, calendar: Calendar) -> String {
        guard scope == .day, leftCount > 0, relation(of: day, today: today, calendar: calendar) == .tomorrow else {
            return AIPlanBar.planTitle(scope)
        }
        return String(localized: "Mit KI planen · \(leftCount) von heute")
    }

    /// The evening line on today's card: "Morgen planen", or "Mo. planen" when tomorrow is off.
    static func eveningTitle(day: PlanDay, today: PlanDay, calendar: Calendar) -> String {
        if relation(of: day, today: today, calendar: calendar) == .tomorrow { return String(localized: "Morgen planen") }
        let weekday = DateText.shortWeekday(day, calendar: calendar)
        return String(localized: "\(weekday) planen")
    }

    /// "Do. 19. Nov. · 3 h 15 frei · 2 von heute übrig" (date in the locale's format).
    static func eveningDetail(day: PlanDay, freeMinutes: Int, leftCount: Int, calendar: Calendar) -> String {
        let date = day.startDate(in: calendar)
            .formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated))
        let free = String(localized: "\(CapacityText.duration(freeMinutes)) frei")
        guard leftCount > 0 else { return "\(date) · \(free)" }
        return "\(date) · \(free) · " + String(localized: "\(leftCount) von heute übrig")
    }

    /// The header button of "Von heute übrig".
    static func moveAllTitle(day: PlanDay, today: PlanDay, calendar: Calendar) -> String {
        relation(of: day, today: today, calendar: calendar) == .tomorrow
            ? String(localized: "Alle auf morgen") : String(localized: "Alle einplanen")
    }

    /// Footer of the due section in list mode.
    static func commitFooter(day: PlanDay, today: PlanDay, calendar: Calendar) -> String {
        switch relation(of: day, today: today, calendar: calendar) {
        case .today: String(localized: "„Heute“ antippen, dann die Aufgabe in eine Lücke ziehen.")
        case .tomorrow: String(localized: "„Morgen“ antippen, dann die Aufgabe in eine Lücke ziehen.")
        case .later: String(localized: "„Einplanen“ antippen, dann die Aufgabe in eine Lücke ziehen.")
        }
    }

    /// Shown in list mode when nothing is committed to the day yet.
    static func emptyPlannedHint(day: PlanDay, today: PlanDay, calendar: Calendar) -> String {
        switch relation(of: day, today: today, calendar: calendar) {
        case .today: String(localized: "Tippe im Aufgabenmenü unter „Einplanen“ auf „Heute“.")
        case .tomorrow: String(localized: "Tippe im Aufgabenmenü unter „Einplanen“ auf „Morgen“.")
        case .later: String(localized: "Wähle im Aufgabenmenü unter „Einplanen“ den gewünschten Tag.")
        }
    }
}
