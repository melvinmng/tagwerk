import Foundation
import Observation
import SwiftUI
import UIKit

/// The one confirmation capsule of the app ("Erledigt", "Vergeben", the plan's "Verschoben" and so on) with its one timer.
///
/// At most one notice is shown at a time; a newer one replaces the older one. The capsule is drawn by the topmost host
/// (`undoCapsuleHost`): the tab bar level of the root view, or a sheet that registered itself above it. The notice and its timer
/// live here and not in a view, so a tab or sheet change neither restarts the countdown nor leaves two capsules behind.
@MainActor
@Observable
final class UndoCenter {
    /// One confirmation: what the capsule says and what its button and its expiry do.
    struct Notice: Identifiable {
        let id: UUID
        var caption: LocalizedStringResource = "Erledigt"
        let title: String
        var titleLineLimit: Int? = 2
        var symbol = "checkmark.circle.fill"
        private static let undoTitle: LocalizedStringResource = "Rückgängig"
        var actionTitle = Notice.undoTitle
        var actionSymbol = "arrow.uturn.backward"
        var actionHint: LocalizedStringResource = "Markiert die Aufgabe wieder als offen"
        /// `false` shows a plain confirmation without the button (the action never runs).
        var showsAction = true
        /// A caller may provide a more specific description, for example when opening a link.
        var announcement: String?

        var spokenText: String {
            if let announcement { return announcement }
            let heading = String(localized: caption)
            if showsAction && actionTitle.key == Self.undoTitle.key {
                return String(localized: "\(heading): \(title). Rückgängig verfügbar.")
            }
            let message = String(localized: "\(heading): \(title)")
            return showsAction ? [message, String(localized: actionTitle)].joined(separator: ". ") : message
        }
        /// Opened by the host when the button is tapped, before `action` runs (a link, e.g. "Auf GitHub öffnen").
        var link: URL?
        /// Seconds the capsule stays visible; the screen-reader and UI test modes keep it until the next action.
        var duration: TimeInterval = 5
        /// The button.
        let action: @MainActor () -> Void
        /// The capsule went away without the button: the time ran out or a newer notice replaced it.
        var onExpire: @MainActor () -> Void = {}
        /// When the capsule closes by itself; `nil` while no timer runs.
        fileprivate(set) var expiresAt: Date?

        init(id: UUID = UUID(), title: String, action: @escaping @MainActor () -> Void) {
            self.id = id
            self.title = title
            self.action = action
        }
    }

    private(set) var notice: Notice?
    /// The surfaces that can show the capsule, the topmost last.
    private(set) var hosts: [UUID] = []
    var topHost: UUID? { hosts.last }

    private let now: @MainActor () -> Date
    private let sleep: @Sendable (Duration) async -> Void
    private let timersEnabled: @MainActor () -> Bool
    private let announce: @MainActor (String) -> Void
    private var timer: Task<Void, Never>?

    /// The defaults read the clock, the screen reader and the UI test mode of the app; tests inject their own.
    init(now: @escaping @MainActor () -> Date = { Date() },
         sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         // Screen-reader users get no time limit; the capsule stays until the next action. The UI tests need time between the
         // action and the tap on "Rückgängig", like screen-reader users.
         timersEnabled: @escaping @MainActor () -> Bool = { !UIAccessibility.isVoiceOverRunning && !UITestMode.isActive },
         announce: @escaping @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }) {
        self.now = now
        self.sleep = sleep
        self.timersEnabled = timersEnabled
        self.announce = announce
    }

    /// Shows `notice` instead of the current one. The replaced notice counts as expired (its `onExpire` runs once).
    func show(_ notice: Notice) {
        var shown = notice
        let replaced = self.notice
        timer?.cancel()
        timer = nil
        if timersEnabled() {
            shown.expiresAt = now().addingTimeInterval(shown.duration)
        }
        self.notice = shown
        if let replaced, replaced.id != shown.id { replaced.onExpire() }
        announce(shown.spokenText)
        if shown.expiresAt != nil { startTimer(for: shown) }
    }

    func showDeletion(_ title: String, onExpire: @escaping @MainActor () -> Void = {},
                      restore: @escaping @MainActor () -> Void) {
        var notice = Notice(title: title, action: restore)
        notice.caption = "Gelöscht"
        notice.symbol = "trash.circle.fill"
        notice.actionHint = "Stellt die gelöschten Daten wieder her"
        notice.onExpire = onExpire
        show(notice)
    }

    /// Restore the affected rows in order, preserving unrelated edits and enforcing the original list limit.
    @discardableResult
    func removeRows<Element>(_ offsets: IndexSet, from rows: Binding<[Element]>, limit: Int = .max,
                             title: String) -> UUID? {
        var current = rows.wrappedValue
        let removed = offsets.compactMap { index in current.indices.contains(index) ? (index, current[index]) : nil }
        guard !removed.isEmpty else { return nil }
        for (index, _) in removed.reversed() { current.remove(at: index) }
        rows.wrappedValue = current
        showDeletion(title) {
            var restored = rows.wrappedValue
            guard restored.count <= limit - removed.count else { return }
            for (index, value) in removed { restored.insert(value, at: min(index, restored.count)) }
            rows.wrappedValue = restored
        }
        return notice?.id
    }

    private func startTimer(for notice: Notice) {
        let id = notice.id, duration = notice.duration
        timer = Task { [weak self, sleep] in
            await sleep(.seconds(duration))
            guard !Task.isCancelled else { return }
            self?.expire(id)
        }
    }

    private func expire(_ id: UUID) {
        guard let current = notice, current.id == id else { return }
        notice = nil
        timer = nil
        current.onExpire()
    }

    /// The button of the capsule: ends the timer, closes the capsule and runs the action of the notice.
    func perform() {
        guard let current = notice else { return }
        timer?.cancel()
        timer = nil
        notice = nil
        current.action()
    }

    /// Closes the capsule without running anything, if `id` is still the notice shown.
    func dismiss(_ id: UUID) {
        guard notice?.id == id else { return }
        timer?.cancel()
        timer = nil
        notice = nil
    }

    // MARK: Hosts

    func register(host: UUID) {
        hosts.removeAll { $0 == host }
        hosts.append(host)
    }

    func unregister(host: UUID) {
        hosts.removeAll { $0 == host }
    }
}
