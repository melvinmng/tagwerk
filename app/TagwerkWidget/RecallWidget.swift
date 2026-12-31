import SwiftUI
import TagwerkCore
import WidgetKit

struct RecallWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: RecallWidgetSnapshot.kind, provider: RecallProvider()) { entry in
            RecallWidgetView(count: entry.count)
                .widgetURL(AppRoute.recallStudy.url)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Lernkarten")
        .description("Neue und fällige Karten zählen und zwei Minuten üben.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct RecallEntry: TimelineEntry {
    let date: Date
    let count: Int?
}

private struct RecallProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecallEntry {
        RecallEntry(date: .now, count: 3)
    }

    func getSnapshot(in context: Context, completion: @escaping (RecallEntry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        let now = Date.now
        completion(RecallEntry(date: now, count: ControlState.live()?.recallSnapshot?.count(at: now, calendar: .widget)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RecallEntry>) -> Void) {
        let calendar = Calendar.widget
        let snapshot = ControlState.live()?.recallSnapshot
        let dates = RecallWidgetSnapshot.timelineDates(from: .now, calendar: calendar)
        let entries = dates.map { RecallEntry(date: $0, count: snapshot?.count(at: $0, calendar: calendar)) }
        // Request fresh permission and counts daily. The remaining entries cover delayed reloads.
        completion(Timeline(entries: entries, policy: .after(dates.dropFirst().first ?? .now.addingTimeInterval(3600))))
    }
}

private struct RecallWidgetView: View {
    let count: Int?
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Lernkarten").font(.headline).lineLimit(1)
            Spacer(minLength: 0)
            if let count, count > 0 {
                Text("Fällig oder neu: \(count)").font(.title3.bold()).lineLimit(2)
                if !textSize.isAccessibilitySize {
                    Text("Zwei Minuten üben").font(.caption).lineLimit(2)
                }
            } else if count == 0 {
                Text("Keine Karten fällig").font(.subheadline).lineLimit(2)
            } else {
                Text("In Tagwerk öffnen").font(.subheadline).lineLimit(2)
            }
        }
        .minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .privacySensitive()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var label: Text {
        if let count, count > 0 {
            Text("Lernkarten. Fällig oder neu: \(count). Zwei Minuten üben.")
        } else if count == 0 {
            Text("Lernkarten. Keine Karten fällig.")
        } else {
            Text("Lernkarten. In Tagwerk öffnen.")
        }
    }
}
