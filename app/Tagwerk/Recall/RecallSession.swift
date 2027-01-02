import Foundation
import TagwerkCore

/// Only identifiers survive between cards. Re-read the visible, due cards before every display.
struct RecallSession {
    let deadline: ContinuousClock.Instant
    private(set) var reviewed = Set<UUID>()

    init(start: ContinuousClock.Instant = .now) {
        deadline = start.advanced(by: .seconds(120))
    }

    func remaining(at now: ContinuousClock.Instant = .now) -> Int {
        let duration = now.duration(to: deadline).components
        return max(0, Int(duration.seconds) + (duration.attoseconds > 0 ? 1 : 0))
    }

    func next(in library: RecallLibrary, on day: PlanDay, deckID: UUID?) -> RecallCard? {
        library.dueCards(on: day, deckID: deckID).first { !reviewed.contains($0.id) }
    }

    mutating func record(_ id: UUID) {
        reviewed.insert(id)
    }
}
