import Foundation
import TagwerkCore
@testable import RemindersKit

/// In-memory anchors of the time-of-day alarms. Like the app's store it holds only reminders that have such alarms.
@MainActor
final class FakeAlarmAnchorStore: AlarmAnchorStore {
    var written: [String: WrittenAlarms] = [:]
    /// How often every reminder's alarms were read at once (once per load).
    private(set) var batchReads = 0
    /// The anchors written, oldest first.
    private(set) var setCalls: [[String: DueDate]] = []

    func writtenAlarms() -> [String: WrittenAlarms] {
        batchReads += 1
        return written
    }

    func writtenAlarms(forReminder id: String) -> WrittenAlarms? { written[id] }

    func setAnchors(_ anchors: [String: DueDate]) {
        setCalls.append(anchors)
        for (id, due) in anchors { written[id]?.anchor = due }
    }
}
