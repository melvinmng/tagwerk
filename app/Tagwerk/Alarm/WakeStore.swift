@preconcurrency import AlarmKit
import AppIntents
import SwiftUI

struct WakeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Wecker öffnen"
    static let supportedModes: IntentModes = [.background, .foreground(.deferred)]
    static let isDiscoverable = false
    @Parameter(title: "Wecker") var token: String
    init() {}
    init(_ id: UUID) { token = id.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: token) { await WakeStore.shared.begin(id) }
        return .result()
    }
}

/// Keep the intent type embedded in existing registrations. A system dismissal can
/// come from a hardware button, so it must follow the same handoff as a new alarm.
struct WakeDismissIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Wecker beenden"
    static let supportedModes: IntentModes = [.background, .foreground(.deferred)]
    static let isDiscoverable = false
    @Parameter(title: "Wecker") var token: String
    init() {}
    init(_ id: UUID) { token = id.uuidString }
    @MainActor func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: token) { await WakeStore.shared.begin(id) }
        return .result()
    }
}

struct WakeRun: Identifiable, Codable, Equatable {
    var id = UUID()
    var plan: WakePlan
    var preview = false
    var sourceID: UUID?
    var beganAt: Date?
    var quietUntil: Date?
    var recoveryID: UUID?
}

@MainActor @Observable final class WakeStore {
    static let shared: WakeStore = {
        #if DEBUG && targetEnvironment(simulator)
        if UITestMode.isActive { return UITestWakeSystem.shared.makeStore() }
        #endif
        return WakeStore()
    }()
    private struct State: Codable, Equatable {
        var plans: [WakePlan] = []
        var tickets: [WakeTicket] = []
        var pending: [WakeRun]?
    }
    @ObservationIgnored weak var sleepSession: SleepSession? {
        didSet {
            // The alarm intent may have run before the app finished opening its store.
            if active != nil { sleepSession?.stop() }
        }
    }
    private var state = State()
    private let file: URL
    private let system: any WakeScheduling
    private let clock: () -> Date
    private(set) var warning: WakeScheduleError?
    private(set) var lastVerified: Date?
    private(set) var busy = false
    var active: WakeRun? { state.pending?.first }
    let ringer: WakeRinger
    private var audibleRun: UUID?
    private var backgrounded = false
    private var awaitingUnlock: [UUID] = []
    private var installingRecoveryID: UUID?
    private var retryingRecoveryID: UUID?
    @ObservationIgnored private var retryingSchedule = false
    private static let retryDelays = [1, 2, 4, 8]
    private(set) var recoveryFailed = false
    var error: String?
    var plans: [WakePlan] { state.plans }
    private var unreadable = false

    /// Only a readable store can distinguish an empty schedule from a failed load.
    func plansForBackup() throws -> [WakePlan] {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        return state.plans
    }

    init(file: URL = URL.applicationSupportDirectory.appending(path: "wake-plans.json"),
         system: any WakeScheduling = SystemWakeScheduler(), output: any WakeAudioOutput = AlarmAudioOutput(),
         clock: @escaping () -> Date = { .now }) {
        ringer = WakeRinger(output: output)
        self.file = file
        self.system = system
        self.clock = clock
        readPlans()
    }

    private func readPlans() {
        do {
            let data = try Data(contentsOf: file)
            state = try JSONDecoder().decode(State.self, from: data)
            unreadable = false
            error = nil
        } catch CocoaError.fileReadNoSuchFile where !unreadable {
            // No saved alarms yet.
        } catch {
            unreadable = true
            self.error = error.localizedDescription
            warning = .unconfirmed
        }
    }

    func next(on day: Date? = nil) -> (WakePlan, Date)? {
        let now = clock()
        return plans.compactMap { plan -> (WakePlan, Date)? in
            let fire: Date?
            if let day { fire = plan.occurrence(on: day) } else { fire = plan.next(after: now) }
            guard let fire, fire > now else { return nil }
            return (plan, fire)
        }.min { $0.1 < $1.1 }
    }

