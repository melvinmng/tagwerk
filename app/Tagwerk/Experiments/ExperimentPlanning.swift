import Foundation
import TagwerkCore

extension PlanningModel {
    /// The common input is also used for remote requests, widgets and manual calendar edits. Never change it in place.
    func localPlanningInput(_ input: PlanInputDay) -> PlanInputDay {
        guard let window = experiments.buffer(on: input.day) else { return input }
        return input.reserving(window)
    }

    func localCapacity(_ plan: DayPlan) -> DayCapacity {
        let input = localCapacityInput(plan)
        return input.reservation == plan.capacityInput.reservation ? plan.capacity : TagwerkCore.capacity(input)
    }

    func localCapacityInput(_ plan: DayPlan) -> CapacityInput {
        var input = plan.capacityInput
        if let window = experiments.buffer(on: plan.day) { input.reservation = window }
        return input
    }

    /// Check the full interval, not just the extra minutes beyond the usual event buffer.
    func experimentConflict(in plan: DayPlan) -> Bool? {
        guard let window = experiments.buffer(on: plan.day) else { return nil }
        let input = plan.capacityInput
        return (input.busyIntervals + input.travelIntervals + input.blockIntervals).contains { $0.overlaps(window) }
    }

    func conflictsWithReservation(_ suggestion: PlanSuggestion) -> Bool {
        guard suggestion.kind == .block, let wall = suggestion.startMinutes, let duration = suggestion.minutes,
              (1...1440).contains(duration), let window = experiments.buffer(on: suggestion.day) else { return false }
        let elapsed = suggestion.day.elapsedMinutes(forWallMinutes: wall, calendar: calendar)
        return window.overlaps(elapsed..<(elapsed + duration))
    }

    static var reservationConflict: String {
        String(localized: "Dieser Zeitraum wird intern frei gehalten. Wähle eine andere Zeit oder gib den Puffer für diesen Tag frei.")
    }
}
