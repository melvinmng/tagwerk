import Foundation

/// Keep every delta for history, but publish at most one new preview per interval.
/// The first visible text and the final handoff never wait for the timer.
@MainActor
final class StreamingAnswer {
    static let interval = Duration.milliseconds(60)
    private let sleep: @MainActor (Duration) async -> Void
    private let publish: @MainActor (String) -> Void
    private var timer: Task<Void, Never>?
    private var pending = false
    private(set) var text = ""

    init(sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         publish: @escaping @MainActor (String) -> Void) {
        self.sleep = sleep
        self.publish = publish
    }

    func append(_ delta: String) {
        guard !delta.isEmpty else { return }
        text.append(delta)
        guard timer == nil else {
            pending = true
            return
        }
        publish(text)
        timer = Task { [weak self, sleep] in
            while !Task.isCancelled {
                await sleep(Self.interval)
                guard !Task.isCancelled, let self else { return }
                guard pending else {
                    timer = nil
                    return
                }
                pending = false
                publish(text)
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        pending = false
    }
}
