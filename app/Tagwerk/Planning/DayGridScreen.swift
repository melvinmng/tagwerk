import RemindersKit
import SwiftUI
import TagwerkCore
import UIKit

enum DayPanelLayout {
    /// Leave the hour label and the current-time capsule fully visible below the controls.
    static let openingInset: CGFloat = 16

    /// A late opening still needs enough scroll range to put its first minute near the top.
    /// This space contains no additional time slots and is excluded from drag destinations.
    static func openingSpace(viewport: CGFloat, remainingMinutes: Int, bottomMargin: CGFloat) -> CGFloat {
        let remainingHeight = CGFloat(remainingMinutes) / 60 * TimelineGridMetrics.hourHeight
        return max(0, viewport - openingInset - remainingHeight - bottomMargin)
    }

    static func listHeight(viewport: CGFloat, header: CGFloat) -> CGFloat {
        min(max(0, viewport - header - 16), max(160, viewport * 0.45))
    }

    /// During a drag only the header stays on screen. Use the same free space
    /// for the scroll viewport and its initial position, also at large text sizes.
    static func bottomInset(viewport: CGFloat, controls: CGFloat, hiddenBody: CGFloat) -> CGFloat {
        min(max(0, controls - hiddenBody), max(0, viewport - 1))
    }

    /// Keep a drop under the finger when the destination's header or summary changes size.
    /// Ignore subpixel differences once the scroll view has reached the requested position.
    static func dropOffset(contentY: CGFloat, screenY: CGFloat, viewportTop: CGFloat, currentOffset: CGFloat) -> CGFloat? {
        let target = max(0, contentY - (screenY - viewportTop))
        return abs(target - currentOffset) > 0.5 ? target : nil
    }

    /// Correct the displacement in window coordinates against the actual scroll offset,
    /// including the negative top inset and the bottom limit of the scroll view.
    static func correctedDropOffset(current: CGFloat, renderedY: CGFloat, targetY: CGFloat,
                                    minimum: CGFloat, maximum: CGFloat) -> CGFloat? {
        let target = min(max(minimum, maximum), max(minimum, current + (renderedY - targetY)))
        return abs(target - current) > 0.5 ? target : nil
    }

    /// Only adjust the initial alignment when its top edge would split a decision.
    /// Reveal a nearby heading, otherwise start immediately below the card so
    /// large text never pushes the current time out of the visible schedule.
    static func openingOffset(ideal: CGFloat, viewport: CGFloat, suggestions: [CGRect]) -> CGFloat {
        guard let card = suggestions.first(where: { $0.minY < ideal && ideal < $0.maxY }) else { return ideal }
        let hidden = ideal - card.minY
        let visible = card.maxY - ideal
        if hidden <= min(visible, viewport / 10) { return max(0, card.minY) }
        return card.maxY
    }
}

private enum SuggestionFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

/// The day in the hour grid (design §13.15): its own scroll view, the "Ohne Uhrzeit" bar to drag tasks onto a
/// time (D1), "Frei" selection (F1), merge suggestions (M1) and the lunch bar (L1).
struct DayGridScreen<Summary: View, Header: View>: View {
    let model: PlanningModel
    let plan: DayPlan
    let onOpenTask: (TaskID) -> Void
    let onEditRecurring: (RecurringItem, PlanDay) -> Void
    let menuActions: (TaskItem) -> TaskMenuActions
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let timelineHeader: () -> Header
    let onOpenEntry: (DayEntry) -> Void
    let onPlanTask: (TaskItem) -> Void
    /// Set while a block or a task is dragged, so the page container ignores sideways drags.
    var isLocked: Binding<Bool> = .constant(false)
    /// The page writes its vertical offset here (read when a drag starts).
    var offsetBox: ScrollOffsetBox?
    /// A preview of a neighbour page scrolls to this offset, the one of the shown page.
    var previewOffset: CGFloat?

    @Environment(\.dayPageExtras) private var pageExtras
    @Environment(\.isPagePreview) private var isPreview
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment
    @State private var isDragging = false
    @State private var eventDrag: EventDayDrag?
    @State private var writingEvent = false
    @State private var gridGeometry = DayGridGeometry()
    /// The task dragged from the panel. A gesture state: the system resets it when the drag ends or is cancelled (for
    /// example by a context menu or an interruption), so the scroll lock and the edge scrolling cannot get stuck (#304).
    @GestureState private var taskDrag: (task: TaskItem, location: CGPoint)?
    @State private var selection: Set<String>?
    @State private var askingSeriesFree: Bool?
    @State private var pendingSeriesCommit: CanvasCommit?
    @State private var localClearToken = 0
    @State private var lunchOffer: LunchBarOffer?
    @State private var alwaysMerge: Set<String> = []
    /// Panel "Ohne Uhrzeit" (design §13.15 D1, reworked after device feedback 2026-11-18).
    @SceneStorage("tagwerk.dayPanelExpanded") private var panelExpanded = false
    @State private var scrollFrame: CGRect = .zero
    @State private var panelHeaderMinY: CGFloat = .greatestFiniteMagnitude
    @State private var panelBodyHeight: CGFloat = 0
    @State private var panelTitleHeight: CGFloat = 52
    @State private var controlsHeight: CGFloat = 0

    private var bottomInset: CGFloat {
        DayPanelLayout.bottomInset(viewport: scrollFrame.height, controls: controlsHeight,
                                   hiddenBody: taskDrag != nil && panelExpanded ? panelBodyHeight : 0)
    }

    private var visibleHeight: CGFloat { scrollFrame.height - bottomInset }

    private var bottomMargin: CGFloat { max(12, 80 - bottomInset) }

    private var openingMinute: Int? {
        guard let openingTime, !isPreview, plan.day == model.today,
              PlanDay(date: openingTime, calendar: model.calendar) == plan.day else { return nil }
        return NowMarker.gridOpeningMinutes(now: openingTime, events: plan.events + plan.blocks,
                                            dayStart: plan.day.startDate(in: model.calendar))
    }

