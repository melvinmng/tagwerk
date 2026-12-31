import SwiftUI
import TagwerkCore

/// Drawer of unplanned tasks for week and month (mockup D1): three heights, search, tasks due in the shown
/// range first. Rows can be dragged onto days; "＋" plans without dragging. An inset panel instead of a sheet,
/// so dragging onto the days behind it keeps working.
struct UnplannedDrawer: View {
    let model: PlanningModel
    @Binding var handleHeight: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var height: Height = .collapsed
    @State private var search = ""
    @FocusState private var isSearching: Bool
    @GestureState private var dragOffset: CGFloat = 0

    enum Height: CaseIterable {
        case collapsed, medium, large

        /// The handle always stays reachable, including in landscape and above the keyboard.
        func points(available: CGFloat, handle: CGFloat) -> CGFloat {
            let maximum = min(available, max(560, handle + 240))
            switch self {
            case .collapsed: return min(available, handle)
            case .medium: return min(maximum, max(handle + 120, min(320, available * 0.6)))
            case .large: return maximum
            }
        }

        /// The height after a request: a closed drawer opens to the middle, an open one stays as it is.
        var afterRequest: Height { self == .collapsed ? .medium : self }
    }

    struct OtherTasksPage {
        private static let size = 200
        private var limit = Self.size

        func visibleTasks(in tasks: [TaskItem]) -> ArraySlice<TaskItem> { tasks.prefix(limit) }
        func hasMore(in tasks: [TaskItem]) -> Bool { tasks.count > limit }
        mutating func showMore() { limit += Self.size }
    }

    var body: some View {
        if !model.unplanned.isEmpty {
            GeometryReader { proxy in
                let available = proxy.size.height
                let collapsed = Height.collapsed.points(available: available, handle: handleHeight)
                let full = Height.large.points(available: available, handle: handleHeight)
                let visible = height.points(available: available, handle: handleHeight) - dragOffset
                let extent = max(collapsed, min(full, visible))
                VStack(spacing: 0) {
                    handle(available: available)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { handleHeight = $0 }
                    if height != .collapsed || dragOffset < 0 {
                        UnplannedDrawerContent(model: model, search: $search, isSearching: $isSearching)
                            .frame(height: max(0, extent - collapsed), alignment: .top)
                            .clipped()
                            .allowsHitTesting(height != .collapsed)
                            .accessibilityHidden(height == .collapsed)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
                .frame(height: extent, alignment: .top)
                .background(Color(.secondarySystemGroupedBackground))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18))
                .overlay {
                    UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18)
                        .strokeBorder(Color(.separator), lineWidth: 0.5)
                }
                .clipped()
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(reduceMotion ? nil : .interactiveSpring(response: 0.32, dampingFraction: 0.86), value: height)
            }
            .onChange(of: isSearching) { _, searching in if searching { height = .large } }
            .onChange(of: height) { _, value in if value == .collapsed { isSearching = false } }
            .onAppear(perform: serveRequest)
            .onChange(of: model.unplannedDrawerRequests) { serveRequest() }
        }
    }

    /// Opens the drawer for a request of the link or the widget "Ungeplant"; an open drawer stays as it is.
    private func serveRequest() {
        guard model.unplannedDrawerRequestIsOpen else { return }
        height = height.afterRequest
        model.unplannedDrawerRequestServed()
    }

    private func handle(available: CGFloat) -> some View {
        VStack(spacing: 6) {
            Capsule().fill(.tertiary).frame(width: 36, height: 5).padding(.top, 6)
            HStack {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    HStack(spacing: 6) {
                        Text("Ungeplant").font(.headline)
                        Text("\(model.unplanned.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondaryText)
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    let due = model.unplannedDueInRangeCount
                    if due > 0 {
                        let full = String(localized: "\(due) fällig in diesem Zeitraum")
                        let compact = String(localized: "\(due) fällig")
                        WrappingTextLabel(text: height == .collapsed ? compact : full, style: .caption1,
                                          color: UIColor(Color.orangeText), compact: true, bold: true)
                            .accessibilityLabel(full)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: height == .large ? "chevron.down" : "chevron.up").foregroundStyle(.secondaryText)
            }
            .padding(.horizontal)
        }
        .padding(.bottom, 8)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        .onTapGesture { height = height == .collapsed ? .medium : (height == .medium ? .large : .collapsed) }
        .gesture(DragGesture(coordinateSpace: .global)
            .updating($dragOffset) { value, state, _ in state = value.translation.height }
            .onEnded { value in
                // Throw: the predicted end decides, so a quick flick opens or closes without dragging far.
                let target = height.points(available: available, handle: handleHeight) - value.predictedEndTranslation.height
                height = Height.allCases.min {
                    abs($0.points(available: available, handle: handleHeight) - target)
                        < abs($1.points(available: available, handle: handleHeight) - target)
                } ?? .collapsed
            })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(height == .collapsed ? "Ablage öffnen" : "Ablage vergrößern oder schließen")
    }
}

private struct UnplannedDrawerContent: View {
    let model: PlanningModel
    @Binding var search: String
    let isSearching: FocusState<Bool>.Binding

    var body: some View {
        VStack(spacing: 0) {
            TextField("Ungeplante suchen", text: $search, prompt: Text("Titel, Liste, Unterprojekt, #42 oder ABC-7").foregroundStyle(.secondaryText))
                .accessibilityLabel("Ungeplante suchen")
                .accessibilityHint("Titel, Liste, Unterprojekt, #42 oder ABC-7")
                .autocorrectionDisabled()
                .focused(isSearching)
                .submitLabel(.search)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)
                .padding(.bottom, 6)
                .keepsKeyboardOnTap()
            UnplannedDrawerList(model: model, search: search, sections: model.unplannedSections(search: search))
                .id(search)
                .id(model.range)
        }
    }
}

