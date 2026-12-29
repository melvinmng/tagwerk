import SwiftUI
import TagwerkCore

/// One entry of a day as a list row: time, colour bar, title and a detail line, with an optional accessory under the
/// detail. The day list and the week view use this row, so both read the same.
struct TimelineLine<Accessory: View>: View {
    /// All-day events use the full row. Timed entries share a time column at standard sizes.
    let time: String
    let endTime: String?
    let title: String
    let detail: String
    let color: Color
    /// The entry runs now: the colour bar is wider (PL3c).
    let isRunning: Bool
    /// The bell behind the detail line of an entry with a reminder of its own; `nil` without one.
    let reminderMark: EventReminderMark?
    let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Width of the time column; it grows with the text size so "10:00" keeps one line up to the largest standard sizes.
    @ScaledMetric(relativeTo: .caption) private var timeColumnWidth: CGFloat = 48

    init(time: String, endTime: String? = nil, title: String, detail: String, color: Color, isRunning: Bool = false,
         reminderMark: EventReminderMark? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.time = time
        self.endTime = endTime
        self.reminderMark = reminderMark
        self.title = title
        self.detail = detail
        self.color = color
        self.isRunning = isRunning
        self.accessory = accessory()
    }

    /// At accessibility sizes the time moves above the title: a column of fixed width would break "10:00" into one character per
    /// line, and one that fits it would leave the title almost no width.
    private var stacksTime: Bool { typeSize.isAccessibilitySize && !time.isEmpty }

    private var times: some View {
        VStack(alignment: .leading, spacing: 2) {
            WrappingTextLabel(text: time, style: .caption1, color: UIColor(Color.secondaryText),
                              compact: true, digitWeight: .regular)
            if let endTime {
                if !stacksTime { Spacer(minLength: 0) }
                let spokenEnd = String(localized: "bis \(endTime)")
                WrappingTextLabel(text: endTime, style: .caption1,
                                  color: UIColor(Color.secondaryText), identifier: "planning.timeline.end",
                                  compact: true, digitWeight: .regular, spokenText: spokenEnd)
            }
        }
    }

    private var layout: AnyLayout {
        // Keep the same time label when moving it above the event. Replacing the label
        // during a size change loses its accessibility focus in a scrolled list.
        if stacksTime {
            return AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
        } else if endTime != nil && !time.isEmpty {
            return AnyLayout(TimelineColumns(clockWidth: timeColumnWidth))
        } else {
            return AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        }
    }

    var body: some View {
        let stripe: CGFloat = isRunning ? 6 : 4
        let leading = stacksTime || time.isEmpty ? 0 : timeColumnWidth + 10
        layout {
            if !time.isEmpty {
                times
                    .frame(width: stacksTime ? nil : timeColumnWidth, alignment: .leading)
                    .padding(.leading, stacksTime ? stripe + 10 : 0)
            }
            VStack(alignment: .leading, spacing: 2) {
                WrappingTextLabel(text: title)
                if !detail.isEmpty || reminderMark != nil { detailLine }
                accessory
            }
            .padding(.leading, stripe + 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2).fill(color)
                .frame(width: stripe).padding(.leading, leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// The detail, and behind it the bell with the number of reminders. The detail wraps; the bell keeps its size and stays on the
    /// first line. The row is one element for VoiceOver, so the text of the bell ("1 Erinnerung") is read after the detail.
    private var detailLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if !detail.isEmpty {
                WrappingTextLabel(text: detail, style: .caption1, color: UIColor(Color.secondaryText), compact: true)
            }
            if let reminderMark {
                if !detail.isEmpty { Text(verbatim: "·").accessibilityHidden(true) }
                EventReminderMarkView(mark: reminderMark, showsCount: true)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondaryText)
    }
}

/// Measure the natural height of both columns before stretching the clock to the taller one.
/// The list proposes an unspecified height, so a spacer alone cannot reach the bottom of a wrapped row.
private struct TimelineColumns: Layout {
    let clockWidth: CGFloat
    private var inset: CGFloat { clockWidth + 10 }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let clock = subviews[0].sizeThatFits(.unspecified)
        let content = subviews[1].sizeThatFits(
            ProposedViewSize(width: proposal.width.map { max(0, $0 - inset) }, height: nil))
        return CGSize(width: inset + content.width, height: max(clock.height, content.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(width: clockWidth, height: bounds.height))
        subviews[1].place(at: CGPoint(x: bounds.minX + inset, y: bounds.minY),
                          proposal: ProposedViewSize(width: max(0, bounds.width - inset), height: nil))
    }
}

extension View {
    /// Align native separators to the card insets, even for rows whose first text follows a clock or icon.
    func planningListRow() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
            .listRowInsets(.horizontal, 16)
    }
}

extension CalendarEvent {
    func timelineEnd(calendar: Calendar) -> String? {
        guard !isAllDay, end > start else { return nil }
        return DateText.time(end, calendar: calendar)
    }
}

extension TimelineLine where Accessory == EmptyView {
    /// Share the same full-width title and availability detail in both period views and while paging.
    init(allDay event: CalendarEvent, source: String? = nil, reminderMark: EventReminderMark? = nil) {
        var detail = event.isBusy ? [String(localized: "Ganztägig")] : [String(localized: "Ganztägig"), String(localized: "Frei")]
        if let source { detail.append(source) }
        self.init(time: "", title: event.title, detail: detail.joined(separator: " · "),
                  color: event.isBusy ? .blue : .gray, reminderMark: reminderMark) { EmptyView() }
    }