    private var openingSpace: CGFloat {
        guard let openingMinute else { return 0 }
        let remaining = plan.day.dayLengthMinutes(in: model.calendar) - openingMinute
        return DayPanelLayout.openingSpace(viewport: visibleHeight, remainingMinutes: remaining, bottomMargin: bottomMargin)
    }

    @State private var scrollPosition = ScrollPosition()
    /// The destination scrolls its own grid while the recognizer stays on the source day.
    private var edgeScroll: Int {
        if let taskDrag {
            return TaskGripDrag.edgeScrollDirection(atY: taskDrag.location.y, upperLimit: scrollFrame.minY, lowerLimit: dropLimitY)
        }
        guard let eventDrag, eventDrag.page == nil else { return 0 }
        return eventDrag.scrollDirection
    }
    @State private var drops = 0
    @State private var canvasTopInContent: CGFloat = 0
    @State private var suggestionFrames: [CGRect] = []
    /// Keep a fixed instant while the calendar and the cards above it load. A clock tick must not move the page.
    @State private var hasOpened = false
    @State private var openingTime: Date?
    @State private var userScrolled = false
    /// The last `nowAlignmentToken` this screen acted on ("Heute", return after a longer absence).
    @State private var seenNowToken = 0
    /// A jump to another day scrolls to its first entry, else the start of work.
    @State private var openingDay: PlanDay?
    @State private var openingEnds = Date.distantPast
    /// The controls can gain or lose a row when the Today button appears.
    /// Keep the drop in window coordinates across that change and the new summary.
    @State private var viewportScreenY: CGFloat = 0
    @State private var dropPosition: (minute: Int, screenY: CGFloat)?

    private var canAlignGrid: Bool {
        gridGeometry.canvasHeight > 0 && visibleHeight > 0 && taskDrag == nil && !isDragging && eventDrag == nil && !writingEvent
    }

    /// Observe scroll corrections only for the current drop, never during the reader's own scrolling.
    private var aligningDrop: Bool {
        dropPosition != nil && openingDay == plan.day && !userScrolled
    }

    private var dropScrollY: Int? {
        guard aligningDrop else { return nil }
        return gridGeometry.dropY ?? Int(gridGeometry.extent.y.rounded())
    }

