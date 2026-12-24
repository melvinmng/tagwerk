import SwiftUI
import TagwerkCore

/// One entry of the section of the timeline that the probe shows.
private struct ProbeTimelineEntry: Identifiable {
    enum Kind { case event, block, draft, draftTravel }

    let id: String
    let title: String
    /// Elapsed minutes since the start of the day, limited to the day.
    let range: Range<Int>
    let kind: Kind
    /// "13:30–14:30"
    let timeText: String
}

/// The part of a day that the draft touches, drawn from the plan "with the draft" (design 9.3). It cannot be operated: it is no
/// `TimelineCanvas`, which is bound to gestures and to the shown planning model. The draft carries its colour, a dashed outline,
/// hatching and the word "Entwurf" in the block, so it never relies on colour alone (TP-E9a). With large text sizes and with the
/// setting "Liste statt Raster" the section becomes a list of the entries instead.
struct ProbeTimeline: View {
    let plan: DayPlan
    let probeID: String
    let draftTitle: String
    let calendar: Calendar
    let impactDay: ProbeImpact.Day?
    let usesGrid: Bool
    let workHours: WorkHours?

    @State private var showsWholeDay = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let hourHeight: CGFloat = 56
    private static let hourLabelWidth: CGFloat = 46
    private static let minimumHeight: CGFloat = 22

    // MARK: Entries

    private var dayStart: Date { plan.day.startDate(in: calendar) }

    private func minutes(_ date: Date) -> Int { Int(date.timeIntervalSince(dayStart) / 60) }

    /// Intersect before constructing a range. A day can contain events entirely outside the zoomed window.
    nonisolated static func visibleMinutes(_ range: Range<Int>, in window: Range<Int>) -> Range<Int>? {
        let visible = range.clamped(to: window)
        return visible.isEmpty ? nil : visible
    }

    private func clipped(_ start: Date, _ end: Date) -> Range<Int>? {
        let lower = max(0, minutes(start)), upper = max(lower, min(24 * 60, minutes(end)))
        return lower < upper ? lower..<upper : nil
    }

    private func timeText(_ range: Range<Int>) -> String {
        "\(EventProbeText.clock(minutes: range.lowerBound, on: plan.day, calendar: calendar))–\(EventProbeText.clock(minutes: range.upperBound, on: plan.day, calendar: calendar))"
    }

    private var entries: [ProbeTimelineEntry] {
        var result: [ProbeTimelineEntry] = []
        for (events, isBlock) in [(plan.events, false), (plan.blocks, true)] {
            for event in events where !event.isAllDay {
                guard let range = clipped(event.start, event.end) else { continue }
                let isDraft = event.id == probeID
                result.append(ProbeTimelineEntry(id: event.id, title: isDraft ? draftTitle : event.title, range: range,
                                                 kind: isDraft ? .draft : (isBlock ? .block : .event), timeText: timeText(range)))
            }
        }
        for segment in plan.travel where segment.eventID == probeID {
            guard let range = Self.visibleMinutes(segment.range, in: 0..<(24 * 60)) else { continue }
            let title = segment.direction == .returnHome ? String(localized: "Rückweg \(segment.minutes) min")
                : String(localized: "Fahrzeit \(segment.minutes) min")
            result.append(ProbeTimelineEntry(id: segment.id, title: title, range: range, kind: .draftTravel, timeText: timeText(range)))
        }
        return result.sorted { ($0.range.lowerBound, $0.id) < ($1.range.lowerBound, $1.id) }
    }

    /// The hours shown: one hour around the draft and its trips, or the whole working day (and everything that lies outside of it).
    private func visibleWindow(of entries: [ProbeTimelineEntry]) -> Range<Int> {
        let own = entries.filter { $0.kind == .draft || $0.kind == .draftTravel }
        let focus = own.isEmpty ? (9 * 60..<17 * 60) : (own.map(\.range.lowerBound).min()!..<own.map(\.range.upperBound).max()!)
        var lower = (focus.lowerBound - 60) / 60 * 60
        var upper = (focus.upperBound + 60 + 59) / 60 * 60
        if showsWholeDay {
            let hours = workHours.map { $0.startMinutes..<$0.endMinutes } ?? (7 * 60..<21 * 60)
            lower = min(lower, hours.lowerBound / 60 * 60)
            upper = max(upper, (hours.upperBound + 59) / 60 * 60)
            if let first = entries.map(\.range.lowerBound).min() { lower = min(lower, first / 60 * 60) }
            if let last = entries.map(\.range.upperBound).max() { upper = max(upper, (last + 59) / 60 * 60) }
        }
        lower = max(0, lower)
        upper = min(24 * 60, max(upper, lower + 120))
        return lower..<upper
    }

