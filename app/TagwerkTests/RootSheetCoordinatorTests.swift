import Foundation
import Testing
@testable import Tagwerk

@MainActor
struct RootSheetCoordinatorTests {
    @Test func dispatchesPendingItemsInStrictPriorityOrder() {
        let coordinator = RootSheetCoordinator()
        let financeID = UUID()
        let friendPrompt = FriendContactPrompt(friendID: UUID(), taskKey: "local:test", firstName: "Lea")
        var events: [String] = []

        coordinator.enqueueShareInbox()
        coordinator.enqueueFriendPrompt(friendPrompt)
        coordinator.enqueueFinanceBalance(financeID)
        coordinator.enqueueRoutine { events.append("routine") }

        // While blocked, nothing dispatches.
        let blocked = coordinator.flushIfReady(
            isReady: true, isBlocked: true,
            onFinanceBalance: { _ in events.append("finance"); return true },
            onFriendPrompt: { _ in events.append("friend"); return true },
            onShareInbox: { events.append("share"); return false }
        )
        #expect(!blocked)
        #expect(events.isEmpty)

        // Unblocked: dispatches one item per flush in priority order.
        for _ in 0..<4 {
            let dispatched = coordinator.flushIfReady(
                isReady: true, isBlocked: false,
                onFinanceBalance: { _ in events.append("finance"); return true },
                onFriendPrompt: { _ in events.append("friend"); return true },
                onShareInbox: { events.append("share"); return false }
            )
            #expect(dispatched)
        }
        #expect(events == ["routine", "finance", "friend", "share"])
        #expect(!coordinator.hasPendingItems)
    }

    @Test func retainsShareInboxWhenBlockedByExternalPresentation() {
        let coordinator = RootSheetCoordinator()
        coordinator.enqueueShareInbox()
        let dispatched = coordinator.flushIfReady(
            isReady: true, isBlocked: false,
            onFinanceBalance: { _ in false },
            onFriendPrompt: { _ in false },
            onShareInbox: { true }
        )
        #expect(!dispatched)
        #expect(coordinator.nextItem == .shareInbox)
    }
}
