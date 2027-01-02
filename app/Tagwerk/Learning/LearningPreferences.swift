import Foundation
import TagwerkCore

/// Device preferences seed new card records. Every stored card carries its own immutable
/// scheduling parameters, including when a second device uses different defaults.
struct LearningPreferences {
    static let schedulerKey = "learning.newCards.scheduler"
    static let retentionKey = "learning.newCards.retention"
    static let siblingKey = "learning.practice.spaceSiblings"
    let scheduler: RecallLearning.Scheduler
    let retention: Int
    let spaceSiblings: Bool

    init(defaults: UserDefaults = .standard) {
        scheduler = defaults.string(forKey: Self.schedulerKey).flatMap(RecallLearning.Scheduler.init(rawValue:)) ?? .fsrs6
        let value = defaults.integer(forKey: Self.retentionKey)
        retention = (1...99).contains(value) ? value : 90
        spaceSiblings = defaults.object(forKey: Self.siblingKey) as? Bool ?? true
    }

    var newCard: RecallLearning {
        RecallLearning(scheduler: scheduler, retentionPercent: retention)
    }
}
