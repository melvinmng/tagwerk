import Foundation
import SwiftData

/// One derived value for one model and context. A restore may save the context
/// directly, before the owning store advances its revision.
@MainActor
final class RevisionCache<Key: Equatable, Value> {
    private let context: ModelContext
    private var cached: (key: Key, value: Value)?
    nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    init(context: ModelContext) {
        self.context = context
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: context, queue: nil) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.invalidate() }
            } else {
                Task { @MainActor in self?.invalidate() }
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    func invalidate() { cached = nil }

    func value(for key: Key, cacheable: Bool = true, build: () -> Value) -> Value {
        guard cacheable, !context.hasChanges else {
            invalidate()
            return build()
        }
        if let cached, cached.key == key { return cached.value }
        let value = build()
        cached = (key, value)
        return value
    }
}
