import Foundation
import Observation

/// Coordinates deferred root-level sheet presentations in deterministic priority order so competing triggers
/// (router links, finance balance prompts, friend contact follow-ups and share-inbox items) never race or drop sheets.
@MainActor
@Observable
final class RootSheetCoordinator {
    enum Item: Equatable {
        case routine(id: UUID)
        case financeBalance(UUID)
        case friendPrompt(FriendContactPrompt)
        case shareInbox
    }

    private var pendingRoutine: (id: UUID, action: @MainActor () -> Void)?
    private var pendingFinanceBalance: UUID?
    private var pendingFriendPrompt: FriendContactPrompt?
    private var shareInboxPending = false
    private var retryTask: Task<Void, Never>?

    var hasPendingItems: Bool {
        pendingRoutine != nil || pendingFinanceBalance != nil || pendingFriendPrompt != nil || shareInboxPending
    }

    /// Priority-ordered next item, for inspection and tests.
    var nextItem: Item? {
        if let pendingRoutine { return .routine(id: pendingRoutine.id) }
        if let pendingFinanceBalance { return .financeBalance(pendingFinanceBalance) }
        if let pendingFriendPrompt { return .friendPrompt(pendingFriendPrompt) }
        if shareInboxPending { return .shareInbox }
        return nil
    }

    func enqueueRoutine(_ action: @escaping @MainActor () -> Void) {
        pendingRoutine = (UUID(), action)
    }

    func enqueueFinanceBalance(_ request: UUID?) {
        pendingFinanceBalance = request
    }

    func enqueueFriendPrompt(_ prompt: FriendContactPrompt?) {
        pendingFriendPrompt = prompt
    }

    func enqueueShareInbox() {
        shareInboxPending = true
    }

    func cancelAll() {
        retryTask?.cancel()
        retryTask = nil
        pendingRoutine = nil
        pendingFinanceBalance = nil
        pendingFriendPrompt = nil
        shareInboxPending = false
    }

    /// Attempts to present the highest-priority pending item when no modal sheet is blocking the root window.
    /// Returns `true` if an item was dispatched.
    @discardableResult
    func flushIfReady(
        isReady: Bool,
        isBlocked: Bool,
        isBlockedForFriendPrompt: Bool? = nil,
        onFinanceBalance: (UUID) -> Bool,
        onFriendPrompt: (FriendContactPrompt) -> Bool,
        onShareInbox: () -> Bool
    ) -> Bool {
        guard isReady else { return false }
        let friendBlocked = isBlockedForFriendPrompt ?? isBlocked
        if !isBlocked, let routine = pendingRoutine {
            pendingRoutine = nil
            routine.action()
            return true
        }
        if !isBlocked, let financeRequest = pendingFinanceBalance {
            pendingFinanceBalance = nil
            if onFinanceBalance(financeRequest) { return true }
        }
        if !friendBlocked, let prompt = pendingFriendPrompt {
            pendingFriendPrompt = nil
            if onFriendPrompt(prompt) { return true }
        }
        if !isBlocked, shareInboxPending {
            let blockedByInbox = onShareInbox()
            if !blockedByInbox {
                shareInboxPending = false
                return true
            }
        }
        return false
    }

    /// Schedules a bounded settle pass for SwiftUI sheet dismissal transitions and tab-owned sheets
    /// (`PresentedSheet.isShown`) that dismiss without notifying `RootView`.
    func scheduleFlush(
        after initialDelay: Duration = .milliseconds(350),
        isReady: @escaping @MainActor () -> Bool,
        isBlocked: @escaping @MainActor () -> Bool,
        isBlockedForFriendPrompt: (@MainActor () -> Bool)? = nil,
        onFinanceBalance: @escaping @MainActor (UUID) -> Bool,
        onFriendPrompt: @escaping @MainActor (FriendContactPrompt) -> Bool,
        onShareInbox: @escaping @MainActor () -> Bool
    ) {
        retryTask?.cancel()
        guard hasPendingItems else { return }
        retryTask = Task { @MainActor [weak self] in
            var delay = initialDelay
            for _ in 0..<20 {
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self, self.hasPendingItems else { return }
                let dispatched = self.flushIfReady(
                    isReady: isReady(),
                    isBlocked: isBlocked(),
                    isBlockedForFriendPrompt: isBlockedForFriendPrompt?(),
                    onFinanceBalance: onFinanceBalance,
                    onFriendPrompt: onFriendPrompt,
                    onShareInbox: onShareInbox
                )
                if dispatched || !self.hasPendingItems { return }
                delay = .milliseconds(500)
            }
        }
    }
}
