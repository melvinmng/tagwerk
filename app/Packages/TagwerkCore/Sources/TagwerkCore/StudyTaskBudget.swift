import Foundation

/// Reserve unfinished one-off work before sharing the remaining minutes across all study goals.
/// A day assignment and a deadline for the same task never create two reservations.
public struct StudyTaskBudget: Equatable, Sendable {
    public struct Commitment: Sendable {
        public let id: TaskID
        public let target: PlanDay
        public let earliest: PlanDay?
        public let cutoff: Int?
        public let remainingMinutes: Int?
        public let laterCreditMinutes: Int

        /// Cutoff is an elapsed minute on the target day. Use nil for an untimed commitment.
        public init(id: TaskID, target: PlanDay, earliest: PlanDay?, cutoff: Int?, remainingMinutes: Int?,
                    laterCreditMinutes: Int = 0) {
            self.id = id
            self.target = target
            self.earliest = earliest
            self.cutoff = cutoff
            self.remainingMinutes = remainingMinutes.map { max(0, $0) }
            self.laterCreditMinutes = max(0, laterCreditMinutes)
        }
    }

    public private(set) var reservedMinutes: [PlanDay: Int] = [:]
    public private(set) var missingEstimateCount = 0
    public private(set) var shortfallMinutes = 0

    public init(capacities: [DeadlineCapacity], commitments: [Commitment]) throws {
        let days = capacities.sorted { $0.day < $1.day }
        guard let last = days.last?.day else { return }
        var seen = Set<TaskID>()
        let ordered = commitments.sorted {
            ($0.target, $0.cutoff ?? .max, $0.id.key) < ($1.target, $1.cutoff ?? .max, $1.id.key)
        }
        for item in ordered where item.target <= last && seen.insert(item.id).inserted {
            try Task.checkCancellation()
            guard var remaining = item.remainingMinutes else {
                missingEstimateCount += 1
                continue
            }
            // Prefer the assigned day, then earlier free time. A missed commitment still
            // competes with learning on the next available day, including overdue work.
            for day in days.reversed() where day.day <= item.target {
                guard remaining > 0 else { break }
                if let earliest = item.earliest, day.day < earliest { break }
                let limit = day.day == item.target ? item.cutoff : nil
                let free = limit.map { day.freeMinutes(before: $0) } ?? day.freeMinutes
                let part = min(remaining, max(0, free - (reservedMinutes[day.day] ?? 0)))
                reservedMinutes[day.day, default: 0] += part
                remaining -= part
            }
            // Work scheduled after the target cannot make it timely, but reduces the backlog.
            remaining = max(0, remaining - item.laterCreditMinutes)
            for day in days where day.day >= item.target {
                guard remaining > 0 else { break }
                if let earliest = item.earliest, day.day < earliest { continue }
                let part = min(remaining, day.freeMinutes - (reservedMinutes[day.day] ?? 0))
                reservedMinutes[day.day, default: 0] += part
                remaining -= part
            }
            let (sum, overflow) = shortfallMinutes.addingReportingOverflow(remaining)
            guard !overflow else { throw StudyPlan.PlanningError.minuteOverflow }
            shortfallMinutes = sum
        }
    }
}
