import XCTest

extension XCUIElement {
    /// Checks `exists` immediately before falling back to short-interval polling and finally XCTest's native
    /// `waitForExistence(timeout:)` for the exact remaining timeout budget.
    @MainActor
    func fastWaitForExistence(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        if exists { return true }
        guard timeout > 0 else { return false }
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
        let deadline = Date().addingTimeInterval(timeout)
        if !exists { return true }
        guard timeout > 0 else { return false }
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
