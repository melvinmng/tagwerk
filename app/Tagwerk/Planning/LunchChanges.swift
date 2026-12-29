import Foundation
import TagwerkCore

/// The day and times the user saw when asked to change the default.
struct LunchDefaultProposal: Equatable {
    let day: PlanDay
    let range: Range<Int>
}

struct LunchBarOffer: Equatable {
    let proposal: LunchDefaultProposal
    let id = UUID()
    var isConfirming = false

    /// Renew the timer for every offer. Pause it while the user is deciding.
    var timeoutID: UUID? { isConfirming ? nil : id }
}

extension PlanningModel {
    /// The day's own break takes precedence over the default. Returns `nil` without a break.
    func lunch(on day: PlanDay) -> Range<Int>? {
        let value = marks.lunch(on: day) ?? (settings.lunchStartMinutes, settings.lunchDurationMinutes)
        return value.minutes > 0 ? value.startMinutes..<(value.startMinutes + value.minutes) : nil
    }

    /// Moves or resizes the break on this day only (snapped to 15 min, kept inside the day).
    @discardableResult
    func storeLunch(startMinutes: Int, minutes: Int, on day: PlanDay) -> LunchDefaultProposal {
        let range = clampedBlock(startMinutes: snapped(minutes: startMinutes), duration: snapped(minutes: minutes),
                                 dayLength: day.dayLengthMinutes(in: calendar))
        marks.setLunch(startMinutes: range.lowerBound, minutes: range.count, on: day)
        return LunchDefaultProposal(day: day, range: range)
    }

    func setLunch(startMinutes: Int, minutes: Int, on day: PlanDay) async {
        storeLunch(startMinutes: startMinutes, minutes: minutes, on: day)
        await reload()
    }

    /// No break on this day.
    func removeLunch(on day: PlanDay) async {
        marks.setLunch(startMinutes: settings.lunchStartMinutes, minutes: 0, on: day)
        await reload()
    }

    /// "Widerrufen": back to the setting for this day.
    func resetLunch(on day: PlanDay) async {
        marks.clearLunch(on: day)
        await reload()
    }

    func hasOwnLunch(on day: PlanDay) -> Bool { marks.lunch(on: day) != nil }

    func lunchDefaultProposal(on day: PlanDay) -> LunchDefaultProposal? {
        guard let value = marks.lunch(on: day), value.minutes > 0 else { return nil }
        return LunchDefaultProposal(day: day, range: value.startMinutes..<(value.startMinutes + value.minutes))
    }

    /// Apply exactly the confirmed range, while it is still the day's own break.
    func applyLunchDefault(_ proposal: LunchDefaultProposal) async {
        guard lunchDefaultProposal(on: proposal.day) == proposal else { return }
        settings.lunchStartMinutes = proposal.range.lowerBound
        settings.lunchDurationMinutes = proposal.range.count
        marks.clearLunch(on: proposal.day)
        await reload()
    }
}