    struct FollowUp: Equatable {
        let id: UUID
        let title: String
        let date: Date
        let snoozed: Bool?
    }

    func nextFollowUp(after now: Date) -> FollowUp? {
        let earliest = state.tickets.filter {
            $0.followUp && ($0.date ?? .distantPast) > now
        }.min { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        guard let earliest, let date = earliest.date else { return nil }
        let title = switch earliest.snoozed {
        case true?: String(localized: "Schlummern")
        case false?: String(localized: "Wach-Prüfung")
        case nil: String(localized: "Nächster Alarm")
        }
        return FollowUp(id: earliest.id, title: title, date: date, snoozed: earliest.snoozed)
    }

    func cancelFollowUp(_ id: UUID) async -> Bool {
        guard !busy else { error = String(localized: "Bitte erneut versuchen."); return false }
        busy = true
        defer { busy = false }
        do {
            guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
            guard let index = state.tickets.firstIndex(where: { $0.id == id && $0.followUp }) else { return true }
            // Commit the request before touching AlarmKit. Keep the ticket available
            // for a manual retry if the system rejects the request or cannot be read.
            var snapshot = state
            if snapshot.tickets[index].cancellationRequested != true {
                snapshot.tickets[index].cancellationRequested = true
                try persist(snapshot)
            }
            try cancelRegistration(id)
            snapshot.tickets.remove(at: index)
            error = nil
            // The cancellation is durable. A failed cleanup can no longer rearm it.
            persistOrKeepInMemory(snapshot)
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    private func persist(_ snapshot: State) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        state = snapshot
    }

    private func tickets(_ plan: WakePlan, after now: Date) -> [WakeTicket] {
        guard plan.enabled else { return [] }
        if plan.weekdays.isEmpty {
            let fire = WakePlan.at(plan.time, on: plan.date)
            return fire > now ? [WakeTicket(owner: plan.id, date: fire)] : []
        }
        let schedule = plan.bridge(after: now)
        var result = schedule.fixed.map { fire in
            WakeTicket(owner: plan.id, date: fire, override: plan.exception?.date == fire ? plan.exception?.options : nil)
        }
        if !schedule.weekly.isEmpty { result.append(WakeTicket(owner: plan.id, days: schedule.weekly)) }
        return result
    }

    @discardableResult
    func save(_ plan: WakePlan, delete: Bool = false) async -> Bool {
        guard !busy else { error = String(localized: "Bitte erneut versuchen."); return false }
        busy = true
        defer { busy = false }
        error = nil
        do {
            guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
            let requested = delete ? [] : tickets(plan, after: clock())
            if plan.enabled && !delete {
                guard !requested.isEmpty else { throw WakeScheduleError.expired }
                guard try await system.requestAccess() else { throw WakeScheduleError.permission }
            }
            try await replace(plan, with: requested, delete: delete)
            await reconcile()
            return true
        } catch {
            self.error = error.localizedDescription
            if !unreadable { await reconcile() }
            return false
        }
    }

    /// The new alarm must appear in the system schedule before we give up the old one.
    private func confirm(_ ticket: WakeTicket, plan: WakePlan, repairing: Bool = false) async throws {
        if let date = ticket.date, date <= clock() { throw WakeScheduleError.expired }
        try await system.schedule(ticket, plan: plan)
        do {
            let expected = try ticket.schedule(for: plan)
            // Read-back can lag the scheduling acknowledgement. Retry only the read,
            // never submit the same replacement a second time.
            for attempt in 0...2 {
                do {
                    if try system.registrations()[ticket.id]?.confirms(expected) == true { return }
                } catch {
                    if attempt == 2 { throw error }
                }
                if attempt < 2 { try await Task.sleep(for: .milliseconds(150)) }
            }
            throw WakeScheduleError.unconfirmed
        } catch {
            // A repair uses a previously persisted identifier. Keeping an acknowledged
            // registration is safer than deleting the only alarm after a read failure.
            if !repairing { try? system.cancel(ticket.id) }
            throw error
        }
    }

    private func replace(_ plan: WakePlan, with requested: [WakeTicket], delete: Bool = false,
                         keeping retained: [WakeTicket] = []) async throws {
        let retainedIDs = Set(retained.map(\.id))
        var added: [WakeTicket] = []
        var removed: [WakeTicket] = []
        do {
            for ticket in requested {
                try await confirm(ticket, plan: plan)
                added.append(ticket)
            }
            // Read state after the awaits, since a stop intent can add a follow-up in the meantime.
            var copy = state
            if delete {
                copy.plans.removeAll { $0.id == plan.id }
            } else if let index = copy.plans.firstIndex(where: { $0.id == plan.id }) {
                copy.plans[index] = plan
            } else {
                copy.plans.append(plan)
            }
            let old = copy.tickets.filter {
                $0.owner == plan.id && !retainedIDs.contains($0.id) && (!$0.followUp || delete || !plan.enabled)
            }
            if !old.isEmpty {
                let live = try system.registrations()
                for ticket in old where live[ticket.id] != nil {
                    try system.cancel(ticket.id)
                    removed.append(ticket)
                }
            }
            copy.tickets.removeAll { ticket in old.contains { $0.id == ticket.id } }
            copy.tickets += added
            if copy != state { try persist(copy) }
        } catch {
            for ticket in added { try? system.cancel(ticket.id) }
            if let previous = plans.first(where: { $0.id == plan.id }) {
                for ticket in removed where ticket.cancellationRequested != true {
                    try? await confirm(ticket, plan: previous)
                }
            }
            throw error
        }
    }

    func delete(_ id: UUID, undo: UndoCenter) async -> Bool {
        guard let original = plans.first(where: { $0.id == id }), await save(original, delete: true) else { return false }
        undo.showDeletion(original.title) { [self] in
            Task {
                guard !self.plans.contains(where: { $0.id == id }) else { return }
                var restored = original
                if restored.weekdays.isEmpty && restored.next(after: self.clock()) == nil { restored.enabled = false }
                if !(await self.save(restored)), self.error == nil {
                    self.error = String(localized: "Bitte erneut versuchen.")
                }
            }
        }
        return true
    }

    /// Observe external changes while the scene stays active. The stream can report
    /// our own writes too, so validate the current system snapshot before a repair.
    func observeSchedule() async {
        guard !UITestMode.isActive, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        await restoreSeries()
        for await _ in AlarmManager.shared.alarmUpdates {
            if Task.isCancelled { return }
            if warning == nil && !recoveryFailed { await restoreSeries() }
        }
    }

    /// Never prompt for access on launch. A failed read is not an empty schedule.
    func restoreSeries() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        if unreadable { readPlans() }
        guard !unreadable else { return }
        let deferred = awaitingUnlock
        awaitingUnlock.removeAll()
        for id in deferred { await begin(id) }
        if let run = active, needsRecovery(run.id) {
            await protect(run.id, until: recoveryTime)
        }
        await reconcile()
    }

    private func reconcile() async {
        defer { if warning == .unconfirmed { retryScheduleCheck() } }
        let now = clock()
        // The schedule can change at midnight while an already firing exception
        // is still waiting for its stop intent. Retain its lookup across that boundary.
        let today = Calendar.current.startOfDay(for: now)
        let retainFrom = min(today, now.addingTimeInterval(-3600))
        let due = plans.filter { plan in
            plan.enabled && (plan.next(after: now) != nil || state.tickets.contains {
                $0.owner == plan.id && $0.followUp && ($0.date ?? .distantPast) > now
            })
        }
        lastVerified = nil
        let needsCleanup = state.tickets.contains { $0.followUp && $0.cancellationRequested == true }
        guard !due.isEmpty || needsCleanup else { warning = nil; return }
        guard system.authorized else { warning = .permission; return }
        let live: [UUID: WakeRegistration]
        do { live = try system.registrations() }
        catch { warning = .unconfirmed; return }
        if needsCleanup {
            // A crash or failed cleanup can leave an acknowledged cancellation on disk.
            // A still-live ticket remains visible until the user retries or it fires.
            var cleaned = state
            cleaned.tickets.removeAll { $0.followUp && $0.cancellationRequested == true && live[$0.id] == nil }
            if cleaned != state { persistOrKeepInMemory(cleaned) }
        }
        var failed = false
        for original in due {
            var plan = original
            if let special = plan.exception, special.date < today { plan.exception = nil }
            plan.skippedDays?.removeAll { $0 < today }
            if plan.skippedDays?.isEmpty == true { plan.skippedDays = nil }
            let owned = state.tickets.filter { $0.owner == plan.id }
            // A firing alarm can disappear from AlarmKit before its intent arrives.
            // The retained lookup is never used to reschedule an expired occurrence.
            var keep = owned.filter { ticket in
                !ticket.followUp && (live[ticket.id]?.state == .alerting ||
                    ticket.date.map { $0 >= retainFrom && $0 <= now } == true)
            }
            var missing: [WakeTicket] = []
            var planFailed = false
            for ticket in tickets(plan, after: now) {
                guard let existing = owned.first(where: { $0.matches(ticket) }) else {
                    missing.append(ticket)
                    continue
                }
                if existing.requiresUpdate(plan: plan, after: now, current: live[existing.id]) {
                    missing.append(ticket)
                    continue
                }
                keep.append(existing)
                do { try await ensureRegistered(existing, for: plan, live: live) }
                catch {
                    planFailed = true
                    failed = true
                }
            }
            // Snooze and verification are single occurrences, independent of the weekly rule.
            for ticket in owned where ticket.followUp && ticket.cancellationRequested != true && (ticket.date ?? .distantPast) > now {
                do { try await ensureRegistered(ticket, for: plan, live: live) }
                catch { failed = true }
            }
            // Do not tear down a working bridge if any part of its replacement failed.
            if planFailed { continue }
            if plan != original || !missing.isEmpty || owned.contains(where: { !$0.followUp && !keep.contains($0) }) {
                do { try await replace(plan, with: missing, keeping: keep) }
                catch { failed = true }
            }
        }
        warning = failed ? .unconfirmed : nil
        if !failed { lastVerified = clock() }
    }

    /// A failed read can be the last event until an alarm is due. Re-read the
    /// current plans and system state, never replay a stale scheduling request.
    private func retryScheduleCheck() {
        guard !retryingSchedule else { return }
        retryingSchedule = true
        Task { [weak self] in
            defer { self?.retryingSchedule = false }
            for delay in Self.retryDelays {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, self.warning == .unconfirmed, !self.unreadable else { return }
                await self.restoreSeries()
                if self.warning != .unconfirmed { return }
            }
        }
    }

    private func ensureRegistered(_ ticket: WakeTicket, for plan: WakePlan, live: [UUID: WakeRegistration]) async throws {
        let expected = try ticket.schedule(for: plan)
        if let entry = live[ticket.id], entry.state == .alerting || entry.confirms(expected) { return }
        // Reuse the identifier. A delayed or duplicated update must never add a second alarm.
        try await confirm(ticket, plan: plan, repairing: true)
    }

    /// Stopping the system sound only transfers control. Persist the in-progress
    /// challenge before requesting foreground presentation, including on a cold launch.
    func begin(_ id: UUID) async {
        if unreadable { readPlans() }
        if unreadable {
            // The first unlock after a reboot can be later than a background intent.
            if !awaitingUnlock.contains(id) { awaitingUnlock.append(id) }
            return
        }
        let now = clock()
        let deadline = now.addingTimeInterval(WakeSignal.quietDuration)
        var snapshot = state
        var pending = snapshot.pending ?? []
        if let index = pending.firstIndex(where: { $0.recoveryID == id }) {
            // A schedule update can precede this intent. Retire a repair made
            // under the same ID before starting the next quiet interval.
            if (try? system.registrations()[id]?.state) == .scheduled {
                try? system.cancel(id)
            }
            pending[index].recoveryID = nil
            pending[index].quietUntil = deadline
            if index == 0 { ringer.silenceBriefly() }
        } else {
            guard !pending.contains(where: { $0.sourceID == id }),
                  let ticket = snapshot.tickets.first(where: { $0.id == id }),
                  var plan = plans.first(where: { $0.id == ticket.owner && $0.enabled }) else { return }
            if let options = ticket.override { plan.options = options }
            // Transfer a consumed single occurrence to the pending run exactly once.
            // A delayed second callback cannot reopen it after explicit confirmation.
            if ticket.followUp || ticket.date.map({ $0 <= now }) == true {
                snapshot.tickets.removeAll { $0.id == id }
            }
            let start = ticket.startOfAlert(for: plan, at: now)
            pending.append(WakeRun(plan: plan, sourceID: id, beganAt: start, quietUntil: deadline))
            sleepSession?.stop()
        }
        snapshot.pending = pending
        persistOrKeepInMemory(snapshot)
        if let active { await protect(active.id, until: deadline) }
        await restoreSeries()
    }

    private func persistOrKeepInMemory(_ snapshot: State) {
        do { try persist(snapshot) }
        catch {
            // Even a full disk must not prevent presenting or ending an alarm in memory.
            state = snapshot
            self.error = error.localizedDescription
        }
    }

    /// Locking the phone can suspend the app while its player is deliberately quiet.
    /// Keep a system fallback until playback is working in the foreground again.
    func setBackgrounded(_ value: Bool) async {
        backgrounded = value
        guard let run = active else { return }
        if needsRecovery(run.id) {
            await protect(run.id, until: recoveryTime)
        } else {
            cancelRecovery()
        }
    }

    private func needsRecovery(_ id: UUID) -> Bool {
        active?.id == id && (backgrounded || audibleRun != id)
    }

    private var recoveryTime: Date {
        let now = clock()
        if ringer.quiet { return now.addingTimeInterval(max(1, ringer.remaining)) }
        let deadline = now.addingTimeInterval(WakeSignal.quietDuration)
        if let quietUntil = active?.quietUntil, quietUntil > now {
            return min(deadline, max(quietUntil, now.addingTimeInterval(1)))
        }
        return deadline
    }

    func playbackChanged(_ status: WakeRinger.Status, runID: UUID) {
        guard active?.id == runID else { return }
        if status == .ready {
            audibleRun = runID
        } else {
            audibleRun = nil
        }
        if needsRecovery(runID) {
            let deadline = recoveryTime
            Task { await protect(runID, until: deadline) }
        } else {
            cancelRecovery()
        }
    }

    /// Keep a single system alert while waiting for unlock or for the audio session.
    /// This is independent of the user's snooze count and optional wake check.
    private func protect(_ runID: UUID, until date: Date) async {
        guard let run = active, needsRecovery(runID) else { return }
        var ticket = WakeTicket(owner: run.plan.id, date: date, recovery: true)
        if let id = run.recoveryID {
            // An ID is persisted before scheduling so the intent can find us on a
            // cold start. A terminated process may never have installed it.
            guard installingRecoveryID != id else { return }
            do {
                if let entry = try system.registrations()[id], entry.protects(from: clock(), until: date) {
                    recoveryFailed = false
                    return
                }
            } catch {
                // A failed read is not proof of absence. Do not risk a second alert.
                retryProtection(runID, reservation: id, until: date)
                return
            }
            ticket.id = id
        } else {
            var snapshot = state
            snapshot.pending?[0].recoveryID = ticket.id
            persistOrKeepInMemory(snapshot)
        }
        installingRecoveryID = ticket.id
        defer { if installingRecoveryID == ticket.id { installingRecoveryID = nil } }
        do {
            try await confirm(ticket, plan: run.plan, repairing: true)
            // Playback or confirmation may have won the race with AlarmKit.
            guard needsRecovery(runID), active?.recoveryID == ticket.id else {
                try? system.cancel(ticket.id)
                return
            }
            recoveryFailed = false
        } catch {
            guard active?.recoveryID == ticket.id else {
                try? system.cancel(ticket.id)
                return
            }
            // Retain the mapping even if the acknowledgement could not be read.
            // The next check reuses the same ID, and finishing can still cancel it.
            retryProtection(runID, reservation: ticket.id, until: date)
        }
    }

    /// A transient scheduling failure need not be followed by a volume or scene change.
    /// Retry the existing reservation while the app can run, without extending the quiet interval.
    private func retryProtection(_ runID: UUID, reservation id: UUID, until date: Date) {
        recoveryFailed = true
        guard retryingRecoveryID != id else { return }
        retryingRecoveryID = id
        Task { [weak self] in
            defer { if self?.retryingRecoveryID == id { self?.retryingRecoveryID = nil } }
            for delay in Self.retryDelays {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, self.recoveryFailed, self.active?.recoveryID == id,
                      self.needsRecovery(runID) else { return }
                let earliest = self.clock().addingTimeInterval(1)
                await self.protect(runID, until: max(date, earliest))
                if !self.recoveryFailed { return }
            }
        }
    }

    private func cancelRegistration(_ id: UUID) throws {
        do { try system.cancel(id) }
        catch {
            // A just-fired alarm may already have left AlarmKit.
            if try system.registrations()[id] != nil { throw error }
        }
    }

    private func cancelRecovery() {
        recoveryFailed = false
        guard let id = active?.recoveryID else { return }
        do {
            try cancelRegistration(id)
            var snapshot = state
            snapshot.pending?[0].recoveryID = nil
            persistOrKeepInMemory(snapshot)
        } catch {
            recoveryFailed = true
            self.error = error.localizedDescription
        }
    }

    func finish(_ run: WakeRun, snooze: Bool = false, emergency: Bool = false) async -> Bool {
        guard !run.preview else { return true }
        guard active?.id == run.id else { return false }
        let options = run.plan.options
        var follow = snooze ? options : options.verification
        if snooze {
            guard options.limit > 0 else { return false }
            follow?.limit -= 1
        }
        var added: WakeTicket?
        do {
            if let follow, !emergency {
                let minutes = snooze ? options.snooze : options.delay
                let ticket = WakeTicket(owner: run.plan.id, date: clock().addingTimeInterval(Double(minutes * 60)),
                                        override: follow, followUp: true, snoozed: snooze)
                try await confirm(ticket, plan: run.plan)
                added = ticket
            }
            guard active?.id == run.id else {
                if let added { try? system.cancel(added.id) }
                return false
            }
            cancelRecovery()
            if recoveryFailed && !emergency { throw WakeScheduleError.unconfirmed }
            var copy = state
            if let added { copy.tickets.append(added) }
            copy.pending?.removeFirst()
            if copy.pending?.isEmpty == true { copy.pending = nil }
            if emergency { persistOrKeepInMemory(copy) } else { try persist(copy) }
            ringer.stop()
            audibleRun = nil
            recoveryFailed = false
            if let next = active {
                await protect(next.id, until: clock().addingTimeInterval(WakeSignal.quietDuration))
            }
            return true
        } catch {
            if let added { try? system.cancel(added.id) }
            self.error = error.localizedDescription
            return false
        }
    }

    /// A failed restore must leave both the file and every live registration untouched.
    func restorePlans(_ restored: [WakePlan]) throws {
        let previousTickets = state.tickets
        do {
            guard !busy, active == nil else { throw WakeScheduleError.unconfirmed }
            try persist(State(plans: restored))
        } catch {
            self.error = error.localizedDescription
            throw error
        }

        ringer.stop()
        audibleRun = nil
        recoveryFailed = false
        for ticket in previousTickets { try? system.cancel(ticket.id) }
        error = nil
        lastVerified = nil
        Task { [weak self] in await self?.restoreSeries() }
    }
}
