import Foundation

/// Keeps one selected file in memory across attempts. A dismissed attempt can never open a later selection.
struct BackupPasswordImport {
    private(set) var file: Data?
    var password = ""
    private(set) var needsRetry = false
    private var activeAttempt: UUID?

    var isChecking: Bool { activeAttempt != nil }

    mutating func select(_ data: Data) {
        self = BackupPasswordImport()
        file = data
    }

    mutating func cancel() {
        self = BackupPasswordImport()
    }

    mutating func submit() -> (id: UUID, file: Data, password: String)? {
        guard let file, !password.isEmpty, !isChecking else { return nil }
        let id = UUID()
        activeAttempt = id
        needsRetry = false
        defer { password = "" }
        return (id, file, password)
    }

    /// Returns false for a late result after cancellation.
    mutating func finish(_ id: UUID, retry: Bool) -> Bool {
        guard activeAttempt == id else { return false }
        if retry {
            activeAttempt = nil
            password = ""
            needsRetry = true
        } else {
            self = BackupPasswordImport()
        }
        return true
    }
}
