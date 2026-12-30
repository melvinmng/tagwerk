@preconcurrency import AlarmKit
import ActivityKit
import AppIntents
import SwiftUI

private struct WakeMetadata: AlarmMetadata {}

struct WakeTicket: Codable, Equatable {
    var id = UUID()
    var owner: UUID
    var date: Date?
    var days: Set<Int> = []
    var override: WakeOptions?
    var followUp = false
    var snoozed: Bool?
    // Absent on older tickets. Never repair a follow-up once cancellation was requested.
    var cancellationRequested: Bool?
    var recovery: Bool?
    // Older registrations played the system sound for the default choice and stopped without confirmation.
    var deliveryVersion: Int? = 1

    func requiresUpdate(plan: WakePlan, after now: Date, current: WakeRegistration?) -> Bool {
        guard deliveryVersion == nil, !followUp, current?.state == .scheduled,
              let next = date ?? plan.next(after: now) else { return false }
        // Never risk an imminent alarm during an application update.
        return next.timeIntervalSince(now) > 120
    }

    /// The stop intent can arrive well after iOS began alerting, even across midnight.
    /// Continue the existing escalation instead of replaying the softest part on unlock.
    func startOfAlert(for plan: WakePlan, at now: Date, calendar: Calendar = .current) -> Date {
        if let date { return min(now, date) }
        for offset in [0, -1] {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  days.contains(calendar.component(.weekday, from: day)) else { continue }
            let scheduled = WakePlan.at(plan.time, on: day, calendar: calendar)
            if scheduled <= now { return scheduled }
        }
        return now
    }

    func matches(_ other: Self) -> Bool {
        owner == other.owner && date == other.date && days == other.days &&
            override == other.override && followUp == other.followUp
    }

    func schedule(for plan: WakePlan) throws -> Alarm.Schedule {
        if let date { return .fixed(date) }
        let weekdays: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
        guard !days.isEmpty, days.allSatisfy({ (1...7).contains($0) }), (0..<1440).contains(plan.time) else {
            throw WakeScheduleError.unconfirmed
        }
        let time = Alarm.Schedule.Relative.Time(hour: plan.time / 60, minute: plan.time % 60)
        return .relative(.init(time: time, repeats: .weekly(days.sorted().map { weekdays[$0 - 1] })))
    }
}

struct WakeRegistration {
    let schedule: Alarm.Schedule?
    let state: Alarm.State

    /// Keep a ringing backup and any earlier one still due. A stale or delayed registration
    /// with the right identifier must not suppress a repair after a clock change or restart.
    func protects(from now: Date, until deadline: Date) -> Bool {
        if state == .alerting { return true }
        guard state == .scheduled, case .fixed(let fire) = schedule else { return false }
        // AlarmKit can round to seconds. Do not replace an alarm that is just starting to fire.
        return fire.timeIntervalSince(now) > -1 && fire.timeIntervalSince(deadline) < 1
    }

    func confirms(_ requested: Alarm.Schedule) -> Bool {
        guard state == .scheduled || state == .alerting else { return false }
        if case .relative(let actual) = schedule, case .relative(let expected) = requested,
           case .weekly(let actualDays) = actual.repeats, case .weekly(let expectedDays) = expected.repeats {
            return actual.time == expected.time && Set(actualDays) == Set(expectedDays)
        }
        if case .fixed(let actual) = schedule, case .fixed(let expected) = requested {
            // The system can round a follow-up that was set between two whole seconds.
            return abs(actual.timeIntervalSince(expected)) < 1
        }
        return schedule == requested
    }
}

enum WakeScheduleError: LocalizedError, Equatable {
    case permission, unconfirmed, expired

    var errorDescription: String? {
        switch self {
        case .permission: String(localized: "Bitte Wecker in den iOS-Einstellungen erlauben.")
        case .unconfirmed: String(localized: "iOS hat den Wecker nicht bestätigt. Bitte erneut prüfen.")
        case .expired: String(localized: "Bitte eine zukünftige Uhrzeit wählen.")
        }
    }
}

@MainActor
protocol WakeScheduling {
    var authorized: Bool { get }
    func requestAccess() async throws -> Bool
    func registrations() throws -> [UUID: WakeRegistration]
    func schedule(_ ticket: WakeTicket, plan: WakePlan) async throws
    func cancel(_ id: UUID) throws
}

@MainActor
struct SystemWakeScheduler: WakeScheduling {
    var authorized: Bool { AlarmManager.shared.authorizationState == .authorized }

    func requestAccess() async throws -> Bool {
        try await AlarmManager.shared.requestAuthorization() == .authorized
    }

    func registrations() throws -> [UUID: WakeRegistration] {
        try AlarmManager.shared.alarms.reduce(into: [:]) { result, alarm in
            result[alarm.id] = WakeRegistration(schedule: alarm.schedule, state: alarm.state)
        }
    }

    func schedule(_ ticket: WakeTicket, plan: WakePlan) async throws {
        if let date = ticket.date, date <= .now { throw WakeScheduleError.expired }
        let options = ticket.override ?? plan.options
        let schedule = try ticket.schedule(for: plan)
        let title: LocalizedStringResource = "\(plan.title)"
        let attributes = AlarmAttributes<WakeMetadata>(presentation: .init(alert: .init(title: title)), tintColor: .mint)
        let intent = WakeIntent(ticket.id)
        let sound: AlertConfiguration.AlertSound
        if let name = ticket.recovery == true ? "Pulse" : options.tone.resource, Bundle.main.url(forResource: name, withExtension: "wav") != nil {
            sound = .named(name + ".wav")
        } else {
            sound = .default
        }
        let config = AlarmManager.AlarmConfiguration.alarm(schedule: schedule, attributes: attributes, stopIntent: intent, sound: sound)
        let installed = try await AlarmManager.shared.schedule(id: ticket.id, configuration: config)
        guard installed.id == ticket.id,
              WakeRegistration(schedule: installed.schedule, state: installed.state).confirms(schedule) else {
            try? cancel(ticket.id)
            throw WakeScheduleError.unconfirmed
        }
    }

    func cancel(_ id: UUID) throws {
        try AlarmManager.shared.cancel(id: id)
    }
}
