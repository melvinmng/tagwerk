import SwiftUI
import TagwerkCore

/// What the day shows at a time: a calendar event (a Tagwerk block when linked) or the lunch break.
enum DayEntry: Identifiable, Equatable {
    case event(CalendarEvent, TaskID?)
    case lunch(day: PlanDay, range: Range<Int>)

    var id: String {
        switch self {
        case .event(let event, _): event.id
        case .lunch: "lunch"
        }
    }

    /// The calendar event of an event entry; `nil` for the lunch break.
    var calendarEvent: CalendarEvent? {
        if case .event(let event, _) = self { return event }
        return nil
    }
}

/// Rebuilds its content once a minute, so what depends on the clock (running entries, the "now" line) stays current. The
/// preview of a neighbour page has no timer: it is not interactive and stands still for a moment (#310).
struct MinuteTimeline<Content: View>: View {
    @Environment(\.isPagePreview) private var isPreview
    /// Gets the tick of the timer.
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if isPreview {
            content(.now)
        } else {
            TimelineView(.everyMinute) { context in content(context.date) }
        }
    }
}

/// A finished change in the canvas, handed to the screen to write (and to ask for a series span first).
struct CanvasCommit: Equatable {
    let entry: DayEntry
    let range: Range<Int>
    var dayOffset = 0
    /// A move shifts both actual endpoints. Only a resize replaces the range.
    var minuteOffset: Int?
}

/// To-scale hour grid of one day (design §13.15 G1, S1, D1). Entries follow the finger without rounding;
/// only the target line and its time snap to 15 minutes, with a haptic tick per step. Writing happens once
/// on release; until the model has reloaded, the entry stays at its new place.
struct TimelineCanvas: View {
    let model: PlanningModel
    let plan: DayPlan
    let entries: [DayEntry]
    /// Selection mode for "Frei" (F1): taps toggle events instead of opening them.
    let selectingIDs: Set<String>?
    /// A task dragged from the "Ohne Uhrzeit" bar: its preview start in minutes and length.
    let taskPreview: (title: String, startMinutes: Int, minutes: Int)?
    let onTap: (DayEntry) -> Void
    let onToggleSelection: (CalendarEvent) -> Void
    let onCommit: (CanvasCommit) -> Void
    @Binding var isDragging: Bool
    @Binding var eventDrag: EventDayDrag?
    var clearToken: Int = 0
    var viewport: CGRect = .zero
    /// The recognizer can retain the callback from the beginning of a hold. Read the
    /// live frame on release, even if the finger stayed still while the grid scrolled.
    var gridGeometry: DayGridGeometry?
    private var stripTop: CGFloat { viewport.minY - (gridGeometry?.canvasFrame.minY ?? 0) }
    /// Only the read-only destination canvas shows a projected copy of the held event.
    var destination: EventDayDrag?

    static let hourHeight = TimelineGridMetrics.hourHeight
    static let lineInset: CGFloat = 8
    /// Width of the hour label column; grows with the text size (capped), so "08:00" is not squeezed at large sizes.
    @ScaledMetric(relativeTo: .caption2) private var scaledLabelWidth: CGFloat = TimelineGridMetrics.hourLabelWidth
    @ScaledMetric(relativeTo: .caption2) private var hourFontSize: CGFloat = 11
    private var labelWidth: CGFloat { min(scaledLabelWidth, TimelineGridMetrics.hourLabelWidthLimit) }

    /// Narrowest a column of overlapping entries may get before the group becomes one block (about six characters of
    /// the title font; grows with the text size, BF1c).
    @ScaledMetric(relativeTo: .caption) private var minimumColumnWidth: CGFloat = TimelineGridMetrics.minimumColumnWidth
    /// Below this column width the focus button shows only its symbol and the text of a cut block its short form.
    private static let narrowColumnWidth: CGFloat = 150

    @Environment(AppEnvironment.self) private var environment
    /// Set in the preview of a neighbour page: the marks of its events.
    @Environment(\.dayPageExtras) private var pageExtras
    @Environment(\.isPagePreview) private var isPreview
    /// Opens the sheet "Fahrzeit" of an event; set by the day view (PL11b).
    @Environment(\.editTravel) private var editTravel
    @State private var openSuggestion: PlanSuggestion?
    @State private var editingTask: TaskItem?
    @State private var selectedID: String?
    /// When the hold selected an entry; the release of that hold must not count as a tap.
    @State private var selectedAt = Date.distantPast
    @State private var session: Session?
    /// The entry whose resize grip is touched. A gesture state, so the system resets it when the touch ends or is
    /// cancelled; a cancelled drag never calls `onEnded` and would leave `session` (and the scroll lock) set (#304).
    @GestureState private var resizingEntryID: String?
    /// The hold-and-drag on an entry (UIKit recognizer, SR1 path B).
    @State private var hold = HoldMoveState()
    @State private var pending: [String: Range<Int>] = [:]
    /// The collapsed group whose list is open.
    @State private var openGroup: CollapsedGroup?

    @State private var newEventPreview: Range<Int>?
    @State private var newEvent: GridEvent?

    private struct GridEvent: Identifiable {
        let id = UUID()
        let day: PlanDay
        let range: Range<Int>
    }

    private enum Mode { case move, start, end }

