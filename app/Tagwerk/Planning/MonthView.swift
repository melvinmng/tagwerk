import SwiftUI
import TagwerkCore

/// Month grid with a load bar and separate marks for deadlines and suggestions.
struct MonthView: View {
    @Bindable var model: PlanningModel
    @Environment(AppEnvironment.self) private var environment
    @State private var drawerHandleHeight: CGFloat = 58
    let onSelectDay: (PlanDay) -> Void
    let onOpenEvent: (CalendarEvent) -> Void
    let onOpenTask: (TaskID) -> Void
    let deadlineActions: DeadlineActions
    @State private var newEventDay: PlanDay?
    @State private var hoursDay: PlanDay?
    @State private var planningDay: PlanDay?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    var body: some View {
        ScrollView {
            if model.days.contains(where: { !$0.isPast }) {
                AIPlanBar(scope: .month)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
            }
            if environment.settings.deadlineForecastEnabled, model.anchor.year > model.today.year
                || (model.anchor.year == model.today.year && model.anchor.month >= model.today.month) {
                DeadlineForecastEntry(scope: .month(containing: model.anchor, calendar: model.calendar))
                    .padding(.horizontal)
                    .padding(.vertical, 8)
            }
            // The container wraps only the grid: the vertical scroll view stays the one the navigation bar tracks, and the
            // swipe over the day below keeps stepping the selected day.
            PagedContainer(canGoBack: true, canGoForward: true, isLocked: false, contentID: { model.days.first?.day },
                           sizesToCurrentPage: true,
                           onPage: { model.step($0.step) }, onPrevailingPage: { model.titlePreviewStep = $0?.step },
                           onBlockedEdge: {}) { slot in
                switch slot {
                case .current: monthGrid
                case .previous: monthPreview(step: -1)
                case .next: monthPreview(step: 1)
                case .arrived: MonthPagePreview(model: model, anchor: model.anchor)
                }
            }

            MonthLegend()
                .padding(.horizontal)
                .padding(.top, 8)

            if let plan = model.days.first(where: { $0.day == model.monthSelection }) {
                MonthDayDetail(model: model, plan: plan, onOpenDay: { onSelectDay(plan.day) },
                               onOpenEvent: onOpenEvent, onOpenTask: onOpenTask, deadlineActions: deadlineActions)
                    .padding(.horizontal)
                    .padding(.top, 12)
                    .contentShape(Rectangle())
                    .simultaneousGesture(pageSwipeGesture { model.stepSelectedDay($0.step) })  // over the day: the day
            }

            let deadlines = model.days.filter { $0.day != model.monthSelection }.flatMap(\.deadlines)
            if !deadlines.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Fristen an anderen Tagen").font(.headline)
                    ForEach(deadlines) { deadline in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(deadline.day.startDate(in: model.calendar).formatted(.dateTime.day().month(.abbreviated)))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondaryText)
                            DeadlineLine(deadline: deadline)
                        }
                        .deadlineInteractions(deadline, model: model, actions: deadlineActions)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: model.unplanned.isEmpty ? 0 : drawerHandleHeight + 8)
        }
        .overlay(alignment: .bottom) { UnplannedDrawer(model: model, handleHeight: $drawerHandleHeight) }
        .sheet(item: $newEventDay) { day in NewEventSheet(model: model, day: day) }
        .sheet(item: $hoursDay) { day in
            DayOverrideSheet(day: day, model: model) { value in
                model.setDayOverride(value, on: day)
                Task { await model.reload() }
            }
        }
        .sheet(item: $planningDay) { day in PlanTaskPicker(model: model, day: day) }
    }

    /// Weekday header and the days of the shown month, with load bars and marks.
    private var monthGrid: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            MonthWeekdayLabels(calendar: model.calendar)
            ForEach(model.days) { plan in
                // First tap selects the day (mockup E1); a second tap opens it in "Tag".
                Button {
                    if model.monthSelection == plan.day { onSelectDay(plan.day) } else { model.selectedDay = plan.day }
                } label: { cell(plan) }
                    .buttonStyle(.plain)
                    .contextMenu { dayMenu(plan.day) }
                    .dropDestination(for: String.self) { keys, _ in
                        let ids = keys.compactMap(TaskID.init(key:))
                        Task { await model.assignTasks(ids, to: plan.day) }
                        return !ids.isEmpty
                    }
            }
        }
        .padding(.horizontal)
        .contentShape(Rectangle())
    }

    /// The month before or after the shown one, as a plain page.
    private func monthPreview(step: Int) -> some View {
        MonthPagePreview(model: model, anchor: PlanHeaderText.shiftedAnchor(scope: .month, anchor: model.anchor, step: step,
                                                                          calendar: model.calendar))
    }

    @ViewBuilder
    private func dayMenu(_ day: PlanDay) -> some View {
        Button("Tag öffnen", systemImage: "calendar.day.timeline.left") { onSelectDay(day) }
        Button("Aufgabe hier einplanen …", systemImage: "calendar.badge.plus") { planningDay = day }
        Button("Neuer Termin", systemImage: "plus") { newEventDay = day }
        Button("Arbeitszeit an diesem Tag …", systemImage: "clock") { hoursDay = day }
    }

    private func cell(_ plan: DayPlan) -> some View {
        let hasDeadline = !plan.deadlines.isEmpty
        let selected = plan.day == model.monthSelection
        let capacity = CapacityText.summaryWithUntimed(plan.capacity)
        let description = hasDeadline ? String(localized: "Deadline, \(capacity)") : capacity
        let details = plan.suggestions.isEmpty ? description : description + ", " + String(localized: "\(plan.suggestions.count) Vorschläge")
        return MonthDateCell(day: plan.day, inMonth: plan.day.month == model.anchor.month, today: plan.day == model.today,
                             selected: selected, plan: plan)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(plan.day.startDate(in: model.calendar).formatted(date: .complete, time: .omitted))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityValue(details)
    }
}