    private var draftLabel: String? {
        guard let draft = entries.first(where: { $0.kind == .draft }) else { return nil }
        let displaced = (impactDay?.displacedBlocks ?? []).map { (title: $0.block.title, minutes: $0.overlapMinutes) }
        let events = (impactDay?.overlappedEvents ?? []).map(\.title)
        let start = dayStart.addingTimeInterval(TimeInterval(draft.range.lowerBound * 60))
        let end = dayStart.addingTimeInterval(TimeInterval(draft.range.upperBound * 60))
        return EventProbeText.draftLabel(title: draftTitle, start: start, end: end, calendar: calendar, displaced: displaced,
                                         overlappedEvents: events)
    }

    // MARK: Body

    var body: some View {
        let entries = entries
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(EventProbeText.longDay(plan.day, calendar: calendar) + " · " + String(localized: "mit Entwurf"))
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                if usesGrid && !typeSize.isAccessibilitySize {
                    Button { showsWholeDay.toggle() } label: {
                        if showsWholeDay { Text("Ausschnitt") } else { Text("ganzer Tag") }
                    }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                }
            }
            if entries.isEmpty {
                Text("Ganztägig: Der Termin steht in keiner Zeitleiste.")
                    .font(.footnote).foregroundStyle(.secondaryText)
            } else if usesGrid && !typeSize.isAccessibilitySize {
                grid(entries)
            } else {
                list(entries)
            }
        }
        .accessibilityIdentifier(AccessibilityID.EventProbe.timeline)
    }

    // MARK: Grid

    private func grid(_ entries: [ProbeTimelineEntry]) -> some View {
        let window = visibleWindow(of: entries)
        let shown = entries.filter { $0.range.overlaps(window) }
        let draftRanges = shown.filter { $0.kind == .draft || $0.kind == .draftTravel }.map(\.range)
        // Reserve the rendered height of a short block. The overlap hatching still uses the real times.
        let minimumMinutes = Int(ceil(Self.minimumHeight * 60 / Self.hourHeight))
        let columns = TimelineColumn.positions(for: shown.map { entry in
            let visible = entry.range.clamped(to: window)
            return visible.lowerBound..<max(visible.upperBound, visible.lowerBound + minimumMinutes)
        })
        let height = CGFloat(window.count) / 60 * Self.hourHeight
        return ZStack(alignment: .topLeading) {
            ForEach(Array(stride(from: window.lowerBound, through: window.upperBound, by: 60)), id: \.self) { minute in
                let y = CGFloat(minute - window.lowerBound) / 60 * Self.hourHeight
                HStack(spacing: 6) {
                    Text(EventProbeText.clock(minutes: minute, on: plan.day, calendar: calendar))
                        .font(.caption2).foregroundStyle(.primary)
                        .frame(width: Self.hourLabelWidth, alignment: .trailing)
                    Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 0.5)
                        .accessibilityHidden(true)
                }
                .offset(y: y - 6)
                .accessibilityHidden(true)
            }
            GeometryReader { proxy in
                let width = TimelineGridMetrics.entriesWidth(gridWidth: proxy.size.width, scaledLabelWidth: Self.hourLabelWidth)
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                    if let visible = Self.visibleMinutes(entry.range, in: window) {
                        let column = columns[index]
                        let frame = CGRect(x: Self.hourLabelWidth + TimelineGridMetrics.labelGap + column.offset(in: width),
                                           y: CGFloat(visible.lowerBound - window.lowerBound) / 60 * Self.hourHeight,
                                           width: TimelineGridMetrics.blockWidth(column.width(in: width)),
                                           height: max(Self.minimumHeight, CGFloat(visible.count) / 60 * Self.hourHeight - 2))
                        entryView(entry, frame: frame, visible: visible, draftRanges: draftRanges)
                    }
                }
            }
        }
        .frame(height: height + 8)
    }

    /// Short events have room for one full line. Keep the time available in the spoken label.
    private func blockText(title: Text, detail: String, isDraft: Bool) -> some View {
        let heading = title.font(.caption.weight(.semibold)).lineLimit(1)
        return ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 0) {
                heading
                Text(verbatim: detail)
                    .font(.caption2)
                    .foregroundStyle(isDraft ? Color.probeText : Color.secondaryText)
                    .lineLimit(1)
            }
            heading
        }
        .foregroundStyle(isDraft ? Color.probeText : Color.primary)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func entryView(_ entry: ProbeTimelineEntry, frame: CGRect, visible: Range<Int>, draftRanges: [Range<Int>]) -> some View {
        switch entry.kind {
        case .draft:
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(Color("ProbeDraft").opacity(0.18))
                ProbeHatch(color: Color("ProbeDraft").opacity(0.35), spacing: 7).clipShape(RoundedRectangle(cornerRadius: 7))
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color("ProbeDraft"), style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                blockText(title: Text("Entwurf · \(entry.title)"), detail: entry.timeText, isDraft: true)
            }
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(draftLabel ?? entry.title)
            .accessibilityIdentifier(AccessibilityID.EventProbe.draftBlock)
        case .draftTravel:
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 7).fill(Color("ProbeDraft").opacity(0.08))
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color("ProbeDraft").opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                Text(entry.title).font(.caption2).foregroundStyle(.probeText).lineLimit(1).padding(.horizontal, 6)
                    .accessibilityHidden(true)
            }
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(entry.title), \(entry.timeText)"))
        case .event, .block:
            let overlaps = Self.overlapRects(visible: visible, drafts: draftRanges, size: frame.size, hourHeight: Self.hourHeight)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.14))
                ForEach(overlaps.indices, id: \.self) { index in
                    let overlap = overlaps[index]
                    ProbeHatch(color: Color.red.opacity(0.55), spacing: 5)
                        .frame(width: overlap.width, height: overlap.height)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .offset(x: overlap.minX, y: overlap.minY)
                }
                blockText(title: Text(verbatim: entry.title),
                          detail: entry.kind == .block ? String(localized: "Zeitblock") : entry.timeText, isDraft: false)
            }
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: entryLabel(entry)))
        }
    }

    /// What VoiceOver reads for an event or a block of the timeline: title, kind of a block and time.
    private func entryLabel(_ entry: ProbeTimelineEntry) -> String {
        let kind = entry.kind == .block ? String(localized: "Zeitblock") + ", " : ""
        return "\(entry.title), \(kind)\(entry.timeText)"
    }

    /// Draw only the visible intersections. A long appointment can start hours before the zoomed window.
    nonisolated static func overlapRects(visible: Range<Int>, drafts: [Range<Int>], size: CGSize, hourHeight: CGFloat) -> [CGRect] {
        let slices = drafts.compactMap { visibleMinutes($0, in: visible) }.sorted { $0.lowerBound < $1.lowerBound }
        var merged: [Range<Int>] = []
        for slice in slices {
            if let last = merged.last, last.upperBound >= slice.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, slice.upperBound)
            } else {
                merged.append(slice)
            }
        }
        let scale = hourHeight / 60
        return merged.compactMap { range in
            let y = CGFloat(range.lowerBound - visible.lowerBound) * scale
            let height = min(size.height - y, CGFloat(range.count) * scale)
            guard height > 0 else { return nil }
            return CGRect(x: 0, y: y, width: size.width, height: height)
        }
    }

    // MARK: List

    private func list(_ entries: [ProbeTimelineEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    WrappingTextLabel(text: listTitle(entry), style: .subheadline,
                                      color: entry.kind == .draft || entry.kind == .draftTravel ? UIColor(Color.probeText) : .label,
                                      bold: entry.kind == .draft)
                    WrappingTextLabel(text: entry.timeText, style: .caption1, color: UIColor(Color.secondaryText))
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(entry.kind == .draft ? AccessibilityID.EventProbe.draftBlock : AccessibilityID.EventProbe.timelineEntry)
            }
        }
    }

    private func listTitle(_ entry: ProbeTimelineEntry) -> String {
        switch entry.kind {
        case .draft: String(localized: "Entwurf · \(entry.title)")
        case .block: String(localized: "Zeitblock · \(entry.title)")
        default: entry.title
        }
    }
}

/// Diagonal lines for hatching (the draft and the minutes that overlap); the meaning is always said in text as well.
private struct ProbeHatch: View {
    var color: Color
    var spacing: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += spacing
            }
            context.stroke(path, with: .color(color), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}
