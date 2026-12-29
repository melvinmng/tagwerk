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

    private var settings = FocusShieldState()
    var isEnabled: Bool { settings.isEnabled }
    var isConfigured: Bool { settings.isConfigured }
    var exceptions: Set<ApplicationToken> { settings.exceptions }
    var plan: FocusShieldPlan? { settings.plan }
    private(set) var hasVerifiedAccess = false
    private(set) var isRequesting = false
    private(set) var isScheduling = false
    private(set) var problem: Problem?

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
            if let state = try store?.read() { settings = state }
        } catch {
            reset(.storage)
        }
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        request?.cancel()
        isRequesting = false
        problem = nil
        if hasVerifiedAccess, !approved() {
            reset(.access)
            return
        }
        settings.setEnabled(enabled)
        guard save(nil) else { return }
        if enabled { sync(timer) } else { schedule(nil) }
    }

    func clearSelection() { reset(nil) }

    var selection: FamilyActivitySelection {
        var selection = FamilyActivitySelection(includeEntireCategory: false)
        selection.applicationTokens = exceptions
        return selection
    }

    static func accepts(apps: Int, categories: Int, websites: Int) -> Bool {
        categories == 0 && websites == 0 && (1...FocusShieldState.maximumExceptions).contains(apps)
    }

    func select(_ selection: FamilyActivitySelection) {
        guard isEnabled, hasVerifiedAccess else { return }
        guard approved() else { reset(.access); return }
        guard Self.accepts(apps: selection.applicationTokens.count, categories: selection.categoryTokens.count,
                           websites: selection.webDomainTokens.count) else {
            problem = .selection
            return
        }
        settings.select(selection.applicationTokens)
        problem = nil
        sync(timer)
    }

    /// Only the separate confirmation dialog may opt into an empty exception set.
    func confirmWithoutExceptions() {
        guard isEnabled, hasVerifiedAccess, !isConfigured else { return }
        guard approved() else { reset(.access); return }
        settings.confirmWithoutExceptions()
        problem = nil
        sync(timer)
    }

    /// Always called before the timer awaits Live Activity or notification updates.
    func sync(_ state: FocusTimerState?, verifySchedules: Bool = false) {
        timer = state
        let first = !restored
        restored = true
        if hasVerifiedAccess, !approved() { reset(.access); return }
        guard isEnabled, isConfigured else {
            if first, let store {
                if plan != nil {
                    guard save(nil) else { return }
                } else {
                    store.apply(nil)
                }
                schedule(nil)
            }
            return
        }
        let date = now()
        let work = FocusShieldPolicy.workIntervals(for: state, at: date)
        let unchanged = plan?.work.filter { $0.end > date } == work
        if work.isEmpty || !unchanged || !hasVerifiedAccess {
            // Invalidate the previous revision before stopping its monitors. iOS
            // may deliver intervalDidEnd as part of stopMonitoring.
            guard save(nil) else { return }
        }
        if !hasVerifiedAccess {
            if !isRequesting { requestAccess() }
            return
        }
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
        if hasVerifiedAccess, !approved() { reset(.access) }
    }

    /// Intents can finish as soon as the timer returns. Let their registrations
    /// finish too, without delaying the immediate release on pause or stop.
    func settle() async {
        await request?.value
        await registration?.value
    }

    /// Unconfigured installations enter here only through the setup button.
    /// On relaunch iOS requires the same call to revalidate an existing grant.
    func requestAccess() {
        guard isEnabled, !isRequesting, !hasVerifiedAccess else { return }
        guard store != nil else { reset(.unavailable); return }
        isRequesting = true
        problem = nil
        request = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            do {
                try await authorize()
                guard !Task.isCancelled else { return }
                guard approved() else { reset(.access); return }
                isRequesting = false
                hasVerifiedAccess = true
                guard isConfigured, refreshTokens() else { return }
                // Re-register on a cold launch, even if a persisted plan matches.
                restored = false
                sync(timer)
            } catch {
                if !Task.isCancelled { reset(.access) }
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
                guard let proposed, isEnabled, isConfigured, hasVerifiedAccess else { return }
                guard approved() else { reset(.access); return }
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
            try settings.refresh(using: FocusShieldStore.refresh)
            return true
        } catch {
            reset(.expired)
            return false
        }
    }

    private func refreshExceptions() {
        guard !exceptions.isEmpty else { return }
        if hasVerifiedAccess, !approved() { reset(.access); return }
        guard refreshTokens() else { return }
        _ = save(isEnabled && hasVerifiedAccess ? plan : nil)
    }

    private func save(_ newPlan: FocusShieldPlan?) -> Bool {
        do {
            settings.plan = newPlan
            try store?.replace(with: settings, now: now)
            return true
        } catch {
            reset(.storage)
            return false
        }
    }

    private func reset(_ reason: Problem?) {
        request?.cancel()
        isRequesting = false
        hasVerifiedAccess = false
        settings = FocusShieldState(isEnabled: false)
        problem = reason
        do { try store?.replace(with: settings, now: now) }
        catch {
            try? store?.replace(with: nil, now: now)
            problem = .storage
        }
        schedule(nil)
    }
}
