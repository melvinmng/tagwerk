import Foundation

public enum TelemetryChannel: String, Codable, CaseIterable, Sendable {
    case usage, diagnostics
}

/// The only input accepted from features. There is deliberately no context dictionary or error parameter.
public enum TelemetryOutcome: CaseIterable, Sendable {
    case dayGenerated, dayEmpty, dayCancelled
    case assistedGenerated, assistedEmpty, assistedCancelled, assistedUnavailable, assistedInvalid
    case proposalAccepted, proposalPartiallyApplied, proposalDiscarded, proposalFailed
    case taskSaved, taskCancelled, taskFailed, taskReminderFailed
    case calendarSaved, calendarSystemSaved, calendarCancelled, calendarFailed
    case syncCompleted, syncCancelled, syncOffline, syncDenied, syncFailed

    var usage: Signal? {
        switch self {
        case .dayGenerated: .dayGenerated
        case .dayEmpty: .dayEmpty
        case .dayCancelled: .dayCancelled
        case .assistedGenerated: .assistedGenerated
        case .assistedEmpty: .assistedEmpty
        case .assistedCancelled: .assistedCancelled
        case .assistedUnavailable, .assistedInvalid: .assistedFailed
        case .proposalAccepted, .proposalPartiallyApplied: .proposalAccepted
        case .proposalDiscarded: .proposalDiscarded
        case .proposalFailed: .proposalFailed
        case .taskSaved: .taskSaved
        case .taskCancelled: .taskCancelled
        case .taskFailed: .taskFailed
        case .taskReminderFailed: nil
        case .calendarSaved: .calendarSaved
        case .calendarSystemSaved: .calendarSystemSaved
        case .calendarCancelled: .calendarCancelled
        case .calendarFailed: .calendarFailed
        case .syncCompleted: .syncCompleted
        case .syncCancelled: .syncCancelled
        case .syncOffline, .syncDenied, .syncFailed: .syncFailed
        }
    }

    var diagnostic: Signal? {
        switch self {
        case .assistedUnavailable: .plannerUnavailable
        case .assistedInvalid: .plannerResponse
        case .proposalFailed, .proposalPartiallyApplied: .proposalWrite
        case .taskFailed: .taskWrite
        case .taskReminderFailed: .reminderWrite
        case .calendarFailed: .calendarWrite
        case .syncOffline: .syncOffline
        case .syncDenied: .syncDenied
        case .syncFailed: .syncService
        default: nil
        }
    }
}

enum Signal: String, Codable, CaseIterable, Sendable {
    case dayGenerated = "day_generated", dayEmpty = "day_empty", dayCancelled = "day_cancelled"
    case assistedGenerated = "assisted_generated", assistedEmpty = "assisted_empty"
    case assistedCancelled = "assisted_cancelled", assistedFailed = "assisted_failed"
    case proposalAccepted = "proposal_accepted", proposalDiscarded = "proposal_discarded", proposalFailed = "proposal_failed"
    case taskSaved = "task_saved", taskCancelled = "task_cancelled", taskFailed = "task_failed"
    case calendarSystemSaved = "calendar_system_saved"
    case calendarSaved = "calendar_saved", calendarCancelled = "calendar_cancelled", calendarFailed = "calendar_failed"
    case syncCompleted = "sync_completed", syncCancelled = "sync_cancelled", syncFailed = "sync_failed"
    case plannerUnavailable = "planner_unavailable", plannerResponse = "planner_response"
    case proposalWrite = "proposal_write", taskWrite = "task_write", reminderWrite = "reminder_write"
    case calendarWrite = "calendar_write", syncOffline = "sync_offline", syncDenied = "sync_denied", syncService = "sync_service"

    var channel: TelemetryChannel {
        switch self {
        case .plannerUnavailable, .plannerResponse, .proposalWrite, .taskWrite, .reminderWrite, .calendarWrite,
             .syncOffline, .syncDenied, .syncService: .diagnostics
        default: .usage
        }
    }

    var allowedInPilot: Bool {
        switch self {
        case .calendarSaved, .calendarSystemSaved, .calendarCancelled, .calendarFailed, .calendarWrite: false
        case .dayGenerated, .dayEmpty, .dayCancelled, .assistedGenerated, .assistedEmpty, .assistedCancelled,
             .assistedFailed, .proposalAccepted, .proposalDiscarded, .proposalFailed, .taskSaved, .taskCancelled,
             .taskFailed, .syncCompleted, .syncCancelled, .syncFailed, .plannerUnavailable, .plannerResponse,
             .proposalWrite, .taskWrite, .reminderWrite, .syncOffline, .syncDenied, .syncService: true
        }
    }

    var measuresDuration: Bool {
        switch self {
        case .dayGenerated, .assistedGenerated, .taskSaved, .calendarSaved, .syncCompleted: true
        default: channel == .diagnostics
        }
    }
}

enum Latency: String, Codable, CaseIterable, Sendable {
    case under250 = "lt250", under1000 = "lt1000", under3000 = "lt3000", under10000 = "lt10000", longer = "gte10000"

    init(_ elapsed: Duration) {
        switch elapsed {
        case ..<(.milliseconds(250)): self = .under250
        case ..<(.seconds(1)): self = .under1000
        case ..<(.seconds(3)): self = .under3000
        case ..<(.seconds(10)): self = .under10000
        default: self = .longer
        }
    }
}

public struct TelemetryRelease: Sendable, Equatable {
    let version: String
    let build: Int

    public init?(version: String, build: String) {
        guard version.wholeMatch(of: /[0-9]{1,3}\.[0-9]{1,3}(\.[0-9]{1,3})?/) != nil,
              build.wholeMatch(of: /[1-9][0-9]{0,5}/) != nil, let number = Int(build) else { return nil }
        self.version = version
        self.build = number
    }
}

struct Sample: Codable, Equatable, Sendable {
    let seq: Int
    /// Fifteen-second steps since the first allowed event in this channel.
    let offset: Int
    let kind: Signal
    let duration: Latency?
}

struct Batch: Codable, Sendable {
    let schema: Int
    let channel: TelemetryChannel
    let version: String
    let build: Int
    let session: UUID
    var events: [Sample]

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }
}

struct Session {
    let id: UUID
    let start: Duration
    var last: Duration
    var sequence = 0

    func isCurrent(at now: Duration) -> Bool {
        now >= last && now - last < .seconds(900) && now - start < .seconds(3600) && sequence < 120
    }

    mutating func record(_ kind: Signal, at now: Duration, elapsed: Duration) -> Sample {
        last = now
        sequence += 1
        return Sample(seq: sequence, offset: Int((now - start).components.seconds / 15), kind: kind,
                      duration: kind.measuresDuration ? Latency(elapsed) : nil)
    }
}