    var body: some View {
        let shownLunchOffer = visibleLunchOffer
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                summary()
                ForEach(daySuggestions) { suggestion in
                    mergeCard(suggestion)
                        .background {
                            GeometryReader { geometry in
                                Color.clear.preference(key: SuggestionFrames.self,
                                                       value: [geometry.frame(in: .named("gridContent"))])
                            }
                        }
                }
                HStack {
                    timelineHeader()
                    Button {
                        selection = selection == nil ? [] : nil
                    } label: {
                        if typeSize.isAccessibilitySize {
                            let title: LocalizedStringKey = selection == nil ? "Auswählen" : "Fertig"
                            Label(title, systemImage: selection == nil ? "checkmark.circle" : "checkmark.circle.fill")
                                .labelStyle(.iconOnly)
                                .font(.body.weight(.medium))
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .touchTargetLabel()
                                .accessibilityShowsLargeContentViewer()
                        } else {
                            (selection == nil ? Text("Auswählen") : Text("Fertig")).touchTargetLabel()
                        }
                    }
                    .font(.subheadline)
                }
                canvas
                    .background {
                        if !isPreview, aligningDrop, let dropPosition {
                            DropSlotAlignment(slot: TimelineCanvas.y(dropPosition.minute, canvas.shownRange),
                                              targetY: dropPosition.screenY, deadline: openingEnds)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("screen")) } action: { gridGeometry.canvasFrame = $0 }
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("gridContent")).minY } action: { canvasTopInContent = $0 }
            }
            .padding(.horizontal)
            .padding(.bottom, openingSpace)
            .coordinateSpace(.named("gridContent"))
            .onPreferenceChange(SuggestionFrames.self) { suggestionFrames = $0 }
        }
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
            offsetBox?.y = offset
        }
        .onScrollGeometryChange(for: TaskGripDrag.EdgeScrollExtent.self) {
            TaskGripDrag.EdgeScrollExtent(contentOffsetY: $0.contentOffset.y, topInset: $0.contentInsets.top,
                                          contentHeight: $0.contentSize.height, containerHeight: $0.containerSize.height)
        } action: { _, extent in gridGeometry.update(extent, aligningDrop: aligningDrop) }
        .onChange(of: previewOffset) { _, offset in
            if isPreview, let offset { scrollPosition.scrollTo(y: offset) }
        }
        .onScrollPhaseChange { _, phase in if phase == .interacting { userScrolled = true } }
        // The fixed controls must sit outside the scroll view. A content margin
        // alone allows focused text and the scroll indicator to slide behind them.
        .contentMargins(.bottom, bottomMargin, for: .scrollContent)
        .padding(.bottom, bottomInset)
        // The parent has already laid out this frame between the calendar controls
        // and the tab bar. Subtracting the safe area again would shrink both edges.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("screen")) } action: { scrollFrame = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { viewportScreenY = $0 }
        .scrollDisabled(isDragging || taskDrag != nil || eventDrag != nil)
        .onChange(of: isDragging || taskDrag != nil || eventDrag != nil) { _, locked in
            isLocked.wrappedValue = locked
            if locked { userScrolled = true }
        }
        .accessibilityHidden(eventDrag?.page != nil)
        .overlay(alignment: .top) {
            if let eventDrag {
                EventDragGrid(drag: eventDrag)
                    .frame(height: eventViewport.height)
            }
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let offer = shownLunchOffer { lunchBar(offer) }
                if selection != nil { selectionBar } else { dayPanel.allowsHitTesting(eventDrag == nil) }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
        }
        .onChange(of: model.anchor) { _, _ in lunchOffer = nil }
        .onChange(of: shownLunchOffer == nil) { _, hidden in if hidden { lunchOffer = nil } }
        .onDisappear { lunchOffer = nil }
        .onAppear {
            // A tab can reappear with a different safe area and more content above the grid.
            // Reapply only the automatic position. A drag belongs to the reader.
            guard !isPreview, !userScrolled, openingTime != nil, plan.day == model.today else { return }
            openingTime = model.now()
            scrollToNowOnOpening()
        }
        .task(id: OpenKey(day: plan.day, openingMinute: openingMinute, canvasTop: Int(canvasTopInContent.rounded()),
                          contentLimit: gridGeometry.contentLimit, suggestions: suggestionFrames,
                          canAlign: canAlignGrid, dropScrollY: dropScrollY,
                          dropCanvasY: aligningDrop ? Int(gridGeometry.canvasFrame.minY.rounded()) : nil,
                          viewport: Int(visibleHeight.rounded()), viewportTop: Int(viewportScreenY.rounded()),
                          nowToken: model.nowAlignmentToken, opening: model.pendingOpeningDay)) {
            scrollToNowOnOpening()
        }
        .task(id: edgeScroll) {
            // Scroll while an event or task rests near a vertical edge.
            guard edgeScroll != 0 else { return }
            userScrolled = true
            // The position is tracked here instead of read back after every step: the scroll geometry follows a frame later.
            var extent = gridGeometry.extent
            let clock = ContinuousClock()
            var previous = clock.now.advanced(by: .milliseconds(-16))
            while !Task.isCancelled {
                let now = clock.now
                let elapsed = previous.duration(to: now)
                previous = now
                // Align the end of the last hour with the panel. The bottom content
                // margin and extra space for late openings are not drag destinations.
                extent.maxY = max(0, canvasTopInContent + gridGeometry.canvasHeight - visibleHeight)
                let step = TaskGripDrag.edgeScrollDistance(elapsed: Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
                // Stop with midnight in reach below the weekday strip, before scrolling into the day summary.
                let top = taskDrag == nil ? max(0, canvasTopInContent - HoldMoveState.dayStripHeight - TaskGripDrag.edgeMargin) : 0
                // At an end of the grid the drag rests there; the task ends and starts again when the finger leaves the edge.
                guard let target = extent.target(direction: edgeScroll, step: step, minimumY: top) else { return }
                extent.y = target
                scrollPosition.scrollTo(y: target)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taskDrag?.task.id) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: taskPreview.map { snapped(minutes: $0.startMinutes) })
        .sensoryFeedback(.impact(weight: .medium), trigger: drops)
        .confirmationDialog("Dieser Termin wiederholt sich", isPresented: hasSeriesCommit, titleVisibility: .visible,
                            presenting: pendingSeriesCommit) { commit in
            Button("Nur diesen Termin") { write(commit, span: .thisEvent) }
            Button("Diesen und alle folgenden") { write(commit, span: .futureEvents) }
            Button("Abbrechen", role: .cancel) {
                localClearToken += 1
                pendingSeriesCommit = nil
            }
        }
        .onChange(of: pendingSeriesCommit) { _, change in
            if change == nil, !writingEvent { clearEventDrag() }
        }
        // Outermost, so the grid and the bottom bar measure in the same space.
        .coordinateSpace(.named("screen"))
        .confirmationDialog("Darunter sind Serientermine", isPresented: hasSeriesFree, titleVisibility: .visible) {
            Button("Nur an diesem Tag") { applyFree(series: false) }
            Button("Auch alle künftigen Termine dieser Serien") { applyFree(series: true) }
        }
    }

    // MARK: Current time

    private struct OpenKey: Equatable {
        let day: PlanDay
        let openingMinute: Int?
        /// Grid top in the scroll content, rounded: changes when the content above it grows.
        let canvasTop: Int
        let contentLimit: Int
        let suggestions: [CGRect]
        /// A page can finish layout while the gesture is still locking its scroll view.
        let canAlign: Bool
        let dropScrollY: Int?
        let dropCanvasY: Int?
        /// A relayout of the controls changes the space available for alignment.
        let viewport: Int
        let viewportTop: Int
        /// "Heute" or a return after a longer absence: aligns to "now" again.
        let nowToken: Int
        /// A jump to a day that is not today: the day to open.
        let opening: PlanDay?
    }

    /// A late calendar load can move the grid or reveal a running appointment.
    /// Honor the original opening time until the user scrolls, drags or pages away.
    private func scrollToNowOnOpening() {
        guard !isPreview else { return }
        takeOverAlignmentRequests()
        guard canAlignGrid else { return }
        if scrollToOpeningPosition() { return }
        guard !userScrolled, let minutes = openingMinute else { return }
        let shown = canvas.shownRange
        guard NowMarker.position(nowMinutes: minutes, shown: shown) != nil else { return }
        let target = canvasTopInContent + TimelineCanvas.y(minutes, shown)
        scrollPosition.scrollTo(y: max(0, target - DayPanelLayout.openingInset))
    }

    /// "Heute" and the return after a longer absence align to "now" as when the day was opened (PL4b); a jump to
    /// another day is taken over from the model, which hands it out once.
    private func takeOverAlignmentRequests() {
        if !hasOpened || seenNowToken != model.nowAlignmentToken {
            hasOpened = true
            seenNowToken = model.nowAlignmentToken
            dropPosition = nil
            if model.anchor == model.today {
                openingTime = model.now()
                openingDay = nil
                userScrolled = false
            }
        }
        if let day = model.pendingOpeningDay {
            model.openingHandled()
            dropPosition = nil
            openingDay = day == model.today ? nil : day
            openingTime = day == model.today ? model.now() : nil
            openingEnds = Date.now.addingTimeInterval(3)
            userScrolled = false
        }
        // Paging away from the opened day ends the request.
        if model.anchor != model.today { openingTime = nil }
        if let openingDay, openingDay != model.anchor { self.openingDay = nil }
    }

    /// The day opened by a jump starts at its first entry, else at the start of work. Returns whether the request is
    /// still open (the plan of that day may not have arrived yet); the scroll repeats while the content above grows.
    private func scrollToOpeningPosition() -> Bool {
        guard let openingDay else { return false }
        guard Date.now < openingEnds, !userScrolled else {
            self.openingDay = nil
            return false
        }
        guard plan.day == openingDay else { return true }
        if let dropPosition {
            let top = canvasTopInContent + TimelineCanvas.y(dropPosition.minute, canvas.shownRange)
            if let offset = DayPanelLayout.dropOffset(contentY: top, screenY: dropPosition.screenY,
                                                       viewportTop: viewportScreenY, currentOffset: gridGeometry.extent.y) {
                scrollPosition.scrollTo(y: offset)
            }
            return true
        }
        let dayStart = plan.day.startDate(in: model.calendar)
        let firstStart = (plan.events.filter { !$0.isAllDay } + plan.blocks)
            .map { max(0, Int($0.start.timeIntervalSince(dayStart) / 60)) }.min()
        let workStart = model.workHours(on: plan.day).map {
            plan.day.elapsedMinutes(forWallMinutes: $0.startMinutes, calendar: model.calendar)
        }
        guard let minutes = NowMarker.openingMinutes(firstEntryStart: firstStart, workStart: workStart) else { return true }
        let shown = canvas.shownRange
        guard NowMarker.position(nowMinutes: minutes, shown: shown) != nil else { return true }
        let target = NowMarker.scrollTarget(nowMinutes: minutes, shown: shown, hourHeight: Double(TimelineCanvas.hourHeight),
                                            inset: Double(TimelineCanvas.lineInset), canvasTop: Double(canvasTopInContent),
                                            viewportHeight: Double(visibleHeight))
        scrollPosition.scrollTo(y: DayPanelLayout.openingOffset(ideal: CGFloat(target), viewport: visibleHeight,
                                                               suggestions: suggestionFrames))
        return true
    }

    // MARK: Canvas

    private var entries: [DayEntry] { model.gridEntries(for: plan) }

    private var eventViewport: CGRect {
        // The overlay and the gesture share the screen's origin below the navigation controls.
        // Adding the scroll content's top inset again would expose a strip of the source day.
        let top = scrollFrame.minY
        let bottom = min(scrollFrame.maxY - bottomInset, controlsHeight > 8 ? panelHeaderMinY : scrollFrame.maxY)
        return CGRect(x: scrollFrame.minX, y: top, width: scrollFrame.width, height: max(0, bottom - top))
    }

    private var canvas: TimelineCanvas {
        TimelineCanvas(model: model, plan: plan, entries: entries, selectingIDs: selection, taskPreview: taskPreview,
                       onTap: onOpenEntry, onToggleSelection: toggle, onCommit: commit, isDragging: $isDragging,
                       eventDrag: $eventDrag, clearToken: model.pendingClearToken + localClearToken, viewport: eventViewport,
                       gridGeometry: gridGeometry)
    }

    private func commit(_ change: CanvasCommit) {
        switch change.entry {
        case .lunch(let day, let originalRange):
            guard !isPreview, day == plan.day, day == model.anchor, model.lunch(on: day) == originalRange else {
                localClearToken += 1
                return
            }
            let proposal = model.storeLunch(startMinutes: change.range.lowerBound, minutes: change.range.count, on: day)
            withAnimation { lunchOffer = LunchBarOffer(proposal: proposal) }
            Task { await model.reload() }
        case .event(let event, _):
            if event.isRecurring { pendingSeriesCommit = change } else { write(change, span: .thisEvent) }
        }
    }

    private func write(_ change: CanvasCommit, span: EventSpan) {
        guard case .event(let event, _) = change.entry else { return }
        // Capture the preview before the new plan removes the recognizer. Start alignment
        // only after the save and reload, when the destination can actually scroll.
        let drop = eventDrag.map { (day: $0.day, screenY: viewportScreenY + $0.dropY) }
        AppTelemetry.client.record(.eventsTime)
        writingEvent = true
        pendingSeriesCommit = nil
        Task {
            defer {
                writingEvent = false
                clearEventDrag()
            }
            if let minutes = change.minuteOffset {
                await model.moveEvent(event, days: change.dayOffset, minutes: minutes, span: span, undo: environment.undo)
                if change.dayOffset != 0, let drop, model.anchor == drop.day {
                    openingDay = drop.day
                    openingTime = nil
                    openingEnds = Date.now.addingTimeInterval(3)
                    dropPosition = (change.range.lowerBound, drop.screenY)
                    userScrolled = false
                }
            } else {
                await model.setTime(of: event, startMinutes: change.range.lowerBound, endMinutes: change.range.upperBound, span: span)
            }
        }
    }

    private func clearEventDrag() {
        eventDrag?.cancel()
        eventDrag = nil
    }

    private var hasSeriesCommit: Binding<Bool> {
        Binding(get: { pendingSeriesCommit != nil }, set: {
            if !$0 {
                if pendingSeriesCommit != nil { localClearToken += 1 }
                pendingSeriesCommit = nil
            }
        })
    }

    // MARK: Panel "Ohne Uhrzeit" (D1)

    private var panelPlan: DayPlan { eventDrag?.page?.plan ?? plan }

    /// Tasks with blocks but less time than their effort (mockup RZ1), shown today and on future days.
    private var toSchedule: [TaskItem] { panelPlan.day >= model.today ? model.toSchedule : [] }
    private var toScheduleIDs: Set<TaskID> { Set(toSchedule.map(\.id)) }
    /// Today and tomorrow only (plan-tomorrow, decision 3).
    private var overdueToday: [TaskItem] {
        model.showsOverdue(on: panelPlan.day) ? model.overdue.filter { !toScheduleIDs.contains($0.id) } : []
    }
    private var openToday: [TaskItem] { panelPlan.openToday.filter { !toScheduleIDs.contains($0.id) } }
    /// Due follow-ups of waiting tasks and the hint for the resting ones: today's page only (the rule always reads today).
    private var followUps: [TaskItem] { panelPlan.day == model.today ? model.followUps.filter { !toScheduleIDs.contains($0.id) } : [] }
    private var showsDormantHint: Bool { panelPlan.day == model.today && model.dormantCount > 0 }
    /// "Von heute übrig" on the next planning day once today is over (MP2).
    private var leftovers: [TaskItem] { model.leftovers(on: panelPlan.day).filter { !toScheduleIDs.contains($0.id) } }
    private var commitTitle: String { DayPanelText.commitTitle(day: panelPlan.day, today: model.today, calendar: model.calendar) }

    /// The fixed bar must leave space to scroll the tasks, even in a short landscape window.
    private var compactPanel: Bool {
        typeSize.isAccessibilitySize || (scrollFrame.height > 0 && scrollFrame.height < 360)
    }

    /// "Noch einzuplanen", planned tasks, "Von heute übrig", tasks due on the day and "Überfällig"; rows drag by
    /// their grip onto the grid.
    @ViewBuilder
    private var dayPanel: some View {
        let planned = model.timelessTasks(for: panelPlan).filter { !toScheduleIDs.contains($0.id) }
        if !(planned.isEmpty && openToday.isEmpty && overdueToday.isEmpty && toSchedule.isEmpty && leftovers.isEmpty
               && followUps.isEmpty && !showsDormantHint) {
            let dragging = taskDrag != nil
            VStack(spacing: 0) {
                panelHeader(planned)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelTitleHeight = $0 }
                if panelExpanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if compactPanel {
                                WrappingRowLayout(spacing: 8) { panelDetails(planned) }
                                    .padding(.top, 8)
                            }
                            panelSection(String(localized: "Noch einzuplanen"), toSchedule, commit: nil)
                            panelSection(String(localized: "Geplant ohne Uhrzeit"), planned, commit: nil)
                            leftoverSection
                            panelSection(DayWaitingText.followUpTitle, followUps, commit: .assign,
                                         identifier: AccessibilityID.PlanWaiting.followUp, showsFollowUpMenu: true)
                            panelSection(DayPanelText.dueSectionTitle(day: panelPlan.day, today: model.today, calendar: model.calendar),
                                         openToday, commit: .assign)
                            panelSection(String(localized: "Überfällig"), overdueToday, commit: .assign, isOverdue: true)
                            if showsDormantHint {
                                DormantHintRow(count: model.dormantCount, nextFollowUp: model.nextFollowUpDay, calendar: model.calendar) {
                                    environment.showWaiting()
                                }
                                .padding(.top, 8)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                    }
                    .scrollDisabled(dragging)
                    .frame(maxHeight: DayPanelLayout.listHeight(viewport: scrollFrame.height, header: panelTitleHeight))
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelBodyHeight = $0 }
                    .opacity(dragging ? 0 : 1)
                }
            }
            // A solid fill instead of a material: the audit measures text on a material against the grid that scrolls behind it.
            // The hairline keeps the edge of the panel visible on the grid.
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color(.separator), lineWidth: 0.5) }
            // Moves sit at their task rows, so the panel opens when there are any (proposal §5).
            // Not in a preview: `panelExpanded` is shared by every page, a neighbour must not open the shown panel.
            .onChange(of: moveSuggestions.count) { _, count in
                if count > 0, !isPreview, eventDrag == nil { panelExpanded = true }
            }
            // While dragging, the panel slides down to its header so the grid behind is free; the dragged row
            // stays in the hierarchy so its gesture keeps running.
            .offset(y: dragging && panelExpanded ? panelBodyHeight : 0)
            // Measure outside the drag offset so `panelBodyHeight` is never double-added into `dropLimitY`.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("screen")).minY } action: { panelHeaderMinY = $0 }
            .animation(.snappy(duration: 0.2), value: dragging)
        }
    }

    private func panelHeader(_ planned: [TaskItem]) -> some View {
        Button {
            withAnimation(.snappy) { panelExpanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                WrappingRowLayout(spacing: 8) {
                    Text("Ohne Uhrzeit")
                        .font(typeSize.isAccessibilitySize ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if compactPanel {
                        if !overdueToday.isEmpty {
                            overdueCount
                        } else if !followUps.isEmpty {
                            followUpCount
                        } else if !planned.isEmpty {
                            Text(planned.count.formatted()).font(.caption).foregroundStyle(.secondaryText)
                        } else if !openToday.isEmpty {
                            dueCount
                        }
                    } else {
                        panelDetails(planned)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: panelExpanded ? "chevron.down" : "chevron.up")
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("planning.day.untimed")
        .accessibilityValue(panelExpanded ? Text("Aufgeklappt") : Text("Eingeklappt"))
        .accessibilityHint(panelExpanded ? "Liste einklappen" : "Liste aufklappen")
    }

    private var dueCount: some View {
        Text("\(openToday.count) fällig").font(.caption).foregroundStyle(.secondaryText)
    }

    private var overdueCount: some View {
        Text("\(overdueToday.count) überfällig").font(.caption.weight(.semibold)).foregroundStyle(.orangeText)
    }

    private var followUpCount: some View {
        Text(DayWaitingText.panelSummary(count: followUps.count)).font(.caption.weight(.semibold)).foregroundStyle(.orangeText)
    }

    @ViewBuilder
    private func panelDetails(_ planned: [TaskItem]) -> some View {
        let count = planned.count
        let minutes = planned.reduce(0) { $0 + model.suggestedBlockMinutes(for: $1, on: panelPlan.day, using: .loaded) }
        if count > 0 {
            Text(minutes > 0 ? "\(count) · \(CapacityText.duration(minutes))" : "\(count)")
                .font(.subheadline.monospacedDigit()).foregroundStyle(.secondaryText)
        }
        if !toSchedule.isEmpty {
            let rest = toSchedule.compactMap { model.sessionProgress[$0.id]?.remaining }.reduce(0, +)
            Text("Rest \(CapacityText.duration(rest))").font(.subheadline.weight(.semibold)).foregroundStyle(.greenText)
        }
        if !openToday.isEmpty && (!compactPanel || !overdueToday.isEmpty || !followUps.isEmpty || !planned.isEmpty) {
            dueCount
        }
        if !followUps.isEmpty && (!compactPanel || !overdueToday.isEmpty) { followUpCount }
        if !leftovers.isEmpty {
            Text("\(leftovers.count) von heute").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
        }
        if !overdueToday.isEmpty && !compactPanel { overdueCount }
    }

    /// What the row button does: commit the task to the shown day, or move it there with its blocks (leftovers).
    private enum Commit { case assign, move }

    @ViewBuilder
    private func panelSection(_ title: String, _ tasks: [TaskItem], commit: Commit?, isOverdue: Bool = false,
                              identifier: String? = nil, showsFollowUpMenu: Bool = false) -> some View {
        if !tasks.isEmpty {
            let header = Text(title).font(.caption.weight(.semibold)).foregroundStyle(isOverdue ? Color.orangeText : Color.secondaryText)
                .padding(.top, 8).padding(.bottom, 2)
            if let identifier { header.accessibilityIdentifier(identifier) } else { header }
            ForEach(tasks) { task in
                panelRow(task, commit: commit, isOverdue: isOverdue, showsFollowUpMenu: showsFollowUpMenu)
            }
        }
    }

    /// "Von heute übrig" with "Alle auf morgen"; moving keeps blocks and offers "Widerrufen" (MP2).
    @ViewBuilder
    private var leftoverSection: some View {
        let tasks = leftovers
        if !tasks.isEmpty {
            let layout = typeSize >= .xxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout())
            layout {
                Text("Von heute übrig").font(.caption.weight(.semibold)).foregroundStyle(.secondaryText)
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                Button(DayPanelText.moveAllTitle(day: panelPlan.day, today: model.today, calendar: model.calendar)) {
                    let day = plan.day
                    AppTelemetry.client.record(.planningAssign)
                    Task { await model.moveTasks(tasks.map(\.id), to: day) }
                }
                .font(.caption.weight(.semibold))
            }
            .padding(.top, 8).padding(.bottom, 2)
            ForEach(tasks) { task in panelRow(task, commit: .move, isOverdue: false) }
        }
    }

    /// Pending moves of this day by task key (proposal §5).
    private var moveSuggestions: [String: PlanSuggestion] {
        Dictionary(panelPlan.suggestions.filter { $0.kind == .move }.map { ($0.taskKey, $0) }, uniquingKeysWith: { first, _ in first })
    }

    @ViewBuilder
    private func panelRow(_ task: TaskItem, commit: Commit?, isOverdue: Bool, showsFollowUpMenu: Bool = false) -> some View {
        if let move = moveSuggestions[task.id.key] {
            MoveSuggestionRow(suggestion: move)
        } else {
            plainPanelRow(task, commit: commit, isOverdue: isOverdue, showsFollowUpMenu: showsFollowUpMenu)
        }
    }

    private func plainPanelRow(_ task: TaskItem, commit: Commit?, isOverdue: Bool, showsFollowUpMenu: Bool) -> some View {
        let largeText = typeSize.isAccessibilitySize
        let layout = largeText ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            // Mockup 6A: the title area opens the task and its menu; the grip beside it only drags. The grip is not
            // inside the menu's region, so a drag cannot also count as the long press that opens the menu (#304).
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    WrappingTextLabel(text: task.title, style: .subheadline)
                    WrappingTextLabel(text: rowDetails(task, isOverdue: isOverdue), style: .caption1,
                                      color: UIColor(named: "TextSecondary") ?? .secondaryLabel)
                }
                if let progress = model.sessionProgress[task.id], toScheduleIDs.contains(task.id) {
                    Text("noch \(CapacityText.duration(progress.remaining))").font(.caption.weight(.semibold)).foregroundStyle(.greenText)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onPlanTask(task) }
            .contextMenu { TaskContextMenu(item: task, actions: menuActions(task)) }
            HStack(spacing: 8) {
                if let commit {
                    Button(commitTitle) {
                        AppTelemetry.client.record(.planningAssign)
                        let day = plan.day
                        Task {
                            switch commit {
                            case .assign: await model.commitToShownDay(task.id)
                            case .move: await model.moveTask(task.id, to: day)
                            }
                        }
                    }
                    .buttonStyle(.bordered).tint(.primary).controlSize(largeText ? .regular : .small)
                }
                if showsFollowUpMenu { FollowUpActionsMenu(task: task) }
                grip(task)
            }
        }
        .padding(.leading, 4)
        .opacity(taskDrag?.task.id == task.id ? 0.4 : 1)
    }

    /// Effort (or reserved recurring effort) · due · priority · source.
    private func rowDetails(_ task: TaskItem, isOverdue: Bool) -> String {
        var parts: [String] = []
        if let progress = model.sessionProgress[task.id] {
            // Mockup FS1: what is planned against the effort.
            parts.append(String(localized: "\(CapacityText.duration(progress.blocked)) von \(CapacityText.duration(progress.estimate)) eingeplant"))
        } else if let recurring = model.recurringItem(for: task, on: panelPlan.day) {
            parts.append(recurring.minutes > 0 ? String(localized: "↻ \(CapacityText.duration(recurring.minutes)) reserviert")
                         : String(localized: "Wiederkehrend"))
        } else {
            parts.append(CapacityText.duration(model.suggestedBlockMinutes(for: task, using: .loaded)))
        }
        if let due = task.due {
            parts.append(String(localized: "fällig \(DueText.text(due, now: model.now(), calendar: model.calendar))"))
        } else if isOverdue, let planned = model.planStore.assignment(for: task.id) {
            parts.append(String(localized: "geplant \(planned.startDate(in: model.calendar).formatted(.dateTime.weekday(.abbreviated).day().month()))"))
        }
        if let priority = task.priority {
            parts.append(String(localized: "Priorität \(priority.rawValue)"))
        }
        parts.append(task.container.name)
        // A waiting task that stays on the page carries its badge; a due follow-up leads with its line.
        if let note = DayWaitingText.rowNote(state: model.taskList.waitingState(of: task), info: model.taskList.waitingDisplayInfo(for: task),
                                              today: model.today, calendar: model.calendar) {
            parts.insert(note, at: 0)
        }
        return parts.joined(separator: " · ")
    }

    /// Drags at once (no hold), so the list itself keeps scrolling; the preview starts after 8 pt.
    private func grip(_ task: TaskItem) -> some View {
        Image(systemName: "line.3.horizontal")
            .foregroundStyle(.secondaryText)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("screen"))
                .updating($taskDrag) { value, state, _ in
                    // Not a drag yet (a tap on the grip): nothing is locked. A cancelled gesture never reaches
                    // `onEnded`; the system resets `taskDrag` itself.
                    guard TaskGripDrag.hasStarted(translation: value.translation) else { return }
                    state = (task, value.location)
                }
                .onEnded { value in
                    // `taskDrag` is a gesture state and may be reset already here, so the drop zone must not depend on it.
                    guard TaskGripDrag.hasStarted(translation: value.translation),
                          isDropZone(value.location, dragging: true) else { return }
                    let minutes = canvasMinutes(atY: value.location.y)
                    drops += 1
                    AppTelemetry.client.record(.planningBlock)
                    Task { await model.dropTask(key: task.id.key, atMinutes: minutes, on: plan.day) }
                })
            .accessibilityLabel("Ins Raster ziehen")
            .accessibilityAction(named: "Uhrzeit wählen") { onPlanTask(task) }
    }

    /// Top of the panel while dragging (it has slid down to its header).
    private var dropLimitY: CGFloat { dropLimitY(dragging: taskDrag != nil) }

    /// `dragging` is passed explicitly where the gesture state may already be reset (the end of the drag): a drag always
    /// starts from an expanded panel, so the limit is the same as during the drag.
    private func dropLimitY(dragging: Bool) -> CGFloat {
        panelHeaderMinY + (dragging && panelExpanded ? panelBodyHeight : 0)
    }

    /// Only the visible part of the grid above the panel accepts a drop; the panel's header cancels.
    private func isDropZone(_ point: CGPoint, dragging: Bool = true) -> Bool {
        gridGeometry.canvasFrame.contains(point) && scrollFrame.contains(point) && point.y < dropLimitY(dragging: dragging)
    }

    private func canvasMinutes(atY y: CGFloat) -> Int {
        TimelineCanvas.minutes(atY: y - gridGeometry.canvasFrame.minY)
    }

    /// The dragged task as a to-scale block at the finger's time (only over the visible grid).
    private var taskPreview: (title: String, startMinutes: Int, minutes: Int)? {
        guard let taskDrag, isDropZone(taskDrag.location) else { return nil }
        let task = taskDrag.task
        let minutes = model.suggestedBlockMinutes(for: task, on: plan.day, using: .loaded)
        // Mockup ZV1: the preview names the time still open.
        let title = model.sessionProgress[task.id].map { String(localized: "\(task.title) · Rest \(CapacityText.duration($0.remaining))") } ?? task.title
        return (title, canvasMinutes(atY: taskDrag.location.y), minutes)
    }

    // MARK: "Frei" selection (F1)

    private func toggle(_ event: CalendarEvent) {
        guard var current = selection else { return }
        if current.contains(event.id) { current.remove(event.id) } else { current.insert(event.id) }
        selection = current
    }

    private var selectedEvents: [CalendarEvent] {
        guard let selection else { return [] }
        return (plan.events + plan.blocks).filter { selection.contains($0.id) }
    }

    private var selectionBar: some View {
        let events = selectedEvents
        return VStack(alignment: .leading, spacing: 8) {
            Text(events.isEmpty ? "Termine antippen, um sie auszuwählen"
                 : "\(events.count) ausgewählt · „Frei“ gibt \(CapacityText.duration(model.freedMinutes(of: events, in: plan))) frei")
                .font(.subheadline)
            WrappingRowLayout(spacing: 8) {
                Button("Alle Termine") { selection = Set(plan.events.filter { !$0.isAllDay }.map(\.id)) }
                Button("Belegt") { askOrApplyFree(free: false) }.buttonStyle(.bordered).disabled(events.isEmpty)
                Button("Auf Frei setzen") { askOrApplyFree(free: true) }.buttonStyle(.borderedProminent).disabled(events.isEmpty)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func askOrApplyFree(free: Bool) {
        if selectedEvents.contains(where: \.isRecurring) { askingSeriesFree = free } else { applyFree(series: false, free: free) }
    }

    private func applyFree(series: Bool, free: Bool? = nil) {
        let value = free ?? askingSeriesFree ?? true
        let events = selectedEvents
        askingSeriesFree = nil
        selection = nil
        Task { await model.setFree(events, free: value, series: series) }
    }

    private var hasSeriesFree: Binding<Bool> {
        Binding(get: { askingSeriesFree != nil }, set: { if !$0 { askingSeriesFree = nil } })
    }

    // MARK: Lunch bar (L1) and merge suggestions (M1)

    private var visibleLunchOffer: LunchBarOffer? {
        guard let lunchOffer, !isPreview, plan.day == model.anchor,
              lunchOffer.proposal == model.lunchDefaultProposal(on: plan.day) else { return nil }
        return lunchOffer
    }

    private func lunchBar(_ offer: LunchBarOffer) -> some View {
        let proposal = offer.proposal
        return VStack(alignment: .leading, spacing: 6) {
            if offer.isConfirming {
                Text(DayPanelText.lunchDefaultTime(proposal.range, calendar: model.calendar))
                    .font(.subheadline)
            } else {
                Text(DayPanelText.lunchLine(proposal.range, day: proposal.day, today: model.today, calendar: model.calendar))
                    .font(.subheadline)
            }
            WrappingRowLayout(spacing: 8) {
                if offer.isConfirming {
                    Button("Als Standard übernehmen") {
                        guard visibleLunchOffer == offer else { return }
                        withAnimation { lunchOffer = nil }
                        Task {
                            guard model.anchor == proposal.day else { return }
                            await model.applyLunchDefault(proposal)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Abbrechen") {
                        guard visibleLunchOffer == offer else { return }
                        withAnimation { lunchOffer = LunchBarOffer(proposal: proposal) }
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("Für alle Tage") {
                        guard visibleLunchOffer == offer else { return }
                        withAnimation { lunchOffer?.isConfirming = true }
                    }
                    .buttonStyle(.bordered)
                    Button("Widerrufen") {
                        guard visibleLunchOffer == offer else { return }
                        withAnimation { lunchOffer = nil }
                        Task {
                            guard model.anchor == proposal.day, model.lunchDefaultProposal(on: proposal.day) == proposal else { return }
                            await model.resetLunch(on: proposal.day)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .task(id: offer.timeoutID) {
            guard let timeoutID = offer.timeoutID else { return }
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            guard !Task.isCancelled, lunchOffer?.timeoutID == timeoutID else { return }
            withAnimation { lunchOffer = nil }
        }
    }

    private var daySuggestions: [MergeSuggestion] {
        let ids = Set((plan.events + plan.blocks).map(\.id))
        return (pageExtras?.mergeSuggestions ?? model.mergeSuggestions).filter { ids.contains($0.placeholderID) && ids.contains($0.keptID) }
    }

    private func mergeCard(_ suggestion: MergeSuggestion) -> some View {
        let kept = (plan.events + plan.blocks).first { $0.id == suggestion.keptID }
        let calendarName = model.calendarTitle(suggestion.placeholderCalendarID) ?? String(localized: "Kalender")
        return VStack(alignment: .leading, spacing: 8) {
            Label("Derselbe Termin?", systemImage: "rectangle.on.rectangle")
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("plan.merge.question")
            if let kept, kept.title == suggestion.placeholderTitle,
               let other = model.calendarTitle(kept.calendarID), other != calendarName {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: kept.title).font(.headline)
                    Text(verbatim: [calendarName, other].joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondaryText)
                }
                .accessibilityElement(children: .combine)
            } else {
                Text("„\(suggestion.placeholderTitle)“ aus „\(calendarName)“ liegt zur selben Zeit wie „\(kept?.title ?? "")“.")
                    .font(.subheadline).foregroundStyle(.secondaryText)
            }
            Toggle("Künftig immer bei „\(suggestion.placeholderTitle)“ aus „\(calendarName)“",
                   isOn: Binding(get: { alwaysMerge.contains(suggestion.id) },
                                 set: { on in if on { alwaysMerge.insert(suggestion.id) } else { alwaysMerge.remove(suggestion.id) } }))
                .font(.caption)
            ActionGridLayout {
                Button {
                    Task { await model.decideMerge(suggestion, merge: false, always: alwaysMerge.contains(suggestion.id)) }
                } label: {
                    Text("Getrennt lassen").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await model.decideMerge(suggestion, merge: true, always: alwaysMerge.contains(suggestion.id)) }
                } label: {
                    Text("Zusammenfassen").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
            }
            .font(.subheadline.weight(.medium))
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

/// A programmatic scroll issued during a page change can be lost when the viewport
/// unlocks. Measure the saved slot in its own window, independent of SwiftUI's
/// cached content offset. This probe exists only for a cross-day drop.
private struct DropSlotAlignment: UIViewRepresentable {
    let slot: CGFloat
    let targetY: CGFloat
    let deadline: Date

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.align(slot: slot, targetY: targetY, deadline: deadline)
    }

    static func dismantleUIView(_ view: Probe, coordinator: ()) {
        view.correction?.cancel()
    }

    final class Probe: UIView {
        var correction: Task<Void, Never>?

        func align(slot: CGFloat, targetY: CGFloat, deadline: Date) {
            correction?.cancel()
            guard deadline > .now else { return }
            correction = Task { @MainActor [weak self] in
                // Check the initial layout and follow the end of the page transition.
                // A new geometry update or the reader taking over ends this request.
                for delay in [0, 16, 50, 150, 300] {
                    if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                    guard !Task.isCancelled, let self, Date.now < deadline else { return }
                    guard let window, bounds.height > 0 else { continue }
                    var parent = superview
                    while let view = parent, !(view is UIScrollView) { parent = view.superview }
                    guard let scroll = parent as? UIScrollView else { continue }
                    guard !scroll.isTracking, !scroll.isDragging, !scroll.isDecelerating else { return }
                    guard scroll.isScrollEnabled else { continue }
                    let renderedY = convert(CGPoint(x: 0, y: slot), to: window).y
                    let insets = scroll.adjustedContentInset
                    let maximum = scroll.contentSize.height + insets.bottom - scroll.bounds.height
                    if let y = DayPanelLayout.correctedDropOffset(current: scroll.contentOffset.y,
                                                                 renderedY: renderedY, targetY: targetY,
                                                                 minimum: -insets.top, maximum: maximum) {
                        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: y), animated: false)
                    }
                }
            }
        }
    }
}
