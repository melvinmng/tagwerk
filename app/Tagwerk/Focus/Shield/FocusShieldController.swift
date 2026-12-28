import Combine
import FamilyControls
import Foundation
import ManagedSettings
import Observation
import TagwerkCore

/// The app owns the preference and authorizes only the person using this device.
/// Settings and timer events always converge on the latest timer state.
@MainActor
@Observable
final class FocusShieldController {
    enum Problem: Equatable {
        case access, unavailable, storage, schedule, selection, expired
    }

    private(set) var isEnabled = false
    private(set) var isRequesting = false
    private(set) var isScheduling = false
    private(set) var problem: Problem?
    private(set) var exceptions: Set<ApplicationToken> = []
    private(set) var plan: FocusShieldPlan?

    @ObservationIgnored private let store: FocusShieldStore?
    @ObservationIgnored private let approved: () -> Bool
    @ObservationIgnored private let authorize: () async throws -> Void
    @ObservationIgnored private let register: (FocusShieldPlan?) async throws -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var timer: FocusTimerState?
    @ObservationIgnored private var registration: Task<Void, Never>?
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var observations: Set<AnyCancellable> = []
    @ObservationIgnored private var tokenExpiryObservation: NotificationCenter.ObservationToken?
    @ObservationIgnored private var hasVerifiedAccess = false
    @ObservationIgnored private var restored = false

    static func live() -> FocusShieldController {
        let schedules = FocusShieldSchedules()
        let controller = FocusShieldController(store: .live(), approved: {
            switch AuthorizationCenter.shared.authorizationStatus {
            case .approved, .approvedWithDataAccess: true
            default: false
            }
        }, authorize: {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
        }, register: { plan in
            try await schedules.replace(with: plan)
        })
        AuthorizationCenter.shared.$authorizationStatus.dropFirst().sink { [weak controller] _ in
            // The publisher fires before the property changes.
            Task { @MainActor in controller?.checkRevocation() }
        }.store(in: &controller.observations)
        controller.tokenExpiryObservation = NotificationCenter.default.addObserver(
            of: ManagedSettingsStore.self, for: .tokensDidExpire
        ) { [weak controller] _ in
            await controller?.refreshExceptions()
        }
        return controller
    }

    /// Without a store (test host), no authorization or system writes are possible.
    init(store: FocusShieldStore? = nil, approved: @escaping () -> Bool = { false },
         authorize: @escaping () async throws -> Void = {},
         register: @escaping (FocusShieldPlan?) async throws -> Void = { _ in },
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.approved = approved
        self.authorize = authorize
        self.register = register
        self.now = now
        do {
            if let state = try store?.read() {
                isEnabled = true
                exceptions = state.exceptions
                plan = state.plan
            }
        } catch {
            disable(.storage)
        }
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            guard !isEnabled, !isRequesting else { return }
            guard store != nil else { problem = .unavailable; return }
            requestAccess()
        } else {
            disable(nil)
        }
    }

    var selection: FamilyActivitySelection {
        var selection = FamilyActivitySelection(includeEntireCategory: false)
        selection.applicationTokens = exceptions
        return selection
    }

    static func accepts(apps: Int, categories: Int, websites: Int) -> Bool {
        categories == 0 && websites == 0 && apps <= FocusShieldState.maximumExceptions
    }

    func select(_ selection: FamilyActivitySelection) {
        guard isEnabled, hasVerifiedAccess else { return }
        guard Self.accepts(apps: selection.applicationTokens.count, categories: selection.categoryTokens.count,
                           websites: selection.webDomainTokens.count) else {
            problem = .selection
            return
        }
        exceptions = selection.applicationTokens
        problem = nil
        sync(timer)
    }

    /// Always called before the timer awaits Live Activity or notification updates.
    func sync(_ state: FocusTimerState?, verifySchedules: Bool = false) {
        timer = state
        let first = !restored
        restored = true
        guard isEnabled else {
            if first, let store {
                store.apply(nil)
                schedule(nil)
            }
            return
        }
        let date = now()
        let work = FocusShieldPolicy.workIntervals(for: state, at: date)
        let unchanged = plan?.work.filter { $0.end > date } == work
        if work.isEmpty || !unchanged {
            // Invalidate the previous revision before stopping its monitors. iOS
            // may deliver intervalDidEnd as part of stopMonitoring.
            guard save(nil) else { return }
        }
        if !hasVerifiedAccess {
            if !isRequesting { requestAccess() }
            return
        }
        guard approved() else { disable(.access); return }
        guard !work.isEmpty else { schedule(nil); return }
        guard refreshTokens() else { return }
        if let plan, unchanged, !first {
            if verifySchedules {
                // A foreground transition can follow a missed callback. Release
                // immediately during a break and verify the end before reapplying.
                if !plan.isWorking(at: date), !save(plan) { return }
                schedule(plan)
            } else {
                _ = save(plan)
            }
            return
        }
        let proposed = (unchanged ? plan : nil) ?? FocusShieldPlan(work: work)
        if plan != nil, !save(nil) { return }
        schedule(proposed)
    }

    func retry() { sync(timer) }

    func checkRevocation() {
        if hasVerifiedAccess, !approved() { disable(.access) }
    }

    /// Intents can finish as soon as the timer returns. Let their registrations
    /// finish too, without delaying the immediate release on pause or stop.
    func settle() async {
        await request?.value
        await registration?.value
    }

    private func requestAccess() {
        isRequesting = true
        problem = nil
        request = Task { [weak self] in
            guard let self else { return }
            do {
                try await authorize()
                guard !Task.isCancelled else { return }
                guard approved() else { disable(.access); return }
                isRequesting = false
                hasVerifiedAccess = true
                isEnabled = true
                // Re-register on a cold launch, even if a persisted plan matches.
                restored = false
                sync(timer)
            } catch {
                if !Task.isCancelled { disable(.access) }
            }
        }
    }

    private func schedule(_ proposed: FocusShieldPlan?) {
        registration?.cancel()
        isScheduling = proposed != nil
        registration = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                try await register(proposed)
                guard !Task.isCancelled else { return }
                isScheduling = false
                guard let proposed, isEnabled else { return }
                guard approved() else { disable(.access); return }
                if problem == .schedule { problem = nil }
                // A failed or partial registration must never leave a shield
                // with no scheduled way to release it.
                _ = save(proposed.work.contains { $0.end > now() } ? proposed : nil)
            } catch {
                guard !Task.isCancelled else { return }
                isScheduling = false
                if isEnabled, save(nil) { problem = .schedule }
            }
        }
    }

    private func refreshTokens() -> Bool {
        do {
            exceptions = try FocusShieldStore.refresh(exceptions)
            return true
        } catch {
            disable(.expired)
            return false
        }
    }

    private func refreshExceptions() {
        guard isEnabled, hasVerifiedAccess, refreshTokens() else { return }
        _ = save(plan)
    }

    private func save(_ newPlan: FocusShieldPlan?) -> Bool {
        do {
            try store?.replace(with: FocusShieldState(exceptions: exceptions, plan: newPlan), now: now)
            plan = newPlan
            return true
        } catch {
            disable(.storage)
            return false
        }
    }

    private func disable(_ reason: Problem?) {
        request?.cancel()
        isRequesting = false
        isEnabled = false
        hasVerifiedAccess = false
        exceptions = []
        plan = nil
        problem = reason
        do { try store?.replace(with: nil, now: now) }
        catch { problem = .storage }
        schedule(nil)
    }
}
