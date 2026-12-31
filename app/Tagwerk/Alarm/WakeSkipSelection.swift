import Foundation

struct WakeSkipSelection {
    enum Failure: Equatable {
        case stale
        case save(title: String, fire: Date)
    }

    private(set) var remaining: [UUID: Date]
    private(set) var skippedCount = 0
    private(set) var failure: Failure?

    @MainActor
    static func apply(_ dates: [UUID: Date], plans: () -> [WakePlan], clock: () -> Date = { .now },
                      save: @MainActor (WakePlan) async -> Bool) async -> Self {
        // Check the whole selection at one instant, in the same order as the list.
        let selected = plans().filter { dates[$0.id] != nil }
        let entries = WakeListEntry.ordered(selected, after: clock())
        var result = Self(remaining: [:])
        for entry in entries {
            if let fire = entry.fire, dates[entry.id] == fire {
                result.remaining[entry.id] = fire
            }
        }
        guard result.remaining.count == dates.count else {
            result.failure = .stale
            return result
        }

        // A previous save can suspend and reconcile other plans. Never substitute a later occurrence.
        for entry in entries {
            guard let fire = dates[entry.id],
                  let plan = plans().first(where: { $0.id == entry.id }),
                  let updated = plan.skipping(fire, after: clock()) else {
                result.remaining[entry.id] = nil
                result.failure = .stale
                return result
            }
            guard await save(updated) else {
                result.failure = .save(title: plan.title, fire: fire)
                return result
            }
            result.remaining[entry.id] = nil
            result.skippedCount += 1
        }
        return result
    }
}