    init(time: String, title: String, detail: String, color: Color, isRunning: Bool = false, reminderMark: EventReminderMark? = nil) {
        self.init(time: time, title: title, detail: detail, color: color,
                  isRunning: isRunning, reminderMark: reminderMark) { EmptyView() }
    }
}

/// The trips of an entry under its detail line: "Los 15:05 · 25 min" with the way there, "25 min nach Hause" for the way
/// back, and the capsule "10 min zu früh" behind a trip that starts before the previous event ends. In the day list the
/// trips are rows of their own (`TravelRow`); the week keeps one row per entry and shows them compactly here.
struct TimelineTrips: View {
    let trips: [TravelSegment]
    let transport: TravelTransport
    let day: PlanDay
    let calendar: Calendar

    var body: some View {
        ForEach(trips) { trip in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label(TravelText.gridText(trip, departure: clock(trip.range.lowerBound)), systemImage: TravelText.symbol(trip.transport ?? transport))
                    .font(.caption).foregroundStyle(.secondaryText)
                    .accessibilityLabel(TravelText.accessibilityLabel(trip, transport: trip.transport ?? transport))
                if trip.isTight { TravelWarningCapsule(minutes: trip.overlapMinutes) }
            }
        }
    }

    private func clock(_ minutes: Int) -> String {
        DateText.time(elapsedMinutes: minutes, on: day, calendar: calendar)
    }
}

/// An event as a row of the day list and the week: button to its sheet, with the marks of deadlines and preparation.
struct EventEntryRow: View {
    let model: PlanningModel
    let plan: DayPlan
    let event: CalendarEvent
    let marks: DayPageExtras
    /// The trips shown under the event (week); the day list has rows of their own for them.
    var trips: [TravelSegment] = []
    let onOpen: () -> Void

    var body: some View {
        let isDeadline = marks.deadlineEventIDs.contains(event.id)
        let remaining = model.runningRemaining(of: event, on: plan.day)
        Button(action: onOpen) {
            TimelineLine(time: DateText.time(event.start, calendar: model.calendar),
                         endTime: event.timelineEnd(calendar: model.calendar), title: (isDeadline ? "⚑ " : "") + event.title,
                         detail: detail(remaining: remaining),
                         color: isDeadline ? .red : (event.isBusy ? .blue : .gray), isRunning: remaining != nil,
                         reminderMark: model.reminderMark(for: event, taskID: nil)) {
                CalendarCopyCaption(source: plan.copySources[event.id])
                TimelineTrips(trips: trips, transport: model.settings.travelTransport, day: plan.day, calendar: model.calendar)
            }
        }
        .foregroundStyle(.primary)
    }

    private func detail(remaining: Int?) -> String {
        var parts: [String] = []
        if let remaining { parts.append(NowText.runningDetail(remainingMinutes: remaining)) }
        if !event.isBusy { parts.append(String(localized: "Frei")) }
        if !event.mergedCalendarIDs.isEmpty { parts.append(String(localized: "\(event.mergedCalendarIDs.count + 1) Kalender")) }
        let text = DeadlineText(calendar: model.calendar)
        if marks.deadlineEventIDs.contains(event.id) {
            parts.append(text.timelineMark(isMarked: !model.isInDeadlineCalendar(event)))
        }
        if let target = marks.preparationTargets[event.id] {
            parts.append(text.preparationMark(target, today: model.today))
        }
        return parts.joined(separator: " · ")
    }
}

/// A time block of a task as a row of the day list and the week, with the focus button of the block that is next (FO4b).
struct BlockEntryRow: View {
    let model: PlanningModel
    let plan: DayPlan
    let event: CalendarEvent
    let taskID: TaskID
    let marks: DayPageExtras
    var trips: [TravelSegment] = []
    let onOpen: () -> Void

    var body: some View {
        let remaining = model.runningRemaining(of: event, on: plan.day)
        let trimmed = marks.trimmedBlocks[event.id]
        HStack(spacing: 8) {
            Button(action: onOpen) {
                TimelineLine(time: DateText.time(event.start, calendar: model.calendar),
                             endTime: event.timelineEnd(calendar: model.calendar),
                             title: (trimmed != nil ? "✓ " : "")
                                 + (plan.day == model.today && model.focusTaskIDs.contains(taskID) ? "★ " : "") + event.title,
                             detail: trimmed.map { FocusTimerText.trimDetail($0) } ?? runningOrPlannedDetail(remaining: remaining),
                             color: .green, isRunning: remaining != nil,
                             reminderMark: model.reminderMark(for: event, taskID: taskID)) {
                    CalendarCopyCaption(source: plan.copySources[event.id])
                    TimelineTrips(trips: trips, transport: model.settings.travelTransport, day: plan.day, calendar: model.calendar)
                }
            }
            .foregroundStyle(.primary)
            // The button of the focus (FO4b) next to the row, not inside its button.
            if model.focusBlockID(in: plan) == event.id { FocusPlanButton(event: event, model: model) }
        }
    }

    private func runningOrPlannedDetail(remaining: Int?) -> String {
        (remaining.map { NowText.runningDetail(remainingMinutes: $0) }
            ?? CapacityText.duration(Int(event.end.timeIntervalSince(event.start) / 60))) + " · "
            + (model.canEditAsBlock(event) ? String(localized: "Zeitblock") : String(localized: "verknüpft"))
    }
}

struct CalendarCopyCaption: View {
    let source: String?

    var body: some View {
        if let source {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "calendar").font(.caption).foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
                WrappingTextLabel(text: source, style: .caption1, color: UIColor(Color.secondaryText), compact: true)
            }
        }
    }
}
