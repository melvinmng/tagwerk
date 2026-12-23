import SwiftUI
import TagwerkCore

/// Wording of the "now" marker, shared by the grid line and the list row.
enum NowText {
    /// "14:32" in German, "2:32 PM" in US English.
    static func time(minutes: Int, calendar: Calendar, locale: Locale = .current) -> String {
        DateText.time(minutes: minutes, calendar: calendar, locale: locale)
    }

    /// The list row: "Jetzt · 14:32".
    static func rowTitle(time: String) -> String {
        String(localized: "Jetzt · \(time)")
    }

    /// What VoiceOver reads: "Jetzt, 14:32".
    static func accessibilityLabel(time: String) -> String {
        String(localized: "Jetzt, \(time)")
    }

    /// The time line of a running entry: "läuft · noch 28 min" (EN "running · 28 min left").
    static func runningDetail(remainingMinutes: Int) -> String {
        String(localized: "läuft · noch \(remainingMinutes) min")
    }

    /// What VoiceOver reads for a running entry: "läuft, noch 28 Minuten" (singular and plural by the catalog).
    static func runningAccessibility(remainingMinutes: Int) -> String {
        String(localized: "läuft, noch \(remainingMinutes) Minuten")
    }
}

/// The time of the "now" marker: white on `nowMarkerFill`, bold caption with monospaced digits (PL1b). The fill is
/// a capsule, not a text colour: the text keeps 4.5:1 in both appearances, which a red text on the background would not.
struct NowTimeCapsule: View {
    let time: String
    /// The width of the capsule, the label column plus `columnOverhang` in the grid. Nil: as wide as the text (list row).
    let width: CGFloat?

    init(time: String, width: CGFloat? = nil) {
        self.time = time
        self.width = width
    }

    /// The capsule reaches this far beyond the label column into the gap to the line, so the time keeps room at both ends
    /// of the rounded shape even when it is scaled down (English "10:30 AM").
    static let columnOverhang: CGFloat = 4
    /// Gap between the capsule and the line when the capsule reaches `columnOverhang` into it.
    static let lineSpacing: CGFloat = 2

    private var horizontalPadding: CGFloat { width == nil ? 8 : 4 }

    var body: some View {
        Group {
            if let width {
                let available = width - 2 * horizontalPadding
                Text(verbatim: time)
                    .font(.caption.bold().monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.25)
                    .frame(width: available)
            } else {
                Text(time).font(.caption.weight(.bold).monospacedDigit())
            }
        }
        .foregroundStyle(.onNowMarker)
        .padding(.horizontal, horizontalPadding).padding(.vertical, 2)
        .background(.nowMarkerFill, in: Capsule())
    }
}

/// The current time in the hour grid of today: the time as a capsule in the label column and a 2-pt line.
/// Draws nothing when the shown day is not today or the time lies outside the shown hours. Moves once a minute, driven by the
/// timer of the canvas.
struct NowLine: View {
    let model: PlanningModel
    /// The tick of the canvas' minute timer (`MinuteTimeline`); a new value makes SwiftUI evaluate the line again.
    let minute: Date
    let day: PlanDay
    let shown: Range<Int>
    let labelWidth: CGFloat
    /// Width of the whole canvas, label column included.
    let width: CGFloat