private struct UnplannedDrawerList: View {
    let model: PlanningModel
    let search: String
    let sections: (dueInRange: [TaskItem], other: [TaskItem])
    @State private var otherPage = UnplannedDrawer.OtherTasksPage()

    var body: some View {
        let choices = UnplannedDayChoices(range: model.range, today: model.today, calendar: model.calendar,
                                          monthContaining: model.scope == .month ? model.anchor : nil)
        List {
            if !sections.dueInRange.isEmpty {
                Section { ForEach(sections.dueInRange) { row($0, choices: choices) } } header: {
                    Text("Fällig in diesem Zeitraum").foregroundStyle(.secondaryText)
                }
            }
            if !sections.other.isEmpty {
                Section {
                    ForEach(otherPage.visibleTasks(in: sections.other)) { row($0, choices: choices) }
                    if otherPage.hasMore(in: sections.other) {
                        Button("Weitere zeigen") { otherPage.showMore() }
                    }
                } header: {
                    Text(sections.dueInRange.isEmpty ? "Alle ungeplanten" : "Weitere").foregroundStyle(.secondaryText)
                }
            } else if sections.dueInRange.isEmpty {
                Label("Keine Treffer für „\(search)“.", systemImage: "magnifyingglass")
                    .foregroundStyle(.secondaryText)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ task: TaskItem, choices: UnplannedDayChoices) -> some View {
        let days = choices.days(for: task)
        let path = TaskLinkSearch.pathComponents(for: task).joined(separator: " · ")
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: BlockPlanner.blockTitle(for: task)).fixedSize(horizontal: false, vertical: true)
                if !path.isEmpty {
                    Text(verbatim: path)
                        .font(.caption).foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                WrappingRowLayout(spacing: 6) {
                    if let due = task.due {
                        Text(DueText.text(due, now: model.now(), calendar: model.calendar))
                    }
                    Text(EstimateHours.text(minutes: task.estimateMinutes))
                }
                .font(.caption).foregroundStyle(.secondaryText)
                if days.isEmpty {
                    (choices.daysFromToday.isEmpty
                     ? Text("Dieser Zeitraum liegt bereits in der Vergangenheit.")
                     : Text("Das persönliche Startdatum liegt nach diesem Zeitraum."))
                        .font(.caption).foregroundStyle(.secondaryText)
                }
            }
            Spacer()
            if !days.isEmpty {
                Menu {
                    ForEach(days, id: \.self) { day in
                        Button(day.startDate(in: model.calendar).formatted(.dateTime.weekday(.wide).day().month())) {
                            AppTelemetry.client.record(.planningAssign)
                            Task { await model.assign(task.id, to: day) }
                        }
                    }
                } label: {
                    Image(systemName: "plus.circle.fill").font(.title3).minimumTapTarget()
                }
                .accessibilityLabel("Auf einen Tag einplanen")
                .accessibilityValue([task.title, path].filter { !$0.isEmpty }.joined(separator: " · "))
            }
        }
        .draggable(task.id.key)
        .listRowBackground(Color.clear)
    }
}
