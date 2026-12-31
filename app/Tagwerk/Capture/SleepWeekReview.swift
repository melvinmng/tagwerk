import Foundation
import Observation

/// Keep Health-derived figures only for the current page and consent generation.
@MainActor @Observable
final class SleepWeekReview {
    enum HealthStatus { case off, empty, loaded, failed }

    private let session: SleepSession
    private(set) var weekStart: Date?
    private var local: SleepWeek?
    private var combined: SleepWeek?
    private var generation: UUID?
    private var request = UUID()
    private var status: HealthStatus = .off
    private(set) var historyFailed = false

    init(session: SleepSession) { self.session = session }

    var healthStatus: HealthStatus { generation == session.healthSync.readGeneration ? status : .off }
    var figures: SleepWeek? { healthStatus == .loaded ? combined : local }
    var isVisible: Bool { historyFailed || figures?.isEmpty == false || healthStatus == .empty || healthStatus == .failed }

    func clearHealth() {
        request = UUID()
        combined = nil
        status = .off
        generation = nil
    }

    func load(in interval: DateInterval, calendar: Calendar, now: Date) async {
        clearHealth()
        let current = request
        let range = interval.start..<interval.end
        weekStart = range.lowerBound
        local = nil
        // Include neighboring nights before merging stages that straddle a week boundary.
        guard let from = calendar.date(byAdding: .day, value: -1, to: interval.start),
              let until = calendar.date(byAdding: .day, value: 1, to: interval.end) else { return }
        let nights: [Night]
        do {
            try session.requireCompleteHistory()
            nights = try session.history.nights(endingIn: from..<until)
            historyFailed = false
        } catch {
            historyFailed = true
            nights = []
        }
        local = SleepWeek(nights: nights, samples: [], endingIn: range, calendar: calendar, now: now)
        let sync = session.healthSync
        guard sync.reads else { return }
        generation = sync.readGeneration
        do {
            let samples = try await sync.observations(in: DateInterval(start: from, end: until))
            guard current == request, generation == sync.readGeneration, !Task.isCancelled else { return }
            let result = SleepWeek(nights: nights, samples: samples, endingIn: range, calendar: calendar, now: now)
            // A bed interval extending into next week can move a local timer out of this page.
            // Always retain the merged result when the query changed the assignment.
            if result == local && SleepWeek(nights: [], samples: samples, endingIn: range, calendar: calendar, now: now).isEmpty {
                status = .empty
            } else {
                combined = result
                status = .loaded
            }
        } catch {
            guard current == request, generation == sync.readGeneration, !Task.isCancelled else { return }
            status = .failed
        }
    }
}
