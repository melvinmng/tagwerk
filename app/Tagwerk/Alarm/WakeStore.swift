@preconcurrency import AlarmKit
import ActivityKit
import AppIntents
import SwiftUI

private struct WakeMetadata: AlarmMetadata {}

struct WakeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Wecker öffnen"
    static let supportedModes: IntentModes = .foreground(.immediate)
    static let isDiscoverable = false
    @Parameter(title: "Wecker") var token: String
    init() {}
    init(_ id: UUID) { token = id.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: token) { WakeStore.shared.begin(id) }
        return .result()
    }
}

/// A system dismissal is sufficient when there is no challenge. The second alarm
/// is scheduled from the time of dismissal, even if the app was not on screen.
struct WakeDismissIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Wecker beenden"
    static let supportedModes: IntentModes = .background
    static let isDiscoverable = false
    @Parameter(title: "Wecker") var token: String
    init() {}
    init(_ id: UUID) { token = id.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: token) { await WakeStore.shared.dismissSimple(id) }
        return .result()
    }
}

struct WakeRun: Identifiable {
    var id = UUID()
    var plan: WakePlan
    var preview = false
}

@MainActor @Observable final class WakeStore {
    static let shared = WakeStore()
    private struct Ticket: Codable {
        var id = UUID()
        var owner: UUID
        var date: Date?
        var days: Set<Int> = []
        var override: WakeOptions?
        var followUp = false
    }
    private struct State: Codable {
        var plans: [WakePlan] = []
        var tickets: [Ticket] = []
    }
    private var state = State()
    private let file = URL.applicationSupportDirectory.appending(path: "wake-plans.json")
    private(set) var busy = false
    var active: WakeRun?
    var error: String?
    var plans: [WakePlan] { state.plans }
    private var unreadable = false

    private init() {
        if FileManager.default.fileExists(atPath: file.path) {
            do { state = try JSONDecoder().decode(State.self, from: Data(contentsOf: file)) }
            catch { unreadable = true; self.error = error.localizedDescription }
        }
    }

    func next(on day: Date? = nil) -> (WakePlan, Date)? {
        plans.compactMap { plan -> (WakePlan, Date)? in
            let fire: Date?
            if let day { fire = plan.occurrence(on: day) } else { fire = plan.next(after: .now) }
            guard let fire, fire > .now else { return nil }
            return (plan, fire)
        }.min { $0.1 < $1.1 }
    }