    private struct Session: Equatable {
        let id: String
        let mode: Mode
        let original: Range<Int>
        var delta: CGFloat
        var canSpanMidnight = false
    }

    var body: some View {
        // One timer for the whole canvas (none in the preview of a neighbour page): the entries, the groups and the "now" line
        // are rebuilt once a minute, so a running entry changes its state on time (PL2b) without a timer per entry (#310).
        MinuteTimeline { minute in grid(minute: minute) }
            .frame(height: height(shownRange.count) + Self.lineInset)
            .sensoryFeedback(.selection, trigger: snapLine) { _, _ in eventDrag?.page == nil }
            .sensoryFeedback(.impact(weight: .light), trigger: selectedID) { _, new in new != nil }
            .onChange(of: plan) { _, _ in pending.removeAll() }
            .onChange(of: clearToken) { _, _ in pending.removeAll() }
            .onChange(of: entries) { _, new in
                if let id = session?.id, !new.contains(where: { $0.id == id }) {
                    stopDaySelection()
                    hold.end()
                    session = nil
                    isDragging = false
                }
            }
            .sensoryFeedback(.selection, trigger: newEventPreview?.lowerBound)
            .onChange(of: plan.day) { _, _ in
                newEventPreview = nil
                selectedID = nil
                stopDaySelection()
                hold.end()
                session = nil
            }
            .onDisappear {
                newEventPreview = nil
                stopDaySelection()
                hold.end()
                session = nil
                isDragging = false
            }
            .sheet(item: $newEvent) { event in
                NewEventSheet(model: model, day: event.day, gridRange: event.range)
            }
            .sheet(item: $openGroup) { group in
                CollapsedGroupList(rows: group.rows) { entry in
                    // No sheet over a sheet: the list closes first, the entry opens afterwards.
                    openGroup = nil
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        onTap(entry)
                    }
                }
                .modifier(UITestAppearance())
            }
            .sheet(item: $openSuggestion) { suggestion in SuggestionSheet(suggestion: suggestion).modifier(UITestAppearance()) }
            .sheet(item: $editingTask) { TaskEditorSheet(task: $0) }
            // Scrolling stops as soon as an entry is held, not only once it moves (SR1).
            .onChange(of: hold.blocksScroll || session != nil || newEventPreview != nil) { _, dragging in isDragging = dragging }
            // A resize that the system cancelled (no `onEnded`) is dropped here; the hold-and-drag has its own cancelled callback.
            .onChange(of: resizingEntryID) { old, new in
                if new == nil, let old, let current = session, current.id == old, current.mode != .move { session = nil }
            }
    }

    /// The grid of one minute: `minute` is the tick of the timer, it makes the "now" line move.
    @ViewBuilder
    private func grid(minute: Date) -> some View {
        let shown = shownRange
        GeometryReader { geometry in
            let width = TimelineGridMetrics.entriesWidth(gridWidth: geometry.size.width, scaledLabelWidth: scaledLabelWidth)
            let ranges = entries.map(displayRange)
            // The columns also reserve the room of the travel attachments, so a trip that starts before the previous event
            // ends sits beside it instead of behind it (PL10b).
            let columns = TimelineColumn.positions(for: layoutRanges(ranges))
            // Overlapping entries whose columns would be too narrow become one block each (BF1c); never while choosing "Frei".
            let groups = collapsedGroups(ranges: ranges, columns: columns, width: width)
            let collapsed = Set(groups.flatMap { $0 })
            ZStack(alignment: .topLeading) {
                hourLines(shown)
                    .contentShape(Rectangle())
                    .onTapGesture { selectedID = nil }
                    .gesture(HoldToMoveRecognizer(isEnabled: !isPreview && selectingIDs == nil && taskPreview == nil,
                                                  useCanvasCoordinates: true, onEvent: handleNewEvent))
                if let hold = model.experiments.buffer(on: plan.day) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.accentColor.opacity(0.08))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        }
                        .overlay(alignment: .leading) {
                            Label("Intern frei gehalten", systemImage: "pause.circle")
                                .font(.caption.weight(.medium)).padding(.horizontal, 6)
                                .dynamicTypeSize(...DynamicTypeSize.large)
                                .lineLimit(1)
                        }
                        .frame(width: width, height: height(hold.count))
                        .offset(x: labelWidth + TimelineGridMetrics.labelGap, y: y(hold.lowerBound, shown))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if let line = snapLine {
                    snapIndicator(minutes: line, shown: shown, width: geometry.size.width)
                }
                // The travel time is an attachment to its event, flush above it (the way home: below), in the column of the
                // event (#168, PL8b).
                ForEach(plan.travel) { segment in
                    if let index = entries.firstIndex(where: { $0.id == segment.eventID }) {
                        // Behind a collapsed group the travel time takes the full width.
                        let column = collapsed.contains(index) ? TimelineColumn.full : columns[index]
                        let columnWidth = column.width(in: width)
                        let attachmentHeight = max(14, height(segment.range.count))
                        // The tappable area is at least 28 pt high and grows away from the event, never over it.
                        let hitHeight = max(28, attachmentHeight)
                        let isReturn = segment.direction == .returnHome
                        let top = isReturn ? segment.range.lowerBound : segment.range.upperBound
                        let event = entries[index].calendarEvent
                        TravelSegmentView(segment: segment, transport: segment.transport ?? model.settings.travelTransport,
                                          color: EntryStyle(entry: entries[index], model: model, extras: pageExtras).color,
                                          departure: clock(segment.range.lowerBound), visualHeight: attachmentHeight,
                                          hitHeight: hitHeight,
                                          menu: editTravel.flatMap { edit in
                                              event.map { event in TravelMenuContext(event: event, model: model) { edit(event) } }
                                          })
                            .frame(width: TimelineGridMetrics.blockWidth(columnWidth), height: hitHeight)
                            .offset(x: labelWidth + TimelineGridMetrics.labelGap + column.offset(in: width),
                                    y: isReturn ? y(top, shown) : y(top, shown) - hitHeight)
                            // Above the entries: a neighbour with wider columns must not cover the capsule. A selected or moved
                            // entry (zIndex 1 and 2) stays above it.
                            .zIndex(0.5)
                            // A selection of events ("Frei") only takes taps on entries.
                            .allowsHitTesting(selectingIDs == nil && !isPreview)
                    }
                }
                ForEach(groups, id: \.self) { group in
                    collapsedBlock(group, ranges: ranges, shown: shown, width: width)
                }
                ForEach(Array(entries.enumerated()).filter { !collapsed.contains($0.offset) }, id: \.element.id) { index, entry in
                    let range = liveRange(entry)
                    let columnWidth = columns[index].width(in: width)
                    let visibleMinutes = min(shown.upperBound, range.upperBound) - range.lowerBound
                    let entryHeight = max(TimelineGridMetrics.quarterHourHeight, height(visibleMinutes))
                    entryContent(entry, range: range, columnWidth: TimelineGridMetrics.blockWidth(columnWidth), entryHeight: entryHeight)
                        .frame(width: TimelineGridMetrics.blockWidth(columnWidth), height: entryHeight)
                        .offset(x: labelWidth + TimelineGridMetrics.labelGap + columns[index].offset(in: width), y: y(range.lowerBound, shown))
                        .zIndex(layer(of: entry))
                }
                // Mockup AR1: the added time of a suggested longer day, outlined in blue.
                ForEach(extensionRanges, id: \.lowerBound) { range in
                    Rectangle()
                        .fill(Color.assistantAccent.opacity(0.10))
                        .overlay { Rectangle().strokeBorder(Color.assistantAccent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])) }
                        .frame(width: width, height: height(range.count))
                        .offset(x: labelWidth + TimelineGridMetrics.labelGap, y: y(range.lowerBound, shown))
                        .allowsHitTesting(false)
                }
                // Mockup VA1: where a changed suggestion was, faded, until the next change.
                ForEach(changedFrom, id: \.id) { suggestion in
                    if let start = suggestion.previousPosition?.startMinutes, let minutes = suggestion.previousPosition?.minutes {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(Color.assistantAccent.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            .frame(width: TimelineGridMetrics.blockWidth(width), height: max(22, height(minutes)))
                            .offset(x: labelWidth + TimelineGridMetrics.labelGap, y: y(start, shown))
                            .allowsHitTesting(false)
                    }
                }
                ForEach(blockSuggestions) { suggestion in
                    let range = Self.range(of: suggestion)
                    let slot = SuggestionText.placement(suggestion, includeDay: false, calendar: model.calendar)
                    SuggestionBlock(suggestion: suggestion, timeText: slot ?? timeText(range),
                                    acceptEnabled: !SuggestionText.isWaiting(suggestion, planning: model),
                                    onOpen: { if !environment.voiceMode.isRunning { openSuggestion = suggestion } },
                                    onAccept: { Task { await environment.acceptSuggestion(suggestion) } },
                                    onDismiss: { Task { await environment.dismissSuggestion(suggestion) } },
                                    onOpenTask: model.taskList.items.first { $0.id.key == suggestion.taskKey }.map { task in
                                        { editingTask = task }
                                    })
                        .frame(width: TimelineGridMetrics.blockWidth(width), height: max(22, height(range.count)))
                        .offset(x: labelWidth + TimelineGridMetrics.labelGap, y: y(range.lowerBound, shown))
                        .zIndex(0.5)
                }
                if let preview = taskPreview {
                    previewBlock(preview, shown: shown, width: width)
                }
                if let range = newEventPreview {
                    Text(verbatim: timeText(range))
                        .font(.caption.bold().monospacedDigit())
                        .padding(.horizontal, 6)
                        .frame(width: TimelineGridMetrics.blockWidth(width), height: max(22, height(range.count)), alignment: .topLeading)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
                        .background(Color.accentColor.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 2))
                        .offset(x: labelWidth + TimelineGridMetrics.labelGap, y: y(range.lowerBound, shown))
                        .allowsHitTesting(false)
                        .zIndex(4)
                }
                NowLine(model: model, minute: minute, day: plan.day, shown: shown, labelWidth: labelWidth, width: geometry.size.width)
                    .zIndex(3)
            }
            .coordinateSpace(.named("canvas"))
        }
    }

    // Only the background receives the hold. Entries above it keep their own move and resize gestures.
    private func handleNewEvent(_ event: HoldToMoveRecognizer.Event) {
        switch event {
        case .began(let point):
            selectedID = nil
            newEventPreview = eventRange(atY: point.y, duration: model.settings.defaultEventMinutes)
        case .changed(let point):
            guard let preview = newEventPreview else { return }
            newEventPreview = eventRange(atY: point.y, duration: preview.count)
        case .ended:
            guard let preview = newEventPreview else { return }
            newEventPreview = nil
            newEvent = GridEvent(day: plan.day, range: preview)
        case .cancelled:
            newEventPreview = nil
        }
    }

    private func eventRange(atY y: CGFloat, duration: Int) -> Range<Int> {
        let shown = shownRange
        let start = min(shown.upperBound - 15, max(shown.lowerBound, snapped(minutes: Self.minutes(atY: y))))
        return start..<(start + duration)
    }

    private var dayLength: Int { plan.day.dayLengthMinutes(in: model.calendar) }

    /// Elapsed minutes between local midnights, including short and long DST days.
    var shownRange: Range<Int> { 0..<dayLength }

    /// Open AI time-block suggestions of the day (mockup W1).
    private var blockSuggestions: [PlanSuggestion] {
        plan.suggestions.filter { $0.kind == .block && $0.startMinutes != nil }
    }

    /// Suggestions an answer moved within this day: their old place is drawn faded.
    private var changedFrom: [PlanSuggestion] {
        blockSuggestions.filter { $0.previousPosition?.kind == .block && $0.previousPosition?.day == plan.day
            && $0.previousPosition?.startMinutes != $0.startMinutes }
    }

    /// Time a pending longer day would add, outside today's working hours.
    private var extensionRanges: [Range<Int>] {
        guard let change = plan.suggestions.first(where: { $0.kind == .dayChange }),
              let start = change.startMinutes, let end = change.endMinutes else { return [] }
        guard let hours = model.workHours(on: plan.day), hours.minutes > 0 else { return [start..<end] }
        var ranges: [Range<Int>] = []
        if start < hours.startMinutes { ranges.append(start..<hours.startMinutes) }
        if end > hours.endMinutes { ranges.append(hours.endMinutes..<end) }
        return ranges
    }

    static func range(of suggestion: PlanSuggestion) -> Range<Int> {
        let start = suggestion.startMinutes ?? 0
        return start..<(start + max(15, suggestion.minutes ?? 15))
    }

    /// Minutes for a y position in the canvas (used for drops from the "Ohne Uhrzeit" bar).
    static func minutes(atY y: CGFloat) -> Int {
        Int((y - lineInset) / hourHeight * 60)
    }

    /// The ranges the columns are computed from: each entry widened by its travel attachment (before it for the way
    /// there, after it for the way home). Without travel time they are the plain ranges.
    private func layoutRanges(_ ranges: [Range<Int>]) -> [Range<Int>] {
        var result = ranges
        for segment in plan.travel {
            guard let index = entries.firstIndex(where: { $0.id == segment.eventID }) else { continue }
            result[index] = min(result[index].lowerBound, segment.range.lowerBound)..<max(result[index].upperBound, segment.range.upperBound)
        }
        return result
    }

    // MARK: Collapsed groups (BF1c)

    /// The groups of entries (indices) that become one block: they overlap, need more than one column and a column would be
    /// narrower than `minimumColumnWidth`. A group is never made of one entry.
    private func collapsedGroups(ranges: [Range<Int>], columns: [TimelineColumn], width: CGFloat) -> [[Int]] {
        guard selectingIDs == nil else { return [] }
        return TagwerkCore.overlapGroups(for: ranges).filter { group in
            if let destination, group.contains(where: { entries[$0].id == destination.entry.id }) { return false }
            let columnCount = group.map { columns[$0].count }.max() ?? 1
            return group.count > 1 && GridCollapse.collapses(columnCount: columnCount, availableWidth: Double(width),
                                                            minimumColumnWidth: Double(minimumColumnWidth))
        }
    }

    /// The block of one collapsed group over its whole time span; its running state follows the minute.
    private func collapsedBlock(_ group: [Int], ranges: [Range<Int>], shown: Range<Int>, width: CGFloat) -> some View {
        let members = group.map { entries[$0] }
        let span = (group.map { ranges[$0].lowerBound }.min() ?? 0)..<(group.map { ranges[$0].upperBound }.max() ?? 0)
        let marks = pageExtras ?? model.currentExtras
        let hasDeadline = members.contains { member in
            if case .event(let event, _) = member { return marks.deadlineEventIDs.contains(event.id) }
            return false
        }
        let rows = zip(members, group).map { member, index in
            let style = EntryStyle(entry: member, model: model, extras: pageExtras)
            let source = plan.copySources[member.id].map { " · " + $0 } ?? ""
            return CollapsedGroupRow(entry: member, time: timeText(for: member, range: ranges[index]), title: style.title, suffix: source + style.suffix,
                                     color: style.isFree ? .secondary : style.color, reminderMark: style.reminderMark)
        }
        let groupHeight = max(TimelineGridMetrics.quarterHourHeight, height(span.count))
        return CollapsedGroupBlock(count: members.count, timeText: timeText(span), startText: clock(span.lowerBound),
                                   endText: clock(span.upperBound), titles: rows.map(\.title), hasDeadline: hasDeadline,
                                   isRunning: members.contains { runningRemaining($0) != nil },
                                   height: groupHeight) {
            openGroup = CollapsedGroup(rows: rows)
        }
        .frame(width: TimelineGridMetrics.blockWidth(width), height: groupHeight)
        .offset(x: labelWidth + TimelineGridMetrics.labelGap, y: y(span.lowerBound, shown))
    }

    // MARK: Entries

    private func layer(of entry: DayEntry) -> Double {
        if destination?.entry.id == entry.id { return 4 }
        if session?.id == entry.id { return 2 }
        return selectedID == entry.id ? 1 : 0
    }

    /// Minutes left when the entry is running now (a break and calendar events, also time blocks; never all-day).
    private func runningRemaining(_ entry: DayEntry) -> Int? {
        switch entry {
        case .lunch(_, let range): model.runningRemaining(range: range, on: plan.day)
        case .event(let event, _): model.runningRemaining(of: event, on: plan.day)
        }
    }

    @ViewBuilder
    private func entryContent(_ entry: DayEntry, range: Range<Int>, columnWidth: CGFloat, entryHeight: CGFloat) -> some View {
        let style = EntryStyle(entry: entry, model: model, extras: pageExtras)
        // A block that ended early says so in its title and its time line (FO15b).
        let trimmed = entry.calendarEvent.flatMap { (pageExtras ?? model.currentExtras).trimmedBlocks[$0.id] }
        // The button of the focus (FO4b): on the running block or the next one, not while choosing "Frei" or in a preview.
        let focusEvent = entry.calendarEvent.flatMap { event in
            selectingIDs == nil && !isPreview && model.focusBlockID(in: plan) == event.id ? event : nil
        }
        let narrow = columnWidth < Self.narrowColumnWidth
        let isMoving = destination?.entry.id == entry.id
        let isSelected = selectedID == entry.id || isMoving
        let remaining = isMoving || session?.id == entry.id || pending[entry.id] != nil ? nil : runningRemaining(entry)
        let interval = timeText(for: entry, range: range)
        let isPicked = { if case .event(let event, _) = entry { selectingIDs?.contains(event.id) == true } else { false } }()
        let detail = trimmed.map { FocusTimerText.trimDetail($0, short: narrow) }
            ?? remaining.map { NowText.runningDetail(remainingMinutes: $0) } ?? interval
        let spoken = trimmed.map { FocusTimerText.trimDetail($0) }
            ?? remaining.map { NowText.runningAccessibility(remainingMinutes: $0) } ?? interval
        let focusInset: CGFloat = focusEvent == nil ? 0 : (narrow ? FocusPlanButton.minimumSize.width : 62)
        ZStack {
            TimelineEntryLabel(title: (trimmed == nil ? "" : "✓ ") + style.title, mark: style.reminderMark, picked: isPicked,
                               detail: detail, source: plan.copySources[entry.id], suffix: style.suffix,
                               spokenDetail: spoken + style.suffix,
                               startTime: trimmed == nil && remaining == nil ? clock(range.lowerBound) : nil,
                               remainingMinutes: trimmed == nil ? remaining : nil,
                               height: entryHeight, width: max(0, columnWidth - focusInset))
            .padding(.trailing, focusInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // Separate adjoining events of the same colour without reducing the tap target or shifting the time axis.
            .background {
                RoundedRectangle(cornerRadius: 7)
                    .fill(style.color.opacity(style.isFree ? 0.08 : 0.24))
                    .padding(.bottom, 1)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    // The selection keeps priority; a running entry has the same 2-pt frame in its colour (PL2b).
                    .strokeBorder(isSelected || remaining != nil ? style.color : (style.isFree ? Color.secondary : .clear),
                                  style: StrokeStyle(lineWidth: isSelected || remaining != nil ? 2 : 1,
                                                     dash: style.isFree && !isSelected && remaining == nil ? [4, 3] : []))
            }
            .overlay(alignment: .leading) {
                Rectangle().fill(style.isFree ? Color.secondary : style.color).frame(width: 3)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 7))
                    .padding(.bottom, 1)
            }
            .opacity(selectingIDs != nil && !style.isSelectable ? 0.45 : 1)
            .contentShape(Rectangle())
            .onTapGesture { tap(entry) }
            .gesture(HoldToMoveRecognizer(isEnabled: !isPreview && selectingIDs == nil && style.canMove,
                                          onEvent: { handleHold($0, entry: entry) }))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(style.canMove ? "Halten, dann ziehen zum Verschieben" : "")

            if isSelected && style.canMove && !isMoving {
                VStack {
                    grip(entry, mode: .start, color: style.color, alignment: .trailing, label: String(localized: "Beginn ändern"))
                        .offset(y: -8)
                    Spacer()
                    grip(entry, mode: .end, color: style.color, alignment: .leading, label: String(localized: "Ende ändern"))
                        .offset(y: 8)
                }
            }
        }
        // A sibling of the card, not a part of it: the card is one element for VoiceOver and takes the tap and the hold.
        .overlay(alignment: .topTrailing) {
            if let focusEvent {
                FocusPlanButton(event: focusEvent, model: model, iconOnly: narrow)
            }
        }
    }

    private func tap(_ entry: DayEntry) {
        if selectingIDs != nil {
            if case .event(let event, _) = entry, EntryStyle(entry: entry, model: model).isSelectable { onToggleSelection(event) }
            return
        }
        if selectedID != nil, selectedID != entry.id { selectedID = nil; return }
        if selectedID == entry.id, Date.now.timeIntervalSince(selectedAt) < 0.8 { return }
        onTap(entry)
    }

    private func stopDaySelection() {
        eventDrag?.cancel()
        eventDrag = nil
    }

    /// Hold 0.3 s to select (grips appear) and block scrolling; keep holding and move to drag (SR1, path B).
    private func handleHold(_ event: HoldToMoveRecognizer.Event, entry: DayEntry) {
        switch event {
        case .began(let point):
            hold.begin(at: point, gridOffset: stripTop)
            // The release of this hold must not count as a tap.
            if selectedID != entry.id { selectedAt = .now }
            selectedID = entry.id
        case .changed(let point):
            guard hold.blocksScroll else { return }
            let edge = hold.move(to: point, in: viewport, stripWidth: viewport.width - 2 * EventDayDrag.stripInset)
            if session == nil {
                let canSpanMidnight = entry.calendarEvent.map { !model.canEditAsBlock($0) } ?? false
                session = Session(id: entry.id, mode: .move, original: displayRange(entry), delta: 0,
                                  canSpanMidnight: canSpanMidnight)
            }
            if let session, session.id == entry.id, entry.calendarEvent != nil {
                if eventDrag == nil {
                    eventDrag = EventDayDrag(model: model, entry: entry, origin: plan.day, original: session.original,
                                             startY: y(session.original.lowerBound, shownRange) - stripTop,
                                             viewportHeight: viewport.height)
                }
                if let drag = eventDrag {
                    drag.track(edge, sourceScroll: hold.translation(gridOffset: stripTop) - hold.delta)
                    drag.delta = drag.choosingDay ? 0 : hold.delta
                }
            }
        case .ended:
            finishSession(entry)
            hold.end()
        case .cancelled:
            guard hold.blocksScroll, selectedID == entry.id else { return }
            stopDaySelection()
            hold.end()
            if session?.id == entry.id { session = nil }
        }
    }

    private func grip(_ entry: DayEntry, mode: Mode, color: Color, alignment: Alignment, label: String) -> some View {
        Circle().fill(color).stroke(.background, lineWidth: 2).frame(width: 14, height: 14)
            .padding(7)
            .contentShape(Rectangle())
            .frame(maxWidth: .infinity, alignment: alignment)
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("canvas"))
                .updating($resizingEntryID) { _, state, _ in state = entry.id }
                .onChanged { drag in
                    if session == nil { session = Session(id: entry.id, mode: mode, original: displayRange(entry), delta: 0) }
                    session?.delta = drag.translation.height
                }
                .onEnded { _ in finishSession(entry) })
            .accessibilityLabel(label)
    }

    private func finishSession(_ entry: DayEntry) {
        guard let current = session, current.id == entry.id else { return }
        let target = snappedRange(current)
        session = nil
        if let drag = eventDrag, current.mode == .move {
            drag.release()
            if drag.page != nil {
                onCommit(CanvasCommit(entry: drag.entry, range: drag.targetRange, dayOffset: drag.offset,
                                      minuteOffset: drag.minuteOffset))
                return
            }
            eventDrag = nil
        }
        guard target != current.original else { return }
        withAnimation(.snappy(duration: 0.2)) { pending[entry.id] = target }
        let movingEvent = current.mode == .move && entry.calendarEvent != nil
        onCommit(CanvasCommit(entry: entry, range: target, dayOffset: 0,
                              minuteOffset: movingEvent ? target.lowerBound - current.original.lowerBound : nil))
    }

    // MARK: Geometry

    private func baseRange(_ entry: DayEntry) -> Range<Int> {
        switch entry {
        case .lunch(_, let range): return range
        case .event(let event, _):
            let dayStart = plan.day.startDate(in: model.calendar)
            let start = max(0, Int(event.start.timeIntervalSince(dayStart) / 60))
            return start..<max(start + 15, min(dayLength, Int(event.end.timeIntervalSince(dayStart) / 60)))
        }
    }

    private func displayRange(_ entry: DayEntry) -> Range<Int> {
        pending[entry.id] ?? baseRange(entry)
    }

    private func minuteDelta(_ session: Session) -> Int {
        let points = session.mode == .move ? (eventDrag?.choosingDay == true ? 0 : hold.translation(gridOffset: stripTop)) : session.delta
        return Int((points / Self.hourHeight * 60).rounded())
    }

    /// Unrounded position while dragging (follows the finger), else the stored range.
    private func liveRange(_ entry: DayEntry) -> Range<Int> {
        guard let session, session.id == entry.id else { return displayRange(entry) }
        return apply(minuteDelta(session), to: session)
    }

    private func apply(_ delta: Int, to session: Session) -> Range<Int> {
        let original = session.original
        let limit = dayLength
        switch session.mode {
        case .move:
            return TimelineGridMetrics.movedRange(original, by: delta, dayLength: limit, canSpanMidnight: session.canSpanMidnight)
        case .start:
            let start = min(max(0, original.lowerBound + delta), original.upperBound - 15)
            return start..<original.upperBound
        case .end:
            let end = max(min(limit, original.upperBound + delta), original.lowerBound + 15)
            return original.lowerBound..<end
        }
    }

    private func snappedRange(_ session: Session) -> Range<Int> {
        let delta = minuteDelta(session)
        if session.mode == .move {
            return apply(TimelineGridMetrics.snappedMoveDelta(from: session.original.lowerBound, by: delta), to: session)
        }
        return apply(snapped(minutes: delta), to: session)
    }

    /// Start (or end for the end grip) the dragged entry will snap to.
    private var snapLine: Int? {
        if let destination { return destination.targetRange.lowerBound }
        guard let session else { return nil }
        let range = snappedRange(session)
        return session.mode == .end ? range.upperBound : range.lowerBound
    }

    private func snapIndicator(minutes: Int, shown: Range<Int>, width: CGFloat) -> some View {
        HStack(spacing: NowTimeCapsule.lineSpacing) {
            // Same capsule as the "now" marker, so the time keeps its contrast on the dark grid as well.
            NowTimeCapsule(time: clock(minutes), width: labelWidth + NowTimeCapsule.columnOverhang)
            Rectangle().fill(.nowMarkerFill).frame(height: 1.5)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: width, height: 2 * Self.lineInset)
        .offset(y: y(minutes, shown) - Self.lineInset)
        .allowsHitTesting(false)
    }

    private func previewBlock(_ preview: (title: String, startMinutes: Int, minutes: Int), shown: Range<Int>, width: CGFloat) -> some View {
        let start = snapped(minutes: preview.startMinutes)
        return ZStack(alignment: .topLeading) {
            snapIndicator(minutes: start, shown: shown, width: width + labelWidth + TimelineGridMetrics.labelGap)
            VStack(alignment: .leading, spacing: 1) {
                Text(preview.title).font(.caption.weight(.semibold)).lineLimit(2)
                Text(timeText(start..<(start + preview.minutes))).font(.caption2).foregroundStyle(.secondaryText)
            }
            .padding(6)
            .frame(width: TimelineGridMetrics.blockWidth(width), height: max(18, height(preview.minutes)), alignment: .topLeading)
            .background(Color.green.opacity(0.3), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.green, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
            .offset(x: labelWidth + TimelineGridMetrics.labelGap, y: y(start, shown))
        }
        .allowsHitTesting(false)
    }

    private func hourLines(_ shown: Range<Int>) -> some View {
        let calendar = model.calendar
        let dayStart = plan.day.startDate(in: calendar)
        let shownStart = dayStart.addingTimeInterval(TimeInterval(shown.lowerBound * 60))
        let shownEnd = dayStart.addingTimeInterval(TimeInterval(shown.upperBound * 60))
        var dates: [Date] = []
        var cursor = shownStart
        while cursor < shownEnd {
            dates.append(cursor)
            guard let next = calendar.date(byAdding: .hour, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return VStack(spacing: 0) {
            ForEach(dates, id: \.self) { hourDate in
                HStack(alignment: .top, spacing: 6) {
                    let time = DateText.time(hourDate, calendar: calendar)
                    let font = TimelineGridMetrics.timeFont(time, preferredSize: hourFontSize, width: labelWidth, marker: false)
                    Text(verbatim: time)
                        .font(Font(font)).foregroundStyle(.primary)
                        .fixedSize()
                        .frame(width: labelWidth, height: 2 * Self.lineInset, alignment: .leading)
                    Rectangle().fill(.quaternary).frame(height: 0.5).padding(.top, Self.lineInset)
                }
                .frame(height: Self.hourHeight, alignment: .top)
            }
        }
    }

    private func y(_ minutes: Int, _ shown: Range<Int>) -> CGFloat {
        Self.y(minutes, shown)
    }

    /// Vertical position of a time in the canvas; also used by the "now" line.
    static func y(_ minutes: Int, _ shown: Range<Int>) -> CGFloat {
        CGFloat(minutes - shown.lowerBound) / 60 * hourHeight + lineInset
    }

    private func height(_ minutes: Int) -> CGFloat {
        CGFloat(minutes) / 60 * Self.hourHeight
    }

    private func clock(_ minutes: Int) -> String {
        DateText.time(elapsedMinutes: minutes, on: plan.day, calendar: model.calendar)
    }

    private func timeText(_ range: Range<Int>) -> String {
        "\(clock(range.lowerBound))–\(clock(range.upperBound))"
    }

    /// Only the drawn part is clipped at midnight. Keep both actual times on the card.
    private func timeText(for entry: DayEntry, range: Range<Int>) -> String {
        guard let event = entry.calendarEvent, session?.id != entry.id, pending[entry.id] == nil else {
            return timeText(range)
        }
        return "\(DateText.time(event.start, calendar: model.calendar))–\(DateText.time(event.end, calendar: model.calendar))"
    }
}

/// Colour, wording and allowed interactions of an entry.
struct EntryStyle {
    let title: String
    let color: Color
    let isFree: Bool
    let canMove: Bool
    /// Can take part in "Frei" selection (calendar events, not blocks or the break).
    let isSelectable: Bool
    let suffix: String
    /// The bell of an entry with a reminder of its own; `nil` for the lunch break and for entries without one.
    let reminderMark: EventReminderMark?

    @MainActor
    init(entry: DayEntry, model: PlanningModel, extras: DayPageExtras? = nil) {
        let marks = extras ?? model.currentExtras
        switch entry {
        case .lunch:
            title = String(localized: "Mittagspause"); color = .gray; isFree = false; canMove = true; isSelectable = false; suffix = ""
            reminderMark = nil
        case .event(let event, let taskID):
            var title = event.title
            isFree = !event.isBusy
            canMove = model.canDrag(event)
            let isBlock = taskID != nil && model.canEditAsBlock(event)
            isSelectable = !isBlock
            // Deadline events (deadline calendars and marked) are red in the timeline, with a text mark (DL2).
            let isDeadline = marks.deadlineEventIDs.contains(event.id)
            if isDeadline { title = "⚑ " + event.title }
            // The time block of today's focus task carries the star as well (phase 7).
            if let taskID, model.focusTaskIDs.contains(taskID), PlanDay(date: event.start, calendar: model.calendar) == model.today {
                title = "★ " + title
            }
            color = isDeadline ? .red : (isBlock ? .green : (taskID != nil ? .teal : .blue))
            var parts: [String] = []
            let text = DeadlineText(calendar: model.calendar)
            if isDeadline { parts.append(text.timelineMark(isMarked: !model.isInDeadlineCalendar(event))) }
            if let target = marks.preparationTargets[event.id] { parts.append(text.preparationMark(target, today: model.today)) }
            if isFree { parts.append(String(localized: "Frei")) }
            if !event.isEditable { parts.append("🔒") } else if event.isInvitation { parts.append(String(localized: "Einladung")) }
            if event.isRecurring { parts.append("↻") }
            if let taskID, isBlock, model.isChangedByHand(event, taskID: taskID) { parts.append(DayPlanText.manualMark) }
            if !event.mergedCalendarIDs.isEmpty { parts.append(String(localized: "\(event.mergedCalendarIDs.count + 1) Kalender")) }
            suffix = parts.isEmpty ? "" : " · " + parts.joined(separator: " · ")
            reminderMark = model.reminderMark(for: event, taskID: taskID)
            self.title = title
        }
    }
}

/// The measurements behind the decision whether overlapping entries stay side by side or become one block (BF1c). They are the
/// base values of the scaled metrics of `TimelineCanvas` (scaled with the text size there), kept in one place so a test can ask the
/// decision for a window width and a text size without an app launch (`GridCollapseLayoutTests`).
enum TimelineGridMetrics {
    static let hourHeight: CGFloat = 64
    static let quarterHourHeight = hourHeight / 4

    /// Preserve non-quarter-hour starts on a pure day change or a small finger tremor.
    static func snappedMoveDelta(from start: Int, by delta: Int) -> Int {
        snapped(minutes: delta) == 0 ? 0 : snapped(minutes: start + delta) - start
    }

    /// An appointment can start in the last slot, just like a newly created event.
    /// Lunch and planned task blocks stay inside their assigned day.
    static func movedRange(_ original: Range<Int>, by delta: Int, dayLength: Int, canSpanMidnight: Bool) -> Range<Int> {
        guard delta != 0 else { return original }
        let lastStart = max(0, dayLength - (canSpanMidnight ? 15 : original.count))
        let start = min(max(0, original.lowerBound + delta), lastStart)
        return start..<(start + original.count)
    }

    /// A marker at half past the hour shares the vertical space with the two
    /// adjacent ticks. Fit both labels to the same grid, leaving four points
    /// for the capsule padding and a point of clearance on either side.
    static func timeFont(_ time: String, preferredSize: CGFloat, width: CGFloat, marker: Bool) -> UIFont {
        let lineHeight = (hourHeight - 4 - 2) / 2
        let weight: UIFont.Weight = marker ? .bold : .regular
        var size = preferredSize
        while size > 8 {
            let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            let measured = (time as NSString).size(withAttributes: [.font: font]).width
            if ceil(measured) + 1 <= width, ceil(font.lineHeight) <= lineHeight { return font }
            let scale = min(width / max(measured, 1), lineHeight / font.lineHeight)
            size -= max(0.5, size * (1 - scale))
        }
        return UIFont.monospacedDigitSystemFont(ofSize: min(preferredSize, 8), weight: weight)
    }

    /// Width of the hour label column at the default text size; grows with the text size up to `hourLabelWidthLimit`.
    static let hourLabelWidth: CGFloat = 44
    static let hourLabelWidthLimit: CGFloat = 76
    /// Space between the hour labels and the entries.
    static let labelGap: CGFloat = 6
    /// Narrowest a column of overlapping entries may get at the default text size (about six characters of the title font).
    static let minimumColumnWidth: CGFloat = 44

    /// The width the columns of the entries share: the grid without the (scaled and capped) label column and the gap.
    static func entriesWidth(gridWidth: CGFloat, scaledLabelWidth: CGFloat) -> CGFloat {
        guard gridWidth.isFinite else { return 0 }
        return max(0, gridWidth - min(scaledLabelWidth, hourLabelWidthLimit) - labelGap)
    }

    /// The grid can be narrower than the time labels during presentation and keyboard transitions.
    static func blockWidth(_ columnWidth: CGFloat) -> CGFloat {
        max(0, columnWidth - 2)
    }
}