    var body: some View {
        Group {
            let current = model.now()
            let calendar = model.calendar
            if PlanDay(date: current, calendar: calendar) == day {
                let elapsed = max(0, Int(current.timeIntervalSince(day.startDate(in: calendar)) / 60))
                if let position = NowMarker.position(nowMinutes: elapsed, shown: shown) {
                    let time = DateText.time(current, calendar: calendar)
                    HStack(spacing: NowTimeCapsule.lineSpacing) {
                        NowTimeCapsule(time: time, width: labelWidth + NowTimeCapsule.columnOverhang)
                            // Covers the hour label when the line passes it.
                            .background(.background)
                        Rectangle().fill(.nowMarkerFill).frame(height: 2)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: width, height: 2 * TimelineCanvas.lineInset)
                    .offset(y: TimelineCanvas.y(position, shown) - TimelineCanvas.lineInset)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(NowText.accessibilityLabel(time: time))
                    // A marker without an action: the audit must not measure it as a control.
                    .accessibilityAddTraits(.isStaticText)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The "Jetzt · 14:32" row in the list mode of today: the same capsule and a 2-pt line; no action, no separator.
struct NowRow: View {
    let minutes: Int
    let calendar: Calendar

    var body: some View {
        let time = NowText.time(minutes: minutes, calendar: calendar)
        HStack(spacing: 8) {
            WrappingTextLabel(text: NowText.rowTitle(time: time), style: .footnote,
                              color: UIColor(Color.onNowMarker), compact: true)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(.nowMarkerFill, in: Capsule())
                .layoutPriority(1)
            Rectangle().fill(.nowMarkerFill).frame(height: 2)
        }
        .frame(minHeight: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NowText.accessibilityLabel(time: time))
    }
}

/// The "now" row as one list row (or nothing); its time updates itself every minute.
struct NowRowSlot: View {
    let model: PlanningModel
    let day: PlanDay
    let isShown: Bool

    var body: some View {
        if isShown {
            MinuteTimeline { _ in
                if let minutes = NowMarker.minutes(now: model.now(), day: day, calendar: model.calendar) {
                    NowRow(minutes: minutes, calendar: model.calendar)
                }
            }
            .id("now-row")
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            .listRowSeparator(.hidden)
        }
    }
}

/// Remember the schedule entry at reading height without redrawing the list on every scroll.
/// UIKit can report the new row frames before SwiftUI delivers the size change.
@MainActor
final class DayListAnchor {
    private var entries: [DynamicTypeSize: (day: PlanDay, id: String)] = [:]

    func record(_ id: String, on day: PlanDay, at size: DynamicTypeSize, visible: Bool) {
        if visible {
            entries[size] = (day, id)
        } else if entries[size]?.day == day, entries[size]?.id == id {
            entries[size] = nil
        }
    }

    func take(on day: PlanDay, from size: DynamicTypeSize) -> String? {
        guard let entry = entries.removeValue(forKey: size), entry.day == day else { return nil }
        return entry.id
    }
}

struct ScheduleReadingPosition: ViewModifier {
    let day: PlanDay
    let rowID: String
    let anchor: DayListAnchor?
    @Environment(\.dynamicTypeSize) private var size

    nonisolated static let alignment = UnitPoint(x: 0.5, y: 0.33)

    func body(content: Content) -> some View {
        if let anchor {
            let category = size
            content
                .onGeometryChange(for: DynamicTypeSize?.self) { geometry in
                    guard let viewport = geometry.bounds(of: .named("dayListViewport")) else { return nil }
                    // Include the row insets so the reading point can fall between two labels.
                    let point = viewport.minY + viewport.height * Self.alignment.y
                    return (-10..<(geometry.size.height + 10)).contains(point) ? category : nil
                } action: { match in
                    anchor.record(rowID, on: day, at: category, visible: match != nil)
                }
                .onDisappear { anchor.record(rowID, on: day, at: category, visible: false) }
        } else {
            content
        }
    }
}

/// List mode of today: bumps `tick` every minute (the row index is recomputed, not the rows) and scrolls to the
/// "now" row once when a day opens, and again on "Heute" and after a longer absence (PL4b); later reloads leave the
/// position alone. A day opened by a jump starts at the first row of the timeline.
struct NowListBehavior: ViewModifier {
    let model: PlanningModel
    let day: PlanDay
    @Binding var tick: Int
    let readingAnchor: DayListAnchor
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Off in the preview of a neighbour page: it neither scrolls nor ticks.
    var isEnabled = true
    /// The first row of the timeline, where a day that is not today starts after a jump.
    var openingRowID: AnyHashable?
    /// The day this list first showed: only that day is scrolled to the current time, and only when it is today.
    @State private var openedDay: PlanDay?
    @State private var scrolledFor: PlanDay?
    @State private var seenNowToken = 0

    private struct AlignKey: Equatable {
        let day: PlanDay
        let nowToken: Int
        let opening: PlanDay?
    }

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .coordinateSpace(name: "dayListViewport")
                .onChange(of: typeSize) { previous, _ in
                    guard isEnabled, let id = readingAnchor.take(on: day, from: previous) else { return }
                    withAnimation(nil) { proxy.scrollTo(id, anchor: ScheduleReadingPosition.alignment) }
                }
                .task(id: AlignKey(day: day, nowToken: model.nowAlignmentToken, opening: model.pendingOpeningDay)) {
                    guard isEnabled else { return }
                    if seenNowToken != model.nowAlignmentToken {
                        seenNowToken = model.nowAlignmentToken
                        if model.anchor == model.today {
                            openedDay = model.anchor
                            scrolledFor = nil
                        }
                    }
                    if let opening = model.pendingOpeningDay, opening == day {
                        model.openingHandled()
                        if let openingRowID {
                            await Task.yield()
                            withAnimation(nil) { proxy.scrollTo(openingRowID, anchor: .top) }
                        }
                        return
                    }
                    if openedDay == nil { openedDay = day }
                    guard NowMarker.alignsOnOpening(openedDay: openedDay, shownDay: day, today: model.today),
                          scrolledFor != day else { return }
                    await Task.yield()
                    withAnimation(nil) { proxy.scrollTo("now-row", anchor: ScheduleReadingPosition.alignment) }
                    scrolledFor = day
                }
                .task {
                    guard isEnabled else { return }
                    while !Task.isCancelled {
                        let secondsToNextMinute = 60 - Int(Date.now.timeIntervalSince1970) % 60
                        try? await Task.sleep(for: .seconds(secondsToNextMinute))
                        tick &+= 1
                    }
                }
        }
    }
}

extension PlanningModel {
    /// Start of a timeline row in minutes of the day, for placing the "now" row. Mirrors the ordering of
    /// `timelineWithGaps(for:)`.
    func startMinutes(of row: TimelineRow, on day: PlanDay) -> Int {
        let dayStart = day.startDate(in: calendar)
        switch row {
        case .event(let event), .block(let event, _): return Int(event.start.timeIntervalSince(dayStart) / 60)
        case .lunch(let start, _): return start
        case .gap(let range): return range.lowerBound
        case .travel(let segment): return segment.range.lowerBound
        }
    }

    /// Index in `rows` before which the "now" row goes; nil when the day is not today or has no rows.
    func nowRowIndex(in rows: [TimelineRow], on day: PlanDay) -> Int? {
        guard !rows.isEmpty, let minutes = NowMarker.minutes(now: now(), day: day, calendar: calendar) else { return nil }
        return NowMarker.insertionIndex(rowStarts: rows.map { startMinutes(of: $0, on: day) }, nowMinutes: minutes)
    }
}

extension PlanningModel {
    /// Minutes left when `range` (minutes since the start of `day`) is running now; nil when it is not or `day` is not
    /// today. Same time basis as the grid: the interval since the start of the day.
    func runningRemaining(range: Range<Int>, on day: PlanDay) -> Int? {
        let current = now()
        guard PlanDay(date: current, calendar: calendar) == day else { return nil }
        let nowMinutes = Int(current.timeIntervalSince(day.startDate(in: calendar)) / 60)
        guard NowMarker.isRunning(range: range, nowMinutes: nowMinutes) else { return nil }
        return NowMarker.remainingMinutes(range: range, nowMinutes: nowMinutes)
    }

    /// The same for a calendar event (its real start and end, not the minimum height the grid draws).
    func runningRemaining(of event: CalendarEvent, on day: PlanDay) -> Int? {
        let dayStart = day.startDate(in: calendar)
        let start = Int(event.start.timeIntervalSince(dayStart) / 60)
        let end = Int(event.end.timeIntervalSince(dayStart) / 60)
        guard end > start else { return nil }
        return runningRemaining(range: start..<end, on: day)
    }
}
