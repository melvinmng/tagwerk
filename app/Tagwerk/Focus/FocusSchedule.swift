import Foundation
import Observation
import TagwerkCore

/// The timer and the highlighted departure share one read of the day's plan.
@MainActor
@Observable
final class FocusSchedule {
    /// SwiftUI compares this on each tick. Only a change of day, session, plan or activity restarts the task.
    struct Request: Equatable {
        let sessionID: UUID
        let day: PlanDay
        let dayStart: Date
        let planRevision: Int

        init?(sessionID: UUID, date: Date, calendar: Calendar, planRevision: Int, isActive: Bool) {
            guard isActive else { return nil }
            self.sessionID = sessionID
            day = PlanDay(date: date, calendar: calendar)
            dayStart = day.startDate(in: calendar)
            self.planRevision = planRevision
        }
    }

    @ObservationIgnored private var generation = 0
    private var loaded: (request: Request, timeline: [TimelineRow])?

    func refresh(_ request: Request?, load: (PlanDay) async -> [TimelineRow]) async {
        guard !Task.isCancelled else { return }
        generation &+= 1
        let current = generation
        guard let request else {
            loaded = nil
            return
        }
        let timeline = await load(request.day)
        // A return to the foreground can issue an identical request while the old read is still pending.
        guard !Task.isCancelled, generation == current else { return }
        loaded = (request, timeline)
    }

    func upNext(for request: Request?, blockEventID: String?, at date: Date) -> FocusUpNext {
        guard let loaded, loaded.request == request else { return .empty }
        let start = loaded.request.dayStart
        return FocusUpNext.make(timeline: loaded.timeline, blockEventID: blockEventID,
                                nowMinutes: Int(date.timeIntervalSince(start) / 60), dayStart: start)
    }
}
