import Foundation
import TagwerkCore

/// Queue identifiers only. Re-read access, scope and the last event before displaying a retry.
struct RecallSession {
    enum Filter: String, CaseIterable { case all, unseen, reviews, everything }

    private struct Retry {
        let cardID: UUID
        let eventID: UUID
        let readyAfter: Int
    }

    let spaceSiblings: Bool
    let order: [UUID]?
    let timed: Bool
    let deadline: ContinuousClock.Instant
    let filter: Filter
    let cardIDs: Set<UUID>?
    private(set) var reviewed = Set<UUID>()
    private var retries: [Retry] = []
    private var events = Set<UUID>()
    private var recentGroups: [UUID?] = []

    init(start: ContinuousClock.Instant = .now, minutes: Int = 2,
         filter: Filter = .all, cardIDs: Set<UUID>? = nil, order: [UUID]? = nil,
         spaceSiblings: Bool = true) {
        self.spaceSiblings = spaceSiblings
        self.order = order
        timed = minutes > 0 && filter != .everything
        deadline = start.advanced(by: .seconds(60 * min(1_440, max(1, minutes))))
        self.filter = filter
        self.cardIDs = cardIDs
    }

    func remaining(at now: ContinuousClock.Instant = .now) -> Int {
        let duration = now.duration(to: deadline).components
        return max(0, Int(duration.seconds) + (duration.attoseconds > 0 ? 1 : 0))
    }

    func next(in library: RecallLibrary, on day: PlanDay, deckID: UUID?, eligible: Set<UUID>? = nil) -> RecallCard? {
        func inScope(_ card: RecallCard) -> Bool {
            !card.suspended && (eligible?.contains(card.id) ?? true) && (deckID == nil || deckID == card.deckID) && (cardIDs?.contains(card.id) ?? true)
        }
        if let order {
            for id in order where !reviewed.contains(id) {
                guard let card = library.card(id: id), inScope(card) else { continue }
                if filter == .everything || card.isDue(on: day) { return card }
            }
        }
        var waiting: RecallCard?
        for retry in retries {
            guard let card = library.card(id: retry.cardID), inScope(card),
                  card.reviews.last?.id == retry.eventID else { continue }
            if retry.readyAfter <= events.count { return card }
            if waiting == nil { waiting = card }
        }
        if order != nil { return waiting }
        var sibling: RecallCard?
        for card in library.cards where inScope(card) && (filter == .everything || card.isDue(on: day)) && !reviewed.contains(card.id) {
            if filter == .unseen && !card.reviews.isEmpty || filter == .reviews && card.reviews.isEmpty { continue }
            if spaceSiblings, let group = card.learning?.siblingGroupID, recentGroups.contains(group) {
                if sibling == nil { sibling = card }
            } else {
                return card
            }
        }
        return sibling ?? waiting
    }

    mutating func record(_ id: UUID) {
        reviewed.insert(id)
    }

    mutating func record(_ card: RecallCard, event: RecallReview) {
        guard events.insert(event.id).inserted else { return }
        record(card.id)
        retries.removeAll { $0.cardID == card.id }
        if event.rating == .again {
            retries.append(Retry(cardID: card.id, eventID: event.id, readyAfter: events.count + 3))
        }
        recentGroups.append(card.learning?.siblingGroupID)
        if recentGroups.count > 3 { recentGroups.removeFirst() }
    }
}
