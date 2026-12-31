import Foundation
import Observation
import TagwerkCore

/// Owns the device-local opt-in. No plan, account, backup or cloud record carries this permission.
@MainActor
@Observable
final class RecallWidgetSync {
    private let canShare: () -> Bool
    private let visibleCards: () throws -> [RecallCard]
    private let now: () -> Date
    private let state: ControlState?
    private let reload: (String) -> Void
    private(set) var isEnabled: Bool
    var isAvailable: Bool { state != nil }

    init(state: ControlState?, canShare: @escaping () -> Bool, visibleCards: @escaping () throws -> [RecallCard],
         now: @escaping () -> Date, reload: @escaping (String) -> Void) {
        self.canShare = canShare
        self.visibleCards = visibleCards
        self.now = now
        self.state = state
        self.reload = reload
        isEnabled = state?.allowsRecallWidget == true
        observe()
    }

    var isAllowed: Bool { isEnabled && canShare() }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled && isAvailable && canShare()
        refresh()
    }

    /// Observe the same visibility checks as the study view, including source edits and module switches.
    /// No snapshot crosses the task boundary: a queued refresh after revocation reads the latest permission.
    private func observe() {
        withObservationTracking {
            _ = refresh()
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe() }
        }
    }

    /// Also called synchronously on backgrounding, revocation and significant clock changes.
    @discardableResult
    func refresh() -> Int? {
        guard let state else { return nil }
        if isEnabled && !canShare() { isEnabled = false }
        let now = now()
        let calendar = Calendar.tagwerk
        let projection: RecallWidgetSnapshot?
        if isAllowed, let cards = try? visibleCards() {
            projection = RecallWidgetSnapshot(visibleCards: cards, now: now, calendar: calendar)
        } else {
            projection = nil
        }
        if state.writeRecallWidget(allowed: isAllowed, snapshot: projection) {
            reload(RecallWidgetSnapshot.kind)
        }
        return projection?.count(at: now, calendar: calendar)
    }
}
