import Foundation
import TagwerkCore
import WidgetKit

/// One moment of the widget timeline: the time it shows and the snapshot it was built from.
struct SnapshotTimelineEntry: TimelineEntry {
    let date: Date
    /// `nil` when the file is missing, unreadable or of an unknown version.
    let snapshot: WidgetSnapshot?
}

/// Gregorian calendar with Monday first in the device time zone, like the app's planning calendar.
extension Calendar {
    static var widget: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        calendar.timeZone = .current
        return calendar
    }
}

/// Reads only the snapshot file of the App Group container: no SwiftData, EventKit, Health, network or AI
/// (phase 4 design §2). Synchronous file reads keep the provider free of actor isolation.
struct SnapshotProvider: TimelineProvider {
    static var directory: URL? {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: WidgetSnapshot.appGroupInfoKey) as? String,
              identifier.hasPrefix("group."),
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else { return nil }
        return container.appending(path: "Library/Application Support", directoryHint: .isDirectory)
    }

    func placeholder(in context: Context) -> SnapshotTimelineEntry {
        SnapshotTimelineEntry(date: WidgetSnapshot.sampleMoment(now: .now), snapshot: .sample(now: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotTimelineEntry) -> Void) {
        if context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(SnapshotTimelineEntry(date: .now, snapshot: WidgetSnapshot.load(from: Self.directory)))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotTimelineEntry>) -> Void) {
        let now = Date.now
        let snapshot = WidgetSnapshot.load(from: Self.directory)
        // Without a file the widget asks to open the app and looks again in an hour.
        guard let snapshot else {
            completion(Timeline(entries: [SnapshotTimelineEntry(date: now, snapshot: nil)], policy: .after(now.addingTimeInterval(3600))))
            return
        }
        let entries = snapshot.timelineDates(from: now, calendar: .widget).map { SnapshotTimelineEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension WidgetSnapshot {
    /// The moment the sample content describes: the morning of the day of `now`. The gallery shows the sample as of this
    /// moment, so the entries are still to come at every hour of the day instead of "nothing more planned" in the evening.
    static func sampleMoment(now: Date) -> Date {
        Calendar.widget.date(bySettingHour: 9, minute: 0, second: 0, of: now) ?? now
    }

    /// Neutral sample content for the widget gallery and placeholders.
    static func sample(now: Date) -> WidgetSnapshot {
        let calendar = Calendar.widget
        let start = calendar.date(bySettingHour: 10, minute: 30, second: 0, of: now) ?? now
        let entries = [
            SnapshotEntry(id: "1", title: "Issue #12 Login", start: start, end: start.addingTimeInterval(5400), kind: .block,
                          colorHex: nil, isAllDay: false),
            SnapshotEntry(id: "2", title: String(localized: "Lernzettel"), start: start.addingTimeInterval(9000), end: start.addingTimeInterval(12600),
                          kind: .block, colorHex: nil, isAllDay: false),
            SnapshotEntry(id: "3", title: String(localized: "Vorlesung"), start: start.addingTimeInterval(16200), end: start.addingTimeInterval(21600),
                          kind: .event, colorHex: "#34C759", isAllDay: false),
            SnapshotEntry(id: "4", title: String(localized: "Einkauf"), start: start.addingTimeInterval(25200), end: start.addingTimeInterval(27000),
                          kind: .block, colorHex: nil, isAllDay: false),
            SnapshotEntry(id: "5", title: String(localized: "Abendessen"), start: start.addingTimeInterval(30600), end: start.addingTimeInterval(37800),
                          kind: .event, colorHex: "#FF9500", isAllDay: false),
            SnapshotEntry(id: "6", title: String(localized: "Steuerbelege"), start: start.addingTimeInterval(36000), end: start.addingTimeInterval(39600),
                          kind: .block, colorHex: nil, isAllDay: false),
            SnapshotEntry(id: "7", title: String(localized: "Spaziergang"), start: start.addingTimeInterval(41400), end: start.addingTimeInterval(43200),
                          kind: .event, colorHex: "#34C759", isAllDay: false),
        ]
        let intake = SnapshotIntake(kcal: 1240, hasEstimate: true, goalKcal: 2300, waterMilliliters: 1200, goalWaterMilliliters: 2000,
                                    steps: 6412, goalSteps: 8000)
        let unplanned = SnapshotUnplanned(count: 5, titles: [String(localized: "Folien Seminar"), String(localized: "Arzttermin ausmachen")])
        return WidgetSnapshot(createdAt: now, days: [
            SnapshotDay(day: PlanDay(date: now, calendar: calendar), entries: entries, deadlineCount: 1, intake: intake,
                        habits: SnapshotHabits(done: 3, total: 5)),
        ], unplanned: unplanned)
    }
}
