import SwiftUI
import TagwerkCore
import WidgetKit

/// "Ungeplant" (mockup WR6b): how many tasks have no day and the two most urgent ones. A tap opens the week of "Planen" with
/// the drawer "Ungeplant" (WR7b, `plan/unplanned`); the widget has no buttons (WR8a).
struct UnplannedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "tagwerk.unplanned", provider: SnapshotProvider()) { entry in
            UnplannedView(entry: entry)
                .widgetURL(AppRoute.planUnplanned.url)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Ungeplant")
        .description("Aufgaben ohne Tag und der schnellste Weg, sie einzuplanen.")
        .supportedFamilies([.systemSmall])
    }
}

struct UnplannedView: View {
    let entry: SnapshotTimelineEntry
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// `nil` when the file is missing, stale or older than this field: the widget then asks to open the app.
    private var unplanned: SnapshotUnplanned? {
        entry.snapshot?.unplanned(at: entry.date, calendar: .widget)
    }

    var body: some View {
        if let unplanned {
            content(unplanned)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "calendar").foregroundStyle(.secondary)
                Text(WidgetContent.staleText).font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func content(_ unplanned: SnapshotUnplanned) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("UNGEPLANT").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            if unplanned.count == 0 {
                Text("Alles eingeplant").font(.headline)
                Spacer(minLength: 0)
            } else {
                Text(verbatim: "\(unplanned.count)").font(.largeTitle.weight(.bold).monospacedDigit())
                if UnplannedWidgetLayout.showsTitles(for: WidgetTextSize(dynamicTypeSize)) {
                    // Two tasks can share a title, so the rows are identified by their position.
                    ForEach(Array(unplanned.titles.prefix(SnapshotUnplanned.maximumTitles).enumerated()), id: \.offset) { _, title in
                        Text(title).font(.caption).lineLimit(1).privacySensitive()
                    }
                }
                Spacer(minLength: 0)
                Text("Einplanen ›").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label(unplanned.count))
    }

    private func label(_ count: Int) -> String {
        count == 0 ? String(localized: "Ungeplant, alles eingeplant") : String(localized: "Ungeplant, \(count) Aufgaben")
    }
}
