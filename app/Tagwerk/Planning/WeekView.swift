import SwiftUI
import TagwerkCore

/// Week view (mockup b-A, #259): the days as sections with capacity, then everything the day list shows in the same rows:
/// date-only deadlines, all-day events, the timeline and planned tasks without a time; drop targets.
struct WeekView: View {
    @Environment(AppEnvironment.self) private var environment
    @Bindable var model: PlanningModel
    @State private var drawerHandleHeight: CGFloat = 58
    let onOpenTask: (TaskID) -> Void
    let onShowTask: (TaskID) -> Void
    let menuActions: (TaskItem) -> TaskMenuActions
    let deadlineActions: DeadlineActions
    @State private var targetedDay: PlanDay?
    /// The sheet of an event or block, opened as in the day view, and the event menu's questions (series, deadline, removal).
    @State private var sheetEntry: DayEntry?
    @State private var markingSeries: CalendarEvent?
    @State private var linkingToDeadline: CalendarEvent?
    @State private var unmarking: CalendarEvent?

    private func incomingMoves(to day: PlanDay) -> [PlanSuggestion] {
        model.suggestionBatches.flatMap(\.suggestions).filter { $0.kind == .move && $0.day == day && $0.fromDay != day }
    }

    var body: some View {
        PagedContainer(canGoBack: true, canGoForward: true, isLocked: false, contentID: { model.days.first?.day },
                       onPage: { model.step($0.step) }, onPrevailingPage: { model.titlePreviewStep = $0?.step },
                       onBlockedEdge: {}) { slot in
            switch slot {
            case .current: weekList
            case .previous: weekPreview(offset: -7)
            case .next: weekPreview(offset: 7)
            case .arrived: weekPreview(offset: 0)
            }
        }
        .sheet(item: $sheetEntry) { entry in EntrySheet(entry: entry, model: model, onShowTask: onShowTask) }
        .sheet(item: $linkingToDeadline) { event in DeadlinePickerSheet(event: event, model: model) }
        .seriesMarkQuestion(isPresented: Binding(get: { markingSeries != nil }, set: { if !$0 { markingSeries = nil } }),
                            event: markingSeries, model: model)
        .unmarkConfirmation(event: $unmarking, model: model, undo: environment.undo)
    }

    /// The neighbouring week while the page is dragged; `offset` counts days from the shown week.
    private func weekPreview(offset: Int) -> some View {
        let start = model.range.lowerBound.adding(days: offset, calendar: model.calendar)
        let plans = (0..<7).compactMap { model.neighbourPlans[start.adding(days: $0, calendar: model.calendar)] }
        return WeekPagePreview(model: model, weekStart: start, plans: plans)
    }

    private var weekList: some View {
        List {
            if model.days.contains(where: { !$0.isPast }) {
                Section {
                    AIPlanBar(scope: .week)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }
            if environment.settings.deadlineForecastEnabled, model.range.upperBound >= model.today {
                Section { DeadlineForecastEntry(scope: .calendar(model.range)) }
            }
            let marks = model.currentExtras
            ForEach(model.days) { plan in
                let content = model.weekContent(for: plan)
                Section {
                    ForEach(content.weekRows) { row in
                        switch row {
                        case .deadline(let deadline):
                            WeekDeadlineLine(deadline: deadline, calendar: model.calendar)
                                .deadlineInteractions(deadline, model: model, actions: deadlineActions)
                                .planningListRow()
                        case .allDay(let event):
                            allDayRow(event, plan: plan).planningListRow()
                        case .timed(let entry):
                            entryRow(entry, plan: plan, marks: marks).planningListRow()
                        }
                    }
                    ForEach(plan.suggestions.filter { $0.kind != .move }) { suggestion in
                        SuggestionRow(suggestion: suggestion)
                            .listRowInsets(.vertical, 4)
                            .planningListRow()
                    }
                    // The target side of moves from other days (proposal §5).
                    ForEach(incomingMoves(to: plan.day)) { suggestion in
                        MoveGhostRow(suggestion: suggestion)
                            .listRowInsets(.vertical, 4)
                            .planningListRow()
                    }
                    ForEach(plan.suggestions.filter { $0.kind == .move && !plan.assigned.map(\.id.key).contains($0.taskKey) }) { move in
                        MoveSuggestionRow(suggestion: move)
                            .listRowInsets(.vertical, 4)
                            .planningListRow()
                    }
                    ForEach(plan.assigned) { task in
                        if let move = plan.suggestions.first(where: { $0.kind == .move && $0.taskKey == task.id.key }) {
                            MoveSuggestionRow(suggestion: move)
                                .listRowInsets(.vertical, 4)
                                .planningListRow()
                        } else {
                            PlannedTaskRow(task: task, isPastDue: plan.isPastDue.contains(task.id))
                                .contentShape(Rectangle())
                                .draggable(task.id.key)  // mockup WT1: drag to another day
                                .onTapGesture { onOpenTask(task.id) }
                                .contextMenu { TaskContextMenu(item: task, actions: plannedActions(task)) }
                                .planningListRow()
                        }
                    }
                    if !content.hasEntries && plan.assigned.isEmpty && content.deadlines.isEmpty && plan.suggestions.isEmpty
                        && incomingMoves(to: plan.day).isEmpty {
                        Text(targetedDay == plan.day ? "Hier ablegen" : "Nichts geplant")
                            .foregroundStyle(.secondaryText).font(.subheadline)
                    }
                } header: {
                    WeekDayHeader(plan: plan, calendar: model.calendar, isToday: plan.day == model.today)
                        .textCase(nil)
                }
                .dropDestination(for: String.self) { keys, _ in
                    let ids = keys.compactMap(TaskID.init(key:))
                    AppTelemetry.client.record(.planningAssign)
                    Task { await model.moveTasks(ids, to: plan.day) }
                    return !ids.isEmpty
                } isTargeted: { targeted in
                    targetedDay = targeted ? plan.day : (targetedDay == plan.day ? nil : targetedDay)
                }
            }
        }
        .contentMargins(.top, 8, for: .scrollContent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: model.unplanned.isEmpty ? 0 : drawerHandleHeight + 8)
        }
        .overlay(alignment: .bottom) { UnplannedDrawer(model: model, handleHeight: $drawerHandleHeight) }
    }

