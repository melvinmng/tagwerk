import Foundation
import Observation

/// File operations share a lock. Its owner determines which row offers progress and cancellation.
@Observable @MainActor
final class BookFileWork {
    enum Operation: Equatable {
        case scan
        case download(String)
    }

    private(set) var operation: Operation?
    @ObservationIgnored private var task: Task<Void, Never>?

    @discardableResult
    func start(_ operation: Operation, perform: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard self.operation == nil else { return nil }
        self.operation = operation
        task = Task {
            defer {
                self.operation = nil
                task = nil
            }
            if !Task.isCancelled { await perform() }
        }
        return task
    }

    func cancel() { task?.cancel() }
}