private struct MonthLegend: View {
    @State private var expanded = false
    @ScaledMetric(relativeTo: .subheadline) private var sampleWidth = 28.0

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                row("Heute · Rahmen") {
                    Color.clear.frame(height: sampleWidth)
                        .modifier(MonthDateHighlight(today: true, selected: false))
                }
                row("Ausgewählter Tag · farbige Fläche") {
                    Color.clear.frame(height: sampleWidth)
                        .modifier(MonthDateHighlight(today: false, selected: true))
                }
                ForEach(MonthSymbol.allCases, id: \.self) { mark in
                    row(mark.caption) { mark.icon }
                }
                row("Auslastung durch Zeitblöcke") { CapacityTrack(ratio: 0.6, overbooked: false) }
                row("Überbucht · roter Balken") { CapacityTrack(ratio: 1, overbooked: true) }
            }
            .padding(.vertical, 6)
        } label: {
            Text("Kalenderzeichen")
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44, alignment: .leading)
        }
    }

    private func row(_ caption: LocalizedStringKey, @ViewBuilder sample: () -> some View) -> some View {
        HStack(spacing: 12) {
            sample().frame(width: sampleWidth).accessibilityHidden(true)
            Text(caption).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Entries of the day picked in the month (mockup E1).
private struct MonthDayDetail: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: PlanningModel
    let plan: DayPlan
    let onOpenDay: () -> Void
    let onOpenEvent: (CalendarEvent) -> Void
    let onOpenTask: (TaskID) -> Void
    let deadlineActions: DeadlineActions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.day.startDate(in: model.calendar).formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.headline)
                Text(CapacityText.summaryWithUntimed(plan.capacity)).font(.subheadline)
                    .foregroundStyle(CapacityText.isOverloaded(plan.capacity) ? Color.redText : Color.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            let content = model.weekContent(for: plan)
            ForEach(content.deadlines) { deadline in
                DeadlineLine(deadline: deadline)
                    .deadlineInteractions(deadline, model: model, actions: deadlineActions)
            }
            ForEach(content.allDay) { event in
                Button { onOpenEvent(event) } label: {
                    TimelineLine(allDay: event, source: plan.copySources[event.id],
                                 reminderMark: model.reminderMark(for: event, taskID: plan.links[event.id]))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ForEach(content.timed) { entry in
                if let deadline = entry.deadline {
                    timedEventLabel(entry.event, deadline: deadline)
                        .deadlineInteractions(deadline, model: model, actions: deadlineActions)
                } else {
                    Button { onOpenEvent(entry.event) } label: { timedEventLabel(entry.event) }
                        .buttonStyle(.plain)
                }
            }
            ForEach(plan.assigned) { task in
                Button { onOpenTask(task.id) } label: {
                    Label(task.title, systemImage: "circle")
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ForEach(plan.suggestions) { suggestion in SuggestionRow(suggestion: suggestion) }
            if !content.hasEntries && plan.assigned.isEmpty && content.deadlines.isEmpty
                && plan.suggestions.isEmpty {
                Text("Nichts geplant").font(.subheadline).foregroundStyle(.secondaryText)
            }
            Button("Tag öffnen ›", action: onOpenDay).font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func timedEventLabel(_ event: CalendarEvent, deadline: ImportantDeadline? = nil) -> some View {
        let time = MonthEventTime(event, calendar: model.calendar)
        let stacked = typeSize >= .xxLarge || time?.spansDays == true
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            if let time {
                Text("\(time.start)–\(time.end)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: !stacked, vertical: true)
                    .accessibilityLabel(Text("\(time.start) bis \(time.end)"))
            }
            HStack(alignment: .firstTextBaseline) {
                if let deadline {
                    DeadlineLine(deadline: deadline)
                } else {
                    WrappingTextLabel(text: event.title)
                }
                if let mark = model.reminderMark(for: event, taskID: plan.links[event.id]) {
                    EventReminderMarkView(mark: mark).font(.caption).layoutPriority(1)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Picks an unplanned task for a day (month day menu).
struct PlanTaskPicker: View {
    let model: PlanningModel
    let day: PlanDay
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            let sections = model.unplannedSections(search: search)
            List(sections.dueInRange + sections.other) { task in
                Button {
                    AppTelemetry.client.record(.planningAssign)
                    Task { await model.assign(task.id, to: day) }
                    dismiss()
                } label: {
                    TaskChoiceLabel(task: task, symbol: "calendar.badge.plus", titleOverride: BlockPlanner.blockTitle(for: task))
                }
                .foregroundStyle(.primary)
            }
            .overlay {
                if sections.dueInRange.isEmpty && sections.other.isEmpty {
                    if search.isEmpty { ContentUnavailableView("Keine ungeplanten Aufgaben", systemImage: "checkmark.circle") }
                    else { ContentUnavailableView.search(text: search) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .adaptiveListSearch(text: $search, prompt: Text("Titel, Liste, Unterprojekt, #42 oder ABC-7"))
            .autocorrectionDisabled()
            .navigationTitle(day.startDate(in: model.calendar).formatted(.dateTime.weekday(.abbreviated).day().month()))
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } } }
        }
    }
}

extension PlanDay: @retroactive Identifiable {
    public var id: PlanDay { self }
}
