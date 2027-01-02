import Foundation
import Synchronization

/// One budget per credential manager. REST and GraphQL have distinct primary quotas.
/// Secondary throttling can affect both, including an explicit pull.
final class RequestBudget: Sendable {
    struct Window {
        let reset: Date
        let remaining: Int
    }

    private struct State {
        var session = 0
        var windows: [Bool: Window] = [:]
        var retryAt = Date.distantPast
    }

    private let state = Mutex(State())

    func reset(session: Int) {
        state.withLock { $0 = State(session: session) }
    }

    func blocked(graphQL: Bool, now: Date) -> Bool {
        state.withLock { state in
            if now < state.retryAt { return true }
            guard let window = state.windows[graphQL] else { return false }
            return now < window.reset && window.remaining == 0
        }
    }

    var graphQLWindow: Window? { state.withLock { $0.windows[true] } }

    /// Leave room for an explicit refresh of the same scope. Even an empty list
    /// reads the viewer projects and assigned issues in two separate queries.
    func deferBackgroundRead(now: Date, lastCost: Int) -> Bool {
        guard let window = graphQLWindow, now < window.reset else { return false }
        return window.remaining / 2 < max(2, lastCost)
    }

    func recordSecondaryLimit(session: Int, now: Date) {
        state.withLock { state in
            guard state.session == session, state.retryAt <= now else { return }
            if let window = state.windows[true], window.remaining == 0, window.reset > now { return }
            state.retryAt = now.addingTimeInterval(60)
        }
    }

    func record(_ response: HTTPURLResponse, graphQL: Bool, session: Int, now: Date) {
        func header(_ key: String) -> String? { response.value(forHTTPHeaderField: key) }
        let remaining = header("X-RateLimit-Remaining").flatMap(Int.init)
        let reset = header("X-RateLimit-Reset").flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:))
        let delay = header("Retry-After").flatMap(TimeInterval.init)
        state.withLock { state in
            guard state.session == session else { return }
            if let remaining, remaining >= 0, let reset, reset > now {
                let previous = state.windows[graphQL]
                if previous.map({ reset > $0.reset || (reset == $0.reset && remaining <= $0.remaining) }) ?? true {
                    state.windows[graphQL] = Window(reset: reset, remaining: remaining)
                }
            }
            if let delay, delay.isFinite, delay >= 0 {
                state.retryAt = max(state.retryAt, now.addingTimeInterval(delay))
            } else if (response.statusCode == 429 || remaining == 0) && !(remaining == 0 && (reset ?? .distantPast) > now) {
                state.retryAt = max(state.retryAt, now.addingTimeInterval(60))
            }
        }
    }
}
