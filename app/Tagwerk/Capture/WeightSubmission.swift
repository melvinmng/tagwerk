import Foundation
import TagwerkCore

enum WeightWriteResult: Equatable {
    case saved, conflict, failed

    static func matches(id: UUID, original: WeightValue?, local: WeightValue?, persisted: WeightValue?) -> Bool {
        (original == nil || original?.id == id) && local == original && persisted == original
    }
}

/// One identity per presentation, including retries. Keep the gate closed through dismissal.
struct WeightSubmission {
    let newID = UUID()
    private(set) var busy = false
    private(set) var attempted = false

    mutating func begin() -> Bool {
        guard !busy else { return false }
        busy = true
        attempted = true
        return true
    }

    mutating func retryAfterFailure() {
        busy = false
    }
}
