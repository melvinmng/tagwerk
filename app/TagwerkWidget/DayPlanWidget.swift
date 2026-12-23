import SwiftUI
import TagwerkCore
import WidgetKit

extension WidgetTextSize {
    /// The layout step of a Dynamic Type size; every size up to the largest standard one is `standard`.
    init(_ size: DynamicTypeSize) {
        switch size {
        case .accessibility1: self = .accessibility1
        case .accessibility2: self = .accessibility2
        case .accessibility3: self = .accessibility3
        case .accessibility4: self = .accessibility4
        case .accessibility5: self = .accessibility5
        default: self = .standard
        }
    }
}

/// "Tagesplan" (mockup WR6b): the day's entries large on the home screen, the number of open entries round on the lock screen.
/// The whole widget opens "Planen" today (WR7b); it has no buttons (WR8a).
struct DayPlanWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "tagwerk.dayPlan", provider: SnapshotProvider()) { entry in
            DayPlanView(entry: entry)
                .widgetURL(AppRoute.planToday.url)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Tagesplan")
        .description("Die nächsten Einträge des Tages auf einen Blick.")
        .supportedFamilies([.systemLarge, .accessoryCircular])
    }
}

struct DayPlanView: View {
    let entry: SnapshotTimelineEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        switch family {
        case .accessoryCircular: circular(WidgetContent(entry: entry, limit: 0))
        default: large(WidgetContent(entry: entry, limit: DayPlanLayout.rows(for: WidgetTextSize(dynamicTypeSize))))
        }
    }

    // MARK: Large

    @ViewBuilder
    private func large(_ content: WidgetContent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(headerText).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            switch content.state {
            case .stale:
                Image(systemName: "calendar").foregroundStyle(.secondary)
                Text(WidgetContent.staleText).font(.footnote).foregroundStyle(.secondary)
            case .nothingLeft:
                Text(WidgetContent.nothingLeftText).font(.subheadline)
            case .tomorrow(let entries):
                Text(WidgetContent.nothingLeftText).font(.subheadline)
                Text("MORGEN").font(.caption2.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 2)
                rows(entries)
                more(content.totalCount - entries.count)
            case .upcoming(let entries):
                rows(entries)
                more(content.totalCount - entries.count)
            }
            Spacer(minLength: 0)
            footer(content)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// "TAGESPLAN · So 6. Dez": the day the widget describes, not the day of the entries it shows.
    private var headerText: String {
        let (weekday, day, month) = WidgetContent.dateParts(of: entry.date)
        return String(localized: "TAGESPLAN · \(weekday) \(day). \(month)")
    }

    private func rows(_ entries: [SnapshotEntry]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(entries) { item in
                HStack(spacing: 8) {
                    // A bar, not a dot: the shape stays recognizable in the tinted rendering mode, where colors are lost.
                    RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: item.colorHex) ?? .accentColor).frame(width: 3, height: 16)
                    Text(WidgetContent.time(item.start)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).layoutPriority(1)
                    Text(item.title).font(.subheadline).lineLimit(1).privacySensitive()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func more(_ count: Int) -> some View {
        if count > 0 {
            Text(WidgetContent.moreText(count)).font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Deadline count and habit counter, numbers only; the habit counter is hidden on the lock screen like in "Heute".
    @ViewBuilder
    private func footer(_ content: WidgetContent) -> some View {
        let deadlines = WidgetContent.deadlineFooter(content.deadlines)
        if deadlines != nil || content.habits != nil {
            HStack(spacing: 8) {
                if let deadlines { Text(deadlines).font(.caption2.weight(.semibold)).foregroundStyle(.orangeText) }
                Spacer(minLength: 0)
                if let habits = content.habits {
                    Text(WidgetContent.habitCounter(habits)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).privacySensitive()
                }
            }
        }
    }

    // MARK: Round

    /// The number of open entries over "offen"; a check mark when nothing is left, a calendar when the file is stale. No title,
    /// so nothing here needs `privacySensitive`.
    @ViewBuilder
    private func circular(_ content: WidgetContent) -> some View {
        ZStack {
            AccessoryWidgetBackground()
            if let open = content.openCount {
                if open == 0 {
                    Image(systemName: "checkmark").font(.title2.weight(.semibold))
                } else {
                    VStack(spacing: -2) {
                        Text(verbatim: "\(open)").font(.title.weight(.bold).monospacedDigit())
                        Text("offen").font(.caption2)
                    }
                }
            } else {
                Image(systemName: "calendar").font(.title3)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(circularLabel(content.openCount))
    }

    private func circularLabel(_ open: Int?) -> String {
        guard let open else { return WidgetContent.staleText }
        return open == 0 ? String(localized: "Tagesplan, nichts mehr offen") : String(localized: "Tagesplan, \(open) Einträge offen")
    }
}
