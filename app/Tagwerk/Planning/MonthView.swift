import SwiftUI
import TagwerkCore

/// Month grid with a load bar and separate marks for deadlines and suggestions.
struct MonthView: View {
    @Bindable var model: PlanningModel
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
            AIPlanBar(scope: .month)
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal)
                .padding(.bottom, 8)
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
            DayOverrideSheet(day: day, calendar: model.calendar, current: model.workHours(on: day)) { value in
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

    private func suggestionSymbol(_ plan: DayPlan) -> String {
        if plan.suggestions.contains(where: { $0.kind == .dayChange }) { return "clock.badge" }
        if plan.suggestions.contains(where: { $0.kind == .move }) { return "arrow.uturn.right" }
        return "sparkles"
    }

    private func cell(_ plan: DayPlan) -> some View {
        let inMonth = plan.day.month == model.anchor.month
        let hasDeadline = !plan.deadlines.isEmpty
        let selected = plan.day == model.monthSelection
        let today = plan.day == model.today
        return VStack(spacing: 4) {
            Text("\(plan.day.day)")
                .font(.callout.weight(today || selected ? .bold : .regular))
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(hasDeadline ? Color.redText : (inMonth ? Color.primary : Color.secondaryText))
            HStack(spacing: 3) {
                if hasDeadline { Image(systemName: "flag.fill").foregroundStyle(.redText) }
                if !plan.suggestions.isEmpty {
                    Image(systemName: suggestionSymbol(plan)).foregroundStyle(.assistantAccent)
                }
                CapacityBar(capacity: plan.capacity).frame(maxWidth: 26)
            }
            .font(.system(size: 10, weight: .semibold))
            .frame(height: 12)
            .padding(.horizontal, 3)
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
        .background(selected ? Color.accentColor.opacity(0.14) : (hasDeadline ? Color.red.opacity(0.08) : .clear),
                    in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            if today { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 2) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plan.day.startDate(in: model.calendar).formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityValue(hasDeadline ? String(localized: "Deadline, \(CapacityText.summaryWithUntimed(plan.capacity))")
                            : CapacityText.summaryWithUntimed(plan.capacity))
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
            ForEach(plan.deadlines) { deadline in
                DeadlineLine(deadline: deadline)
                    .deadlineInteractions(deadline, model: model, actions: deadlineActions)
            }
            // All-day events of deadline calendars already appear as deadlines above.
            ForEach((model.allDayEvents(for: plan) + (plan.events + plan.blocks).filter { !$0.isAllDay })
                .sorted { $0.start < $1.start }) { event in
                Button { onOpenEvent(event) } label: {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                    layout {
                        Text(event.isAllDay ? String(localized: "ganztägig") : event.start.formatted(date: .omitted, time: .shortened))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondaryText)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(minWidth: 64, alignment: .leading)
                        HStack(alignment: .firstTextBaseline) {
                            Text(event.title).fixedSize(horizontal: false, vertical: true)
                            if let mark = model.reminderMark(for: event, taskID: plan.links[event.id]) {
                                EventReminderMarkView(mark: mark).font(.caption).layoutPriority(1)
                            }
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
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
            if plan.events.isEmpty && plan.blocks.isEmpty && plan.assigned.isEmpty && plan.deadlines.isEmpty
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
}

/// Picks an unplanned task for a day (month day menu).
private struct PlanTaskPicker: View {
    let model: PlanningModel
    let day: PlanDay
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            let sections = model.unplannedSections(search: search)
            List(sections.dueInRange + sections.other) { task in
                Button(task.title) {
                    Task { await model.assign(task.id, to: day) }
                    dismiss()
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
            .searchable(text: $search, prompt: "Aufgabe suchen")
            .navigationTitle(day.startDate(in: model.calendar).formatted(.dateTime.weekday(.abbreviated).day().month()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } } }
        }
    }
}

extension PlanDay: @retroactive Identifiable {
    public var id: PlanDay { self }
}
