import SwiftUI
import TagwerkCore

/// Day view: the hour grid by default (design §13.15 S1), the row list as an alternative. Both open the same
/// sheet for events, blocks and the lunch break (U1).
struct DayView: View {
    @Bindable var model: PlanningModel
    @Environment(AppEnvironment.self) private var environment
    let onOpenTask: (TaskID) -> Void
    let onShowTask: (TaskID) -> Void
    let onOpenEvent: (CalendarEvent) -> Void
    let onEditRecurring: (RecurringItem, PlanDay) -> Void
    let menuActions: (TaskItem) -> TaskMenuActions
    let deadlineActions: DeadlineActions
    @State private var editingHours = false
    /// Event menu (list mode, all-day row): series question, deadline picker and removal with links (DL2).
    @State private var markingSeries: CalendarEvent?
    @State private var linkingToDeadline: CalendarEvent?
    @State private var unmarking: CalendarEvent?
    @State private var blockFor: TaskItem?
    @State private var sheetEntry: DayEntry?
    /// The event whose travel time is edited from the travel menu (PL11b).
    @State private var editingTravel: CalendarEvent?
    @State private var showsGrid = true
    /// A block or task is being dragged in the grid; the page container ignores sideways drags meanwhile.
    @State private var gridLocked = false
    /// The vertical offset of the shown page; the neighbour previews stand at the same height while one is dragged in.
    @State private var offsetBox = ScrollOffsetBox()
    @State private var previewOffset: CGFloat = 0
    /// Bumped every minute so the list places the "now" row anew.
    @State private var nowTick = 0
    @State private var readingAnchor = ListReadingAnchor<PlanDay>()
    @State private var overviewDay: PlanDay?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if let plan = model.days.first {
                PagedContainer(canGoBack: true, canGoForward: true, isLocked: gridLocked,
                               contentID: { model.days.first?.day },
                               onPage: { model.step($0.step) },
                               onDragBegan: { previewOffset = offsetBox.y },
                               onPrevailingPage: { model.titlePreviewStep = $0?.step }, onBlockedEdge: {}) { slot in
                    switch slot {
                    case .current: pageContent(plan)
                    case .previous: preview(of: plan.day.adding(days: -1, calendar: model.calendar))
                    case .next: preview(of: plan.day.adding(days: 1, calendar: model.calendar))
                    case .arrived: preview(of: model.anchor)
                    }
                }
            } else {
                // Keeps a view in place before the first load; otherwise the parent's `.task` would never run.
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { showsGrid = model.showsHourGrid }
        .environment(\.editTravel) { editingTravel = $0 }
        // The page "Fahrzeit" of the event with its own navigation stack (a sheet over the day, not over another sheet).
        .sheet(item: $editingTravel) { event in
            NavigationStack {
                TravelOverrideView(event: event, model: model)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { TravelSheetCloseButton() } }
            }
        }
        .sheet(item: $sheetEntry) { entry in EntrySheet(entry: entry, model: model, onShowTask: onShowTask) }
        .sheet(item: $linkingToDeadline) { event in DeadlinePickerSheet(event: event, model: model) }
        .seriesMarkQuestion(isPresented: Binding(get: { markingSeries != nil }, set: { if !$0 { markingSeries = nil } }),
                            event: markingSeries, model: model)
        .unmarkConfirmation(event: $unmarking, model: model, undo: environment.undo)
        .sheet(isPresented: $editingHours) {
            if let plan = model.days.first {
                DayOverrideSheet(day: plan.day, calendar: model.calendar, current: model.workHours(on: plan.day)) { value in
                    model.setDayOverride(value, on: plan.day)
                    Task { await model.reload() }
                }
            }
        }
        .sheet(item: $blockFor) { task in
            if let plan = model.days.first {
                BlockSheet(task: task, day: plan.day, hours: model.workHours(on: plan.day), now: model.now(),
                           minutes: model.suggestedBlockMinutes(for: task), calendar: model.calendar) { start, minutes in
                    Task { await model.createBlock(for: task, start: start, minutes: minutes) }
                }
            }
        }
    }

    /// The page of a day: grid or list. The preview of a neighbour is the very same view built from its preloaded plan
    /// and cards, so nothing moves when the page arrives (#134 follow-up).
    @ViewBuilder
    private func pageContent(_ plan: DayPlan, extras: DayPageExtras? = nil, isPreview: Bool = false) -> some View {
        if showsGrid {
            DayGridScreen(model: model, plan: plan, onOpenTask: onOpenTask, onEditRecurring: onEditRecurring,
                          menuActions: plannedActions, summary: { summary(plan) },
                          timelineHeader: { timelineHeader }, onOpenEntry: { sheetEntry = $0 },
                          onPlanTask: { blockFor = $0 }, isLocked: isPreview ? .constant(false) : $gridLocked,
                          offsetBox: isPreview ? nil : offsetBox, previewOffset: isPreview ? previewOffset : nil)
        } else {
            listContent(plan, extras: extras, isPreview: isPreview)
        }
    }

    /// The neighbouring day beside the shown page: its preloaded page without interaction; the date and a progress
    /// indicator while it is not loaded yet.
    @ViewBuilder
    private func preview(of day: PlanDay) -> some View {
        if let plan = model.neighbourPlans[day], let extras = model.neighbourExtras[day] {
            pageContent(plan, extras: extras, isPreview: true)
                .environment(\.dayPageExtras, extras)
                .environment(\.isPagePreview, true)
        } else {
            DayPagePreview(model: model, day: day)
        }
    }

    // MARK: Shared parts

    /// Header, deadlines, capacity and all-day events (above the timeline in both modes).
    @ViewBuilder
    private func summary(_ plan: DayPlan) -> some View {
        let today = model.scope == .day && plan.day == model.today
        CapacityCard(model: model, plan: plan) { editingHours = true }
        if today {
            TimelineView(.everyMinute) { _ in
                let current = model.now()
                if let event = (plan.events + plan.blocks).filter({ !$0.isAllDay && !$0.isCancelled && $0.start >= current })
                    .min(by: { $0.start < $1.start }) {
                    Button { sheetEntry = .event(event, plan.links[event.id]) } label: {
                        let layout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                            : AnyLayout(HStackLayout(spacing: 12))
                        layout {
                            Text(DateText.time(event.start, calendar: model.calendar))
                                .font(.title3.bold()).monospacedDigit()
                                .fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Nächster Termin").font(.caption.weight(.medium)).foregroundStyle(.secondaryText)
                                Text(event.title).font(.headline).multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                CalendarCopyCaption(source: plan.copySources[event.id])
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if !typeSize.isAccessibilitySize {
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondaryText)
                            }
                        }
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(AccessibilityID.DayPlanner.nextEvent)
                }
            }
            RoutineCard(model: environment.routines, plan: plan)
        }
        DeadlineCard(model: model, actions: deadlineActions, day: plan.day)
        let events = model.allDayEvents(for: plan)
        if !events.isEmpty {
            DaySummaryGroup(identifier: AccessibilityID.DayPlanner.allDay, title: "Ganztägig", icon: "calendar", day: plan.day,
                            count: events.count, previewCount: min(2, events.count)) { count in
                ForEach(events.prefix(count)) { event in
                    Button { sheetEntry = .event(event, plan.links[event.id]) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: event.isBusy ? "circle.fill" : "circle")
                                .font(.caption2).foregroundStyle(event.isBusy ? Color.blue : Color.secondaryText)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                WrappingTextLabel(text: event.title)
                                CalendarCopyCaption(source: plan.copySources[event.id])
                            }
                            Spacer(minLength: 0)
                            if let mark = model.reminderMark(for: event, taskID: plan.links[event.id]) {
                                EventReminderMarkView(mark: mark)
                            }
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondaryText)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu { eventMenu(event, taskID: plan.links[event.id]) }
                }
            }
        }
        DeadlineSuggestionCard(model: model)
        if today {
            DayRoutineLinks(model: model, plan: plan)
            overview(for: plan.day)
        }
    }

    /// Keep the disclosure out of the timeline when all optional rows are absent.
    @ViewBuilder private func overview(for day: PlanDay) -> some View {
        let intake = environment.capture.planHeaderLine
        let status = PlanHeaderText.statusLine(intake: intake, habits: environment.habits.todayCounter)
        let hasAdvice = environment.advice.showsPlanRow && environment.advice.todayCard != nil
        let expanded = overviewDay == day
        if status != nil || environment.routines.showsWeekPlanningCard || hasAdvice {
            Button {
                overviewDay = expanded ? nil : day
            } label: {
                HStack(spacing: 10) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "square.grid.2x2").foregroundStyle(.secondaryText)
                            .accessibilityHidden(true)
                    }
                    WrappingTextLabel(text: String(localized: "Tagesübersicht"), style: .subheadline, bold: true)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.bold()).foregroundStyle(.secondaryText)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tagesübersicht")
            .accessibilityIdentifier("planning.day.overview")
            .accessibilityValue(expanded ? Text("Aufgeklappt") : Text("Eingeklappt"))
            if expanded {
                if let status { PlanIntakeLine(line: status, hasIntake: intake != nil) }
                WeekPlanningCard(model: environment.routines)
                AdviceRow(model: environment.advice)
            }
        }
    }

    private var timelineHeader: some View {
        HStack {
            // Use the system label color to retain contrast in a grouped list header.
            WrappingTextLabel(text: String(localized: "Ablauf"), style: .headline, compact: true)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button {
                showsGrid.toggle()
                model.showsHourGrid = showsGrid
            } label: {
                Image(systemName: showsGrid ? "list.bullet" : "calendar.day.timeline.left")
                    .font(.body.weight(.medium))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .touchTargetLabel()
            }
            .accessibilityLabel(showsGrid ? "Als Liste zeigen" : "Als Stundenraster zeigen")
            .accessibilityShowsLargeContentViewer()
        }
    }

    /// The shared menu plus the day-only entries that replaced the swipe actions.
    private func plannedActions(_ task: TaskItem) -> TaskMenuActions {
        var actions = menuActions(task)
        actions.createBlock = { blockFor = task }
        actions.shownDay = model.anchor
        // Focus belongs to today: the menu entry exists in the day view of today only, not for recurring occurrences.
        if model.scope == .day, model.anchor == model.today, !environment.routines.isRecurring(task) {
            actions.toggleFocus = { environment.routines.toggleFocus(task) }
            actions.isFocus = environment.routines.isFocus(task.id)
        }
        if model.planStore.assignment(for: task.id) != nil {
            actions.unassign = { Task { await model.unassign(task.id) } }
        }
        return actions
    }

    // MARK: List mode

    private func listContent(_ plan: DayPlan, extras: DayPageExtras? = nil, isPreview: Bool = false) -> some View {
        let marks = extras ?? model.currentExtras
        let rows = model.timelineWithGaps(for: plan)
        return List {
            Section {
                // Keep the summary together as in the grid. A text-size change must resize
                // the later cards even when the first one grows beyond the viewport.
                VStack(alignment: .leading, spacing: 12) {
                    summary(plan)
                }
                .fixedSize(horizontal: false, vertical: true)
                .buttonStyle(.borderless)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section {
                let nowIndex = nowTick >= 0 ? model.nowRowIndex(in: rows, on: plan.day) : nil
                if rows.isEmpty { Text("Keine Termine").foregroundStyle(.secondaryText) }
                ForEach(rows.prefix(nowIndex ?? rows.count)) { row in
                    timelineRow(row, plan: plan, marks: marks)
                        .modifier(ListReadingRow(scope: plan.day, rowID: row.id, anchor: isPreview ? nil : readingAnchor))
                        .id(row.id)
                }
                NowRowSlot(model: model, day: plan.day, isShown: nowIndex != nil)
                ForEach(rows.dropFirst(nowIndex ?? rows.count)) { row in
                    timelineRow(row, plan: plan, marks: marks)
                        .modifier(ListReadingRow(scope: plan.day, rowID: row.id, anchor: isPreview ? nil : readingAnchor))
                        .id(row.id)
                }
                // Open AI suggestions in list mode (mockup W3).
                ForEach(plan.suggestions.filter { $0.kind == .block }.sorted { ($0.startMinutes ?? 0) < ($1.startMinutes ?? 0) }) { suggestion in
                    SuggestionRow(suggestion: suggestion)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }
            } header: {
                timelineHeader.textCase(nil)
            }
            TaskSections(model: model, plan: plan, onOpenTask: onOpenTask, onEditRecurring: onEditRecurring,
                         menuActions: plannedActions)
        }
        .listSectionSpacing(.compact)
        .contentMargins(.top, 0, for: .scrollContent)
        .contentMargins(.bottom, 28, for: .scrollContent)
        .modifier(NowListBehavior(model: model, day: plan.day, tick: $nowTick, readingAnchor: readingAnchor,
                                  isEnabled: !isPreview,
                                  openingRowID: rows.first.map { AnyHashable($0.id) }))
    }

    @ViewBuilder
    private func timelineRow(_ row: TimelineRow, plan: DayPlan, marks: DayPageExtras) -> some View {
        switch row {
        case .event(let event):
            EventEntryRow(model: model, plan: plan, event: event, marks: marks) { sheetEntry = .event(event, nil) }
                .contextMenu { eventMenu(event, taskID: nil) }
        case .block(let event, let taskID):
            BlockEntryRow(model: model, plan: plan, event: event, taskID: taskID, marks: marks) {
                sheetEntry = .event(event, taskID)
            }
        case .lunch(let start, let minutes):
            let remaining = model.runningRemaining(range: start..<(start + minutes), on: plan.day)
            Button { sheetEntry = .lunch(day: plan.day, range: start..<(start + minutes)) } label: {
                TimelineLine(time: clock(start, on: plan.day),
                             title: String(localized: "Mittagspause"),
                             detail: remaining.map { NowText.runningDetail(remainingMinutes: $0) } ?? CapacityText.duration(minutes),
                             color: .gray, isRunning: remaining != nil)
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("planning.list.lunch")
        case .travel(let segment):
            TravelRow(segment: segment, transport: segment.transport ?? model.settings.travelTransport,
                      time: clock(segment.range.lowerBound, on: plan.day),
                      event: (plan.events + plan.blocks).first { $0.id == segment.eventID }, model: model)
        case .gap(let range):
            GapLine(text: String(localized: "frei \(clock(range.lowerBound, on: plan.day))–\(clock(range.upperBound, on: plan.day))"))
                .dropDestination(for: String.self) { keys, _ in
                    guard let key = keys.first else { return false }
                    Task { await model.dropTask(key: key, atMinutes: range.lowerBound, on: plan.day) }
                    return true
                }
        }
    }

    /// The event menu of list mode and the all-day row (DL2).
    private func eventMenu(_ event: CalendarEvent, taskID: TaskID?) -> some View {
        EventDeadlineMenu(event: event, model: model, onOpen: { sheetEntry = .event(event, taskID) },
                          onMarkSeries: { markingSeries = event }, onLinkToDeadline: { linkingToDeadline = event },
                          onConfirmUnmark: { unmarking = event })
    }

    private func clock(_ minutes: Int, on day: PlanDay) -> String {
        DateText.time(elapsedMinutes: minutes, on: day, calendar: model.calendar)
    }
}

/// Remaining time today (B1) or the day's capacity; opens the working hours of the day.
struct CapacityCard: View {
    let model: PlanningModel
    let plan: DayPlan
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            details
            if !plan.isPast && !plan.capacity.isDayOff {
                DayPlanBar(plan: plan)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    /// Suggested minutes of the day, counted apart until accepted (mockup V1).
    private var suggestedMinutes: Int { plan.suggestions.compactMap(\.minutes).reduce(0, +) }

    private var details: some View {
        Button(action: onEdit) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        WrappingTextLabel(text: plan.isPast ? String(localized: "Vergangen") : CapacityText.remaining(plan.capacity),
                                          style: .title2, bold: true)
                        if let hours = model.workHours(on: plan.day), !plan.capacity.isDayOff {
                            WrappingTextLabel(text: workWindow(hours), style: .subheadline, color: UIColor(Color.secondaryText))
                        }
                    }
                    Image(systemName: "slider.horizontal.3")
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.secondaryText)
                        .frame(width: 36, height: 36)
                        .background(.quaternary, in: Circle())
                        .accessibilityHidden(true)
                }
                DayCapacityBreakdown(capacity: plan.capacity)
                if !plan.isPast, let hint = CapacityText.untimedDetails(plan.capacity) {
                    WrappingRowLayout(spacing: 6) {
                        WrappingTextLabel(text: hint.workload, style: .caption1, color: UIColor(Color.secondaryText), compact: true)
                        if let overflow = hint.overflow {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.redText)
                                    .accessibilityHidden(true)
                                WrappingTextLabel(text: overflow, style: .caption1, color: UIColor(Color.redText),
                                                  compact: true, bold: true)
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(hint.spoken)
                    if let note = CapacityText.estimateNote(plan.capacity) {
                        WrappingTextLabel(text: note, style: .caption1, color: UIColor(Color.secondaryText))
                    }
                }
                if suggestedMinutes > 0 {
                    let suggested = CapacityText.duration(suggestedMinutes)
                    let freeAfter = CapacityText.duration(PlanningModel.freeAfterAccepting(
                        free: plan.capacity.remainingMinutes ?? plan.capacity.freeMinutes, suggestions: plan.suggestions))
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "clock").font(.caption).foregroundStyle(.secondaryText).accessibilityHidden(true)
                        WrappingTextLabel(text: String(localized: "\(suggested) vorgeschlagen · nach dem Übernehmen \(freeAfter) frei"),
                                          style: .caption1, color: UIColor(Color.secondaryText))
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.DayPlanner.capacity)
        .accessibilityHint("Arbeitszeit an diesem Tag ändern")
    }

    private func workWindow(_ hours: WorkHours) -> String {
        let elapsed = Int(model.now().timeIntervalSince(plan.day.startDate(in: model.calendar)) / 60)
        let end = plan.day.elapsedMinutes(forWallMinutes: hours.endMinutes, calendar: model.calendar)
        return CapacityText.workWindow(plan.capacity, hours: hours,
                                       isAfterWork: plan.capacity.remainingMinutes != nil && elapsed >= end, clock: clock)
    }

    private func clock(_ minutes: Int) -> String {
        DateText.time(minutes: minutes, calendar: model.calendar)
    }
}

