import Observation

/// Only the current transfer may publish a photo or an error.
@MainActor @Observable
final class MealPhotoSelection<Photo> {
    enum State {
        case empty, loading, failed
        case ready(Photo)
    }

    private(set) var state: State = .empty
    @ObservationIgnored private var transfer: Task<Void, Never>?

    deinit { transfer?.cancel() }

    var photo: Photo? {
        guard case let .ready(photo) = state else { return nil }
        return photo
    }

    func canEstimate(hasText: Bool) -> Bool {
        switch state {
        case .empty: hasText
        case .ready: true
        case .loading, .failed: false
        }
    }

    @discardableResult
    func load(_ prepare: @escaping @MainActor () async throws -> Photo?) -> Task<Void, Never> {
        transfer?.cancel()
        state = .loading
        let task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let result = try? await prepare()
            // A provider can still return data after cancellation.
            guard !Task.isCancelled else { return }
            self?.state = result.map(State.ready) ?? .failed
            self?.transfer = nil
        }
        transfer = task
        return task
    }

    func remove() {
        transfer?.cancel()
        transfer = nil
        state = .empty
    }
}
