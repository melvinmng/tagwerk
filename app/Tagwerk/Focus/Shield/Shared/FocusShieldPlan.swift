import Foundation
import ManagedSettings

/// A random revision distinguishes callbacks from an earlier plan, even when a
/// session was only paused. No task, calendar or account identifiers leave the app.
struct FocusShieldPlan: Codable, Equatable, Sendable {
    static let prefix = "tagwerk.focus."
    let revision: UUID
    let work: [DateInterval]

    init(work: [DateInterval]) {
        revision = UUID()
        self.work = work
    }

    func name(at index: Int) -> String { "\(Self.prefix)\(revision.uuidString).\(index)" }

    func owns(_ name: String) -> Bool { work.indices.contains { self.name(at: $0) == name } }

    func isWorking(at date: Date) -> Bool {
        work.contains { $0.start <= date && date < $0.end }
    }

    /// Device Activity requires a 15-minute interval. For shorter work, keep
    /// the real end and request an end warning at the real start. Earlier callbacks
    /// only reconcile the plan at the current time, so they cannot start work early.
    struct Window: Equatable {
        let start: Date
        let end: Date
        let warningSeconds: Int?

        init(_ work: DateInterval) {
            let from = Date(timeIntervalSince1970: work.start.timeIntervalSince1970.rounded(.up))
            end = Date(timeIntervalSince1970: work.end.timeIntervalSince1970.rounded(.up))
            start = min(from, end.addingTimeInterval(-15 * 60))
            warningSeconds = from > start && from < end ? Int(end.timeIntervalSince(from)) : nil
        }
    }
}

/// A missing file means the feature is off. An enabled preference can have no
/// active schedule, e.g. while paused or after the last work interval.
struct FocusShieldState: Codable, Equatable {
    static let maximumExceptions = 50
    var exceptions: Set<ApplicationToken>
    var plan: FocusShieldPlan?
}
