import XCTest

extension XCUIElement {
    /// Checks `exists` immediately before falling back to short-interval polling and finally XCTest's native
    /// `waitForExistence(timeout:)` for the exact remaining timeout budget.
    ///
    /// XCTest's `waitForExistence(timeout:)` relies on `XCTNSPredicateExpectation`, which unconditionally waits
    /// ~1.0 s before its first evaluation. In CI logs, 97.8% of UI test existence waits succeeded on that first
    /// check, wasting ~1.04 s per call (~21–24 min per shard). Checking immediately preserves the exact timeout
    /// budget and failure semantics while avoiding the initial idle delay.
    @MainActor
    func fastWaitForExistence(timeout: TimeInterval) -> Bool {
        if exists { return true }
        guard timeout > 0 else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        for _ in 0..<2 {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return exists }
            RunLoop.current.run(until: Date().addingTimeInterval(min(0.2, remaining)))
            if exists { return true }
        }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { return exists }
        return waitForExistence(timeout: remaining)
    }

    /// Checks `!exists` immediately before falling back to short-interval polling and finally XCTest's native
    /// `waitForNonExistence(timeout:)` for the exact remaining timeout budget.
    @MainActor
    func fastWaitForNonExistence(timeout: TimeInterval) -> Bool {
        if !exists { return true }
        guard timeout > 0 else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        for _ in 0..<2 {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { return !exists }
            RunLoop.current.run(until: Date().addingTimeInterval(min(0.2, remaining)))
            if !exists { return true }
        }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0 else { return !exists }
        return waitForNonExistence(timeout: remaining)
    }
}
