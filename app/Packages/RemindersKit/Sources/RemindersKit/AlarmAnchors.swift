import Foundation
import os
import TagwerkCore

/// The time-of-day alarms ("the evening before at 18:00") Tagwerk wrote for an Apple reminder, and the due date they were
/// computed for.
///
/// EventKit keeps such an alarm as a distance from the due date, so it is correct only for that due date. The anchor is
/// that due date; once the reminder's due date differs from it, the alarms have to be written again.
public struct WrittenAlarms: Equatable, Sendable {
    /// Only the `.at` offsets: distances before the due date move with it on their own.
    public var offsets: [ReminderOffset]
    /// The due date the alarms currently match; `nil` for a list written before anchors were stored.
    public var anchor: DueDate?

    public init(offsets: [ReminderOffset], anchor: DueDate?) {
        self.offsets = offsets
        self.anchor = anchor
    }
}

/// Where Tagwerk remembers which time-of-day alarms it wrote for an Apple reminder and for which due date. The app backs it
/// with its reminder lists; RemindersKit does not know how they are stored.
@MainActor
public protocol AlarmAnchorStore: AnyObject {
    /// Every Apple reminder that has time-of-day alarms written by Tagwerk, by reminder ID. One read for all of them.
    func writtenAlarms() -> [String: WrittenAlarms]
    /// The same for one reminder; `nil` when Tagwerk wrote no time-of-day alarm for it.
    func writtenAlarms(forReminder id: String) -> WrittenAlarms?
    /// Records the due date the alarms of these reminders now match (by reminder ID), in one write.
    func setAnchors(_ anchors: [String: DueDate])
}

/// Keeps the time-of-day alarms of Apple reminders on their due date, whoever moved it.
///
/// - `reconcile(loaded:)` runs after Apple reminders were loaded and catches every change made outside Tagwerk (the
///   Reminders app, a repeating reminder that was completed there and moved to its next occurrence).
/// - `reanchor(afterWriting:previousDue:)` runs after a Tagwerk write.
///
/// A rewrite that fails leaves the anchor as it was, so the next pass tries again. An alarm that is missing (the user removed
/// it in the Reminders app) is not created again: the rewrite skips it and the anchor moves on.
@MainActor
public struct AlarmAnchorReconciler {
    private let store: ReminderStore
    private let anchors: AlarmAnchorStore
    private static let log = Logger(subsystem: "local.tagwerk", category: "reminders")

    public init(store: ReminderStore, anchors: AlarmAnchorStore) {
        self.store = store
        self.anchors = anchors
    }

    /// Brings the alarms of the loaded reminders in line with their due dates. Reads the anchors once; only a reminder whose
    /// anchor differs from its due date costs an EventKit read and write, so a load that finds nothing to do writes nothing.
    /// A written reminder that is not among `reminders` (deleted, completed, in a list that is not loaded) is left alone.
    public func reconcile(loaded reminders: [ReminderRecord]) {
        let written = anchors.writtenAlarms()
        guard !written.isEmpty else { return }
        let loaded = Dictionary(reminders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var moved: [String: DueDate] = [:]
        for (id, alarms) in written {
            guard let snapshotDue = loaded[id]?.due else { continue }
            if let anchor = alarms.anchor, anchor == snapshotDue { continue }
            if let due = settle(alarms, id: id) { moved[id] = due }
        }
        if !moved.isEmpty { anchors.setAnchors(moved) }
    }

    /// The same for one reminder, read from the store: before the editor changes its alarms, which it must do against the
    /// due date the old alarms were written for.
    public func reconcile(reminderID id: String) {
        guard let alarms = anchors.writtenAlarms(forReminder: id), let due = settle(alarms, id: id) else { return }
        anchors.setAnchors([id: due])
    }

    /// After Tagwerk wrote a reminder: its due date may have changed (a new time, a moved day, the next occurrence of a
    /// repeating reminder, its restoration). The alarms are written from their anchor, which is not always `previousDue`: an
    /// earlier rewrite may have failed, or the due date was moved outside Tagwerk and no load has reconciled it yet.
    public func reanchor(afterWriting saved: ReminderRecord, previousDue: DueDate?) {
        guard let newDue = saved.due, let alarms = anchors.writtenAlarms(forReminder: saved.id) else { return }
        guard let from = alarms.anchor ?? previousDue, from != newDue else {
            if alarms.anchor == nil { anchors.setAnchors([saved.id: newDue]) }
            return
        }
        do {
            try store.reanchorAlarms(alarms.offsets, from: from, forReminder: saved.id)
            anchors.setAnchors([saved.id: newDue])
        } catch {
            Self.log.error("Could not rewrite the time-of-day alarms of a reminder: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Writes the alarms again for the due date the reminder has now, and returns the due date they match afterwards, or
    /// `nil` when the anchor stays as it is: the reminder is gone or lost its due date, nothing differs, or the write failed.
    /// A record without an anchor only gets the current due date as anchor, because what it matched is unknown.
    ///
    /// The reminder is read again here, because the list the caller holds may be older than a write made meanwhile.
    private func settle(_ alarms: WrittenAlarms, id: String) -> DueDate? {
        guard let due = store.reminder(id: id)?.due else { return nil }
        guard let anchor = alarms.anchor else { return due }
        guard anchor != due else { return nil }
        do {
            try store.reanchorAlarms(alarms.offsets, from: anchor, forReminder: id)
            return due
        } catch {
            Self.log.error("Could not rewrite the time-of-day alarms of a reminder: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