/// Keep the evening shortcuts together, separate from the two ways of proposing a day plan.
private struct DayRoutineLinks: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: PlanningModel
    let plan: DayPlan

    var body: some View {
        let leftovers = model.showsLeftoverLine(overbooked: plan.capacity.untimedMinutes > plan.capacity.freeMinutes)
        let wrapUp = environment.routines.eveningLine != nil
        if model.eveningEntry != nil || leftovers || wrapUp {
            VStack(alignment: .leading, spacing: 6) {
                if let entry = model.eveningEntry {
                    eveningLine(entry)
                    if leftovers || wrapUp { Divider() }
                }
                if leftovers {
                    LeftoverLine(count: model.openFromToday.count) { environment.routines.openLeftover() }
                    if wrapUp { Divider() }
                }
                if wrapUp { wrapUpLine }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var wrapUpLine: some View {
        let routines = environment.routines
        let isDone = routines.eveningLine?.isDone == true
        return shortcut(title: String(localized: "Tagesabschluss"), detail: routines.captureEveningDetail(routines.eveningDay),
                        icon: isDone ? "checkmark.circle.fill" : "bed.double", tint: isDone ? .green : .accentColor) {
            routines.openEvening()
        }
        .accessibilityHint("Öffnet den Tagesabschluss")
    }

    /// The shortcut only shows the next planning day. A separate action starts planning.
    private func eveningLine(_ entry: PlanningModel.EveningEntry) -> some View {
        let title = DayPanelText.eveningTitle(day: entry.day, today: model.today, calendar: model.calendar)
        let detail = DayPanelText.eveningDetail(day: entry.day, freeMinutes: entry.freeMinutes, leftCount: entry.leftCount,
                                               calendar: model.calendar)
        return shortcut(title: title, detail: detail, icon: "moon.stars") {
            model.jump(to: entry.day)
        }
        .accessibilityIdentifier(AccessibilityID.DayPlanner.tomorrow)
    }

    private func shortcut(title: String, detail: String, icon: String, tint: Color = .accentColor,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(.secondaryText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondaryText)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Below the timeline: planned tasks (list mode), "Heute offen, nicht zugeordnet" and "Überfällig"
/// (design §13.15 D1, user feedback 2026-11-18). Recurring reminders appear in these sections with their effort.
struct TaskSections: View {
    let model: PlanningModel
    let plan: DayPlan
    var showsPlanned = true
    let onOpenTask: (TaskID) -> Void
    let onEditRecurring: (RecurringItem, PlanDay) -> Void
    let menuActions: (TaskItem) -> TaskMenuActions
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        let today = model.today
        // The due section already explains how to commit the first task.
        if showsPlanned && (!plan.assigned.isEmpty || plan.openToday.isEmpty) {
            Section {
                if plan.assigned.isEmpty {
                    WrappingTextLabel(text: DayPanelText.emptyPlannedHint(day: plan.day, today: today, calendar: model.calendar),
                                      style: .subheadline, color: UIColor(Color.secondaryText))
                }
                ForEach(plan.assigned) { task in taskRow(task, isPastDue: plan.isPastDue.contains(task.id)) }
            } header: {
                // The tone `secondaryText` instead of the system grey of a section header (3.3:1 on the grouped background).
                Text("Geplant ohne Uhrzeit").foregroundStyle(.secondaryText)
            }
        }
        let leftovers = model.leftovers(on: plan.day)
        if !leftovers.isEmpty {
            Section {
                ForEach(leftovers) { task in commitRow(task, moves: true) }
            } header: {
                let stacked = typeSize >= .xxLarge
                let layout = stacked
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout())
                layout {
                    Text("Von heute übrig").foregroundStyle(.secondaryText)
                    if !stacked { Spacer(minLength: 0) }
                    Button(DayPanelText.moveAllTitle(day: plan.day, today: today, calendar: model.calendar)) {
                        let day = plan.day
                        Task { await model.moveTasks(leftovers.map(\.id), to: day) }
                    }
                    .textCase(nil)
                }
            }
        }
        // Today only: the rule for resting and due waiting tasks always reads today (A1).
        if plan.day == today {
            FollowUpSection(model: model, onOpenTask: onOpenTask, menuActions: menuActions)
        }
        if !plan.openToday.isEmpty {
            Section {
                ForEach(plan.openToday) { task in commitRow(task) }
            } header: {
                WrappingTextLabel(text: DayPanelText.dueSectionTitle(day: plan.day, today: today, calendar: model.calendar),
                                  style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
            } footer: {
                WrappingTextLabel(text: DayPanelText.commitFooter(day: plan.day, today: today, calendar: model.calendar),
                                  style: .footnote, color: UIColor(Color.secondaryText))
            }
        }
        if model.showsOverdue(on: plan.day), !model.overdue.isEmpty {
            Section {
                ForEach(model.overdue) { task in commitRow(task, overdue: true) }
            } header: {
                WrappingTextLabel(text: String(localized: "Überfällig"), style: .subheadline,
                                  color: UIColor(Color.secondaryText), bold: true)
            }
        }
        if plan.day == today, model.dormantCount > 0 {
            Section {
                DormantHintRow(count: model.dormantCount, nextFollowUp: model.nextFollowUpDay, calendar: model.calendar) {
                    environment.showWaiting()
                }
            }
        }
    }

    private func taskRow(_ task: TaskItem, isPastDue: Bool) -> some View {
        PlannedTaskRow(task: task, isPastDue: isPastDue, isFocus: isFocus(task.id))
            .contentShape(Rectangle())
            .onTapGesture { onOpenTask(task.id) }
            .contextMenu { TaskContextMenu(item: task, actions: menuActions(task)) }
    }

    /// The waiting badge of a task that stays on the page although it waits: "wartet auf …", or the follow-up line when that is due.
    private func waitingNote(for task: TaskItem) -> String? {
        DayWaitingText.rowNote(state: model.taskList.waitingState(of: task), info: model.taskList.waitingMarks[task.id.key],
                               today: model.today, calendar: model.calendar)
    }

    /// The star of a focus task; only in the plan of today.
    private func isFocus(_ id: TaskID) -> Bool { plan.day == model.today && model.focusTaskIDs.contains(id) }

    /// A task that is not yet committed to the shown day, with its effort for recurring reminders and the commit
    /// button ("Heute", "Morgen", "Einplanen"); leftovers from today move with their blocks (`moves`).
    private func commitRow(_ task: TaskItem, overdue: Bool = false, moves: Bool = false) -> some View {
        let recurring = model.recurringItem(for: task, on: plan.day)
        let title = DayPanelText.commitTitle(day: plan.day, today: model.today, calendar: model.calendar)
        return AdaptiveValueRow {
            VStack(alignment: .leading, spacing: 2) {
                WrappingTextLabel(text: (recurring != nil ? "↻ " : "") + (isFocus(task.id) ? "★ " : "") + task.title)
                WrappingRowLayout(spacing: 6) {
                    if let recurring, recurring.minutes > 0 {
                        Text("\(CapacityText.duration(recurring.minutes)) reserviert")
                    } else if let minutes = task.estimateMinutes {
                        Text(EstimateHours.text(minutes: minutes))
                    }
                    if overdue, let due = task.due {
                        let date = DueText.text(due, now: model.now(), calendar: model.calendar)
                        WrappingTextLabel(text: String(localized: "fällig \(date)"), style: .footnote,
                                          color: UIColor(Color.redText), compact: true, bold: true)
                    } else if overdue, let planned = model.planStore.assignment(for: task.id) {
                        let date = planned.startDate(in: model.calendar).formatted(.dateTime.weekday(.abbreviated).day().month())
                        WrappingTextLabel(text: String(localized: "geplant \(date)"), style: .footnote,
                                          color: UIColor(Color.orangeText), compact: true, bold: true)
                    }
                    if let note = waitingNote(for: task) { Label(note, systemImage: "hourglass") }
                }
                .font(.caption).foregroundStyle(.secondaryText)
            }
        } value: {
            Button {
                let day = plan.day
                Task {
                    if moves { await model.moveTask(task.id, to: day) } else { await model.commitToShownDay(task.id) }
                }
            } label: {
                WrappingTextLabel(text: title, compact: true)
                    .frame(minHeight: 32)
            }
            .buttonStyle(.bordered).tint(.primary)
            .accessibilityLabel(title)
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpenTask(task.id) }
        .contextMenu { TaskContextMenu(item: task, actions: menuActions(task)) }
    }
}

/// A free stretch in the timeline; tasks can be dropped on it (mockup C2).
private struct GapLine: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var timeColumnWidth: CGFloat = 48

    var body: some View {
        HStack(spacing: 10) {
            WrappingTextLabel(text: text, style: .caption1, color: UIColor(Color.secondaryText))
                .padding(.leading, 14)
            Image(systemName: "plus.circle.dashed")
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 28)
        .fixedSize(horizontal: false, vertical: true)
        .background(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [3]))
                .frame(width: 4)
        }
        .padding(.leading, typeSize.isAccessibilitySize ? 0 : timeColumnWidth + 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(text), Aufgabe hier ablegen"))
    }
}

/// A planned task without time (day and week views).
struct PlannedTaskRow: View {
    let task: TaskItem
    let isPastDue: Bool
    /// The task is today's focus: a star next to the title.
    var isFocus = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text((isFocus ? "★ " : "") + task.title).fixedSize(horizontal: false, vertical: true)
                WrappingRowLayout(spacing: 6) {
                    Text(EstimateHours.text(minutes: task.estimateMinutes))
                    if isPastDue { Label("nach Fälligkeit", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orangeText) }
                }
                .font(.caption).foregroundStyle(.secondaryText)
            }
            Spacer()
            if let priority = task.priority {
                Text(priority.label).font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(priority == .p1 ? Color.red.opacity(0.25) : Color.secondary.opacity(0.2), in: Capsule())
            }
        }
        .draggable(task.id.key)
    }
}
