import BackgroundTasks
import Foundation
import os
import Synchronization

/// The background app refresh (Phase 2 §8, §12.8): loads tasks (GitHub over the network or from the cache)
/// and reschedules the notifications. It receives only loading and scheduling steps, never an AI feature (§8.4).
@MainActor
final class BackgroundRefresh {
    /// Fixed identifier, independent of the locally configured bundle ID; listed in `project.yml`.
    nonisolated static let identifier = "tagwerk.refresh"
    /// Earliest start of the next run after this one or after moving to the background.
    nonisolated static let interval: TimeInterval = 2 * 60 * 60

    /// Registers sources that need it (GitHub when signed in); `true` when that already loaded all sources.
    private let prepare: () async -> Bool
    private let reload: () async -> Void
    private let reschedule: () async -> Void
    /// Rewrites the widget snapshot after loading (phase 4); keeps the plan part when sources did not load in time.
    private let writeSnapshot: () -> Void
    private let submit: (Date) async throws -> Void
    /// When the notification plan wants to run again because more is wanted than the budget holds; `nil` when it is complete.
    private let nextRefill: () -> Date?
    private let now: () -> Date
    /// iOS grants about 30 s; loading gets part of it, scheduling uses whatever has arrived by then.
    private let loadBudget: Duration
    private let log = Logger(subsystem: "local.tagwerk", category: "background")

    init(prepare: @escaping () async -> Bool, reload: @escaping () async -> Void, reschedule: @escaping () async -> Void,
         writeSnapshot: @escaping () -> Void = {},
         submit: @escaping (Date) async throws -> Void = BackgroundRefresh.submitToSystem, now: @escaping () -> Date = Date.init,
         loadBudget: Duration = .seconds(20), nextRefill: @escaping () -> Date? = { nil }) {
        self.nextRefill = nextRefill
        self.prepare = prepare
        self.reload = reload
        self.reschedule = reschedule
        self.writeSnapshot = writeSnapshot
        self.submit = submit
        self.now = now
        self.loadBudget = loadBudget
    }

    /// One run. The next request is submitted first, so a run that iOS ends early keeps the chain going.
    func run() async {
        await submitNext()
        let prepare = self.prepare
        let reload = self.reload
        await Self.waitAtMost(loadBudget) {
            if await !prepare() { await reload() }
        }
        guard !Task.isCancelled else { return }
        await reschedule()
        // The plan may have found more notifications than fit the budget: ask for a run before the planned ones are used up.
        if let refill = nextRefill(), refill < now().addingTimeInterval(Self.interval) { await submitNext() }
        writeSnapshot()
    }

    /// Asks iOS for the next run: after `interval`, or earlier when the notification plan needs a refill. Failures
    /// (e.g. in the simulator) are only logged.
    func submitNext() async {
        var earliest = now().addingTimeInterval(Self.interval)
        if let refill = nextRefill() { earliest = min(earliest, refill) }
        do {
            try await submit(earliest)
        } catch {
            log.notice("Submitting the background refresh failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    nonisolated static func submitToSystem(_ earliest: Date) async throws {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = earliest
        try await BGTaskScheduler.shared.submitTaskRequest(request)
    }

    /// Runs `work` and returns when it finished or `budget` passed, whichever comes first.
    private static func waitAtMost(_ budget: Duration, _ work: @escaping @MainActor () async -> Void) async {
        let state = Mutex(WaitState())
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let cancelledBeforeStart = state.withLock { s -> Bool in
                    if s.cancelled { return true }
                    s.continuation = continuation
                    return false
                }
                if cancelledBeforeStart {
                    continuation.resume()
                    return
                }
                let workTask = Task { @MainActor in
                    await work()
                    let (cont, sleep) = state.withLock { s -> (CheckedContinuation<Void, Never>?, Task<Void, Never>?) in
                        let c = s.continuation
                        s.continuation = nil
                        let st = s.sleepTask
                        s.sleepTask = nil
                        return (c, st)
                    }
                    sleep?.cancel()
                    cont?.resume()
                }
                let sleepTask = Task { @MainActor in
                    try? await Task.sleep(for: budget)
                    let (cont, wt) = state.withLock { s -> (CheckedContinuation<Void, Never>?, Task<Void, Never>?) in
                        let c = s.continuation
                        s.continuation = nil
                        let w = s.workTask
                        s.workTask = nil
                        return (c, w)
                    }
                    wt?.cancel()
                    cont?.resume()
                }
                let cancelNow = state.withLock { s -> Bool in
                    if s.cancelled || s.continuation == nil { return true }
                    s.workTask = workTask
                    s.sleepTask = sleepTask
                    return false
                }
                if cancelNow {
                    workTask.cancel()
                    sleepTask.cancel()
                }
            }
        } onCancel: {
            let (cont, wt, st) = state.withLock { s -> (CheckedContinuation<Void, Never>?, Task<Void, Never>?, Task<Void, Never>?) in
                s.cancelled = true
                let c = s.continuation
                s.continuation = nil
                let w = s.workTask
                s.workTask = nil
                let st = s.sleepTask
                s.sleepTask = nil
                return (c, w, st)
            }
            wt?.cancel()
            st?.cancel()
            cont?.resume()
        }
    }
}

private struct WaitState: Sendable {
    var continuation: CheckedContinuation<Void, Never>?
    var workTask: Task<Void, Never>?
    var sleepTask: Task<Void, Never>?
    var cancelled = false
}