    // MARK: Rows

    private func plannedActions(_ task: TaskItem) -> TaskMenuActions {
        var actions = menuActions(task)
        if model.planStore.assignment(for: task.id) != nil {
            actions.unassign = { Task { await model.unassign(task.id) } }
        }
        return actions
    }

    /// An all-day event: the row of the day list without a time, "Ganztägig" as its detail.
    private func allDayRow(_ event: CalendarEvent, plan: DayPlan) -> some View {
        Button { sheetEntry = .event(event, plan.links[event.id]) } label: {
            TimelineLine(allDay: event, source: plan.copySources[event.id],
                         reminderMark: model.reminderMark(for: event, taskID: plan.links[event.id]))
        }
        .foregroundStyle(.primary)
        .contextMenu { eventMenu(event, taskID: plan.links[event.id], deadline: nil) }
    }

    /// An event or a time block with its trips: the rows of the day list, one row per entry.
    @ViewBuilder
    private func entryRow(_ entry: WeekEntry, plan: DayPlan, marks: DayPageExtras) -> some View {
        if let taskID = entry.taskID {
            BlockEntryRow(model: model, plan: plan, event: entry.event, taskID: taskID, marks: marks, trips: entry.trips) {
                sheetEntry = .event(entry.event, taskID)
            }
        } else {
            EventEntryRow(model: model, plan: plan, event: entry.event, marks: marks, trips: entry.trips) {
                sheetEntry = .event(entry.event, nil)
            }
            .contextMenu { eventMenu(entry.event, taskID: nil, deadline: entry.deadline) }
        }
    }

    /// The menu of the day list's event rows; an event that is a deadline keeps the entry of its deadline line.
    @ViewBuilder
    private func eventMenu(_ event: CalendarEvent, taskID: TaskID?, deadline: ImportantDeadline?) -> some View {
        EventDeadlineMenu(event: event, model: model, onOpen: { sheetEntry = .event(event, taskID) },
                          onMarkSeries: { markingSeries = event }, onLinkToDeadline: { linkingToDeadline = event },
                          onConfirmUnmark: { unmarking = event })
        if let deadline {
            Button("Zum Tag springen", systemImage: "arrow.right") { deadlineActions.showDay(deadline.day) }
            Button("Termin zuordnen …", systemImage: "link") { deadlineActions.prepare(deadline) }
        }
    }
}

/// A task or epic with a due time shares the timeline clock column without inventing an end time.
struct WeekDeadlineLine: View {
    let deadline: ImportantDeadline
    let calendar: Calendar

    var body: some View {
        if let time = deadline.time {
            TimelineLine(time: DateText.time(time, calendar: calendar), title: "⚑ " + deadline.title,
                         detail: DeadlineText(calendar: calendar).timelineMark(isMarked: deadline.kind == .markedEvent),
                         color: .red)
                .frame(minHeight: 44)
        } else {
            DeadlineLine(deadline: deadline)
        }
    }
}

/// A deadline in the week and the month: flag, title and the mark "markiert" (DL2).
struct DeadlineLine: View {
    let deadline: ImportantDeadline

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: deadline.kind == .epic ? "diamond.fill" : "flag.fill")
                .font(.caption).foregroundStyle(.redText)
                .accessibilityLabel("Deadline")
            VStack(alignment: .leading, spacing: 3) {
                Text(deadline.title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if deadline.kind == .markedEvent { DeadlineBadge(text: String(localized: "markiert")) }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Keep the date legible next to long capacity and overload summaries, also while paging.
struct WeekDayHeader: View {
    let plan: DayPlan
    let calendar: Calendar
    let isToday: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stacked = typeSize.isAccessibilitySize || plan.capacity.untimedCount > 0
        VStack(alignment: .leading, spacing: 5) {
            let layout = stacked
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            layout {
                Text(plan.day.startDate(in: calendar).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isToday ? Color.accentColor : Color.primary)
                    .fixedSize(horizontal: !stacked, vertical: true)
                if !stacked { Spacer(minLength: 0) }
                Text(CapacityText.summaryWithUntimed(plan.capacity))
                    .font(.caption)
                    .multilineTextAlignment(stacked ? .leading : .trailing)
                    .foregroundStyle(CapacityText.isOverloaded(plan.capacity) ? Color.redText : Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if plan.capacity.plannedMinutes > 0 { CapacityBar(capacity: plan.capacity) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