    private func persist(_ snapshot: State) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        state = snapshot
    }

    private func tickets(_ plan: WakePlan) -> [Ticket] {
        guard plan.enabled else { return [] }
        if plan.weekdays.isEmpty {
            return [Ticket(owner: plan.id, date: WakePlan.at(plan.time, on: plan.date))]
        }
        let schedule = plan.bridge(after: .now)
        var result = schedule.fixed.map { fire in
            Ticket(owner: plan.id, date: fire, override: plan.exception?.date == fire ? plan.exception?.options : nil)
        }
        if !schedule.weekly.isEmpty { result.append(Ticket(owner: plan.id, days: schedule.weekly)) }
        return result
    }

    private func install(_ ticket: Ticket, plan: WakePlan) async throws {
        let options = ticket.override ?? plan.options
        let schedule: Alarm.Schedule
        if let date = ticket.date {
            guard date > .now else { throw CocoaError(.fileWriteInvalidFileName) }
            schedule = .fixed(date)
        } else {
            let days: [Locale.Weekday] = [.sunday,.monday,.tuesday,.wednesday,.thursday,.friday,.saturday]
            schedule = .relative(.init(time: .init(hour: plan.time / 60, minute: plan.time % 60),
                                       repeats: .weekly(ticket.days.sorted().map { days[$0 - 1] })))
        }
        let title: LocalizedStringResource = "\(plan.title)"
        let attributes = AlarmAttributes<WakeMetadata>(presentation: .init(alert: .init(title: title)), tintColor: .mint)
        let needsApp = !options.steps.isEmpty || options.limit > 0 || ticket.followUp
        let intent: any LiveActivityIntent = needsApp ? WakeIntent(ticket.id) : WakeDismissIntent(ticket.id)
        let sound: AlertConfiguration.AlertSound = options.sound == 0 ? .default : .named("Dawn.wav")
        let config = AlarmManager.AlarmConfiguration.alarm(schedule: schedule, attributes: attributes, stopIntent: intent, sound: sound)
        _ = try await AlarmManager.shared.schedule(id: ticket.id, configuration: config)
    }

    @discardableResult
    func save(_ plan: WakePlan, delete: Bool = false) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        error = nil
        var added: [Ticket] = []
        var removed: [Ticket] = []
        do {
            let newTickets = delete ? [] : tickets(plan)
            if !newTickets.isEmpty {
                guard try await AlarmManager.shared.requestAuthorization() == .authorized else {
                    error = String(localized: "Bitte Wecker in den iOS-Einstellungen erlauben.")
                    return false
                }
            }
            var copy = state
            if delete {
                copy.plans.removeAll { $0.id == plan.id }
            } else if let index = copy.plans.firstIndex(where: { $0.id == plan.id }) {
                copy.plans[index] = plan
            } else {
                copy.plans.append(plan)
            }
            let old = state.tickets.filter { $0.owner == plan.id && (!$0.followUp || delete || !plan.enabled) }
            for ticket in newTickets {
                try await install(ticket, plan: plan)
                added.append(ticket)
            }
            if !old.isEmpty {
                let live = try Set(AlarmManager.shared.alarms.map(\.id))
                for ticket in old where live.contains(ticket.id) {
                    try AlarmManager.shared.cancel(id: ticket.id)
                    removed.append(ticket)
                }
            }
            copy.tickets.removeAll { ticket in old.contains { $0.id == ticket.id } }
            copy.tickets += added
            try persist(copy)
            return true
        } catch {
            for ticket in added { try? AlarmManager.shared.cancel(id: ticket.id) }
            if let previous = plans.first(where: { $0.id == plan.id }) {
                for ticket in removed { try? await install(ticket, plan: previous) }
            }
            self.error = error.localizedDescription
            return false
        }
    }

    func delete(_ id: UUID, undo: UndoCenter) async -> Bool {
        guard let original = plans.first(where: { $0.id == id }), await save(original, delete: true) else { return false }
        undo.showDeletion(original.title) { [self] in
            Task {
                guard !self.plans.contains(where: { $0.id == id }) else { return }
                if !(await self.save(original)), self.error == nil {
                    self.error = String(localized: "Bitte erneut versuchen.")
                }
            }
        }
        return true
    }

    func restoreSeries() async {
        guard !busy else { return }
        let today = Calendar.current.startOfDay(for: .now)
        for original in plans {
            var plan = original
            if let special = plan.exception, special.date < today { plan.exception = nil }
            plan.skippedDays?.removeAll { $0 < today }
            if plan.skippedDays?.isEmpty == true { plan.skippedDays = nil }
            if plan != original { await save(plan) }
        }
    }

    func dismissSimple(_ id: UUID) async {
        guard let ticket = state.tickets.first(where: { $0.id == id }),
              var plan = plans.first(where: { $0.id == ticket.owner }) else { return }
        SleepView.endSession()
        if let options = ticket.override { plan.options = options }
        if !(await finish(WakeRun(plan: plan))) { active = WakeRun(plan: plan) }
        await restoreSeries()
    }

    func begin(_ id: UUID) {
        guard let ticket = state.tickets.first(where: { $0.id == id }),
              var plan = plans.first(where: { $0.id == ticket.owner }) else { return }
        if let options = ticket.override { plan.options = options }
        if ticket.followUp {
            var copy = state
            copy.tickets.removeAll { $0.id == id }
            try? persist(copy)
        }
        SleepView.endSession()
        active = WakeRun(plan: plan)
        Task { await restoreSeries() }
    }

    func finish(_ run: WakeRun, snooze: Bool = false, emergency: Bool = false) async -> Bool {
        guard !run.preview, !emergency else { return true }
        let plan = run.plan
        let options = plan.options
        var follow = snooze ? options : options.verification
        if snooze { follow?.limit -= 1 }
        guard let follow else { return true }
        let minutes = snooze ? options.snooze : options.delay
        let ticket = Ticket(owner: plan.id, date: Date.now.addingTimeInterval(Double(minutes * 60)), override: follow, followUp: true)
        do {
            try await install(ticket, plan: plan)
            var copy = state
            copy.tickets.append(ticket)
            try persist(copy)
            return true
        } catch {
            try? AlarmManager.shared.cancel(id: ticket.id)
            self.error = error.localizedDescription
            return false
        }
    }
}
