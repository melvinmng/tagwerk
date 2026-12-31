import HealthBridge
import SwiftUI
import TagwerkCore

/// The "Erfassen" tab (mockup E1a): the day against the goals, quick entry, and the entries grouped by kind.
struct CaptureView: View {
    @Bindable var model: CaptureModel
    @Environment(\.locale) private var locale
    @Environment(AppEnvironment.self) private var environment
    @State private var sheet: CaptureSheet?
    @State private var showsReview = false
    @State private var showsTrends = false
    @State private var showsHabitList = false
    @State private var limitBumps = 0
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    enum CaptureSheet: Identifiable {
        case newMeal(text: String? = nil)
        case meal(MealValue)
        case copyMealToToday(MealValue)
        case drinks
        case drink(DrinkValue)
        case newWorkout(activity: WorkoutActivity? = nil, minutes: Int? = nil)
        case workout(WorkoutValue)
        case workoutForToday(WorkoutDraft)
        case activeBreakdown
        case foreignIntake
        case newWeight
        case weight(WeightValue)

        var id: String {
            switch self {
            case .newMeal(let text): "newMeal-\(text ?? "")"
            case .meal(let meal): "meal-\(meal.id)"
            case .copyMealToToday(let meal): "copyMealToToday-\(meal.id)"
            case .drinks: "drinks"
            case .drink(let drink): "drink-\(drink.id)"
            case .newWorkout(let activity, let minutes): "newWorkout-\(activity?.rawValue ?? "")-\(minutes ?? 0)"
            case .workout(let workout): "workout-\(workout.id)"
            case .workoutForToday(let draft): "workoutForToday-\(draft.id)"
            case .activeBreakdown: "activeBreakdown"
            case .foreignIntake: "foreignIntake"
            case .newWeight: "newWeight"
            case .weight(let weight): "weight-\(weight.id)"
            }
        }
    }

    // Day swipe over the whole list, like "Planen" (PagedContainer); entries are deleted from their context menu
    // instead of swipe actions. Forward on today is a limit: the page springs back and `limitBumps` taps.
    private func daySwipe(_ direction: PageSwipe) {
        if !model.navigate(by: direction) { limitBumps += 1 }
    }

    var body: some View {
        NavigationStack {
            PagedContainer(canGoBack: true, canGoForward: model.canGoForward, isLocked: false,
                           onPage: daySwipe, onBlockedEdge: { limitBumps += 1 }) { slot in
                switch slot {
                case .current: dayList(model.current)
                case .previous, .arrived: preview(of: model.day.adding(days: -1, calendar: model.calendar))
                case .next: preview(of: model.day.adding(days: 1, calendar: model.calendar))
                }
            }
            .opaqueNavigationBar()
            .scrollEdgeEffectStyle(.hard, for: .top)
            .navigationTitle("Erfassen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showsReview = true } label: {
                        Label("Wochenrückblick", systemImage: "chart.bar")
                    }
                    .accessibilityLabel("Wochenrückblick")
                }
                AssistantToolbarItems { .capture }
            }
            .sensoryFeedback(.selection, trigger: model.day)
            // Swiping forward on today: a firm tap instead of silence (there is no later day).
            .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.7), trigger: limitBumps)
            .navigationDestination(isPresented: $showsReview) {
                WeekReviewView(model: environment.makeWeekReviewModel())
            }
            .navigationDestination(isPresented: $showsTrends) {
                TrendView(model: environment.makeTrendModel(), planning: { GoalPlanningEntries() })
            }
            .navigationDestination(isPresented: $showsHabitList) {
                HabitListView(model: environment.habits)
            }
            .task {
                await model.reload()
                await environment.habits.reload(day: model.day)
                // Catch up on entries that could not reach Health before (design §4.2).
                await model.syncPending()
            }
            .refreshable {
                await model.reload()
                await environment.habits.reload(day: model.day)
            }
            .onChange(of: model.day) { _, day in environment.habits.show(day) }
            .onAppear(perform: applyPrefill)
            .onChange(of: environment.router.capturePrefill) { _, _ in applyPrefill() }
            .sheet(item: $sheet) { sheet in
                Group {
                    switch sheet {
                    case .newMeal(let text):
                        MealSheet(model: model, estimator: environment.mealEstimator, existing: nil, initialText: text)
                    case .meal(let meal):
                        MealSheet(model: model, estimator: environment.mealEstimator, existing: meal)
                    case .copyMealToToday(let meal):
                        MealSheet(model: model, estimator: environment.mealEstimator, existing: nil, copyForToday: meal)
                    case .drinks: DrinkSheet(model: model)
                    case .drink(let drink):
                        DrinkEditSheet(drink: drink, calendar: model.calendar, now: model.currentDate) { updated in
                            Task { await model.updateDrink(updated) }
                        }
                    case .newWorkout(let activity, let minutes):
                        WorkoutSheet(model: model, existing: nil, initialActivity: activity, initialMinutes: minutes, locale: locale)
                    case .workout(let workout): WorkoutSheet(model: model, existing: workout, locale: locale)
                    case .workoutForToday(let draft): WorkoutSheet(model: model, newDraft: draft)
                    case .activeBreakdown: BudgetBreakdownSheet(model: model)
                    case .foreignIntake:
                        if let foreign = model.current.figures.totals.foreign { ForeignIntakeSheet(foreign: foreign) }
                    case .newWeight: WeightSheet(model: model, existing: nil, initialDate: model.entryDate)
                    case .weight(let weight): WeightSheet(model: model, existing: weight)
                    }
                }
                .modifier(UITestAppearance())
            }
        }
    }

    /// The neighbouring day beside the shown page: the same list from the day's entries and the cached Health numbers,
    /// without interaction, so the page that follows does not change when it arrives.
    private func preview(of day: PlanDay) -> some View {
        dayList(model.page(for: day))
            .allowsHitTesting(false)
    }

    /// Keep the updated totals in view when a meal or a preset drink is logged.
    private func dayList(_ data: CaptureDay) -> some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    DayNavigation(model: model, day: data.day)
                }
                Section {
                    quickEntry
                } footer: {
                    if !data.hasEntries, data.figures.totals.foreign == nil {
                        Text(data.day == model.today ? "Noch keine Einträge" : "An diesem Tag ist nichts erfasst.")
                            .foregroundStyle(.secondaryText)
                    }
                }
                RoutinesSection(model: environment.routines, day: data.day)
                Section {
                    DaySummary(model: model, data: data, onShowActive: { sheet = .activeBreakdown })
                }
                if data.hasEntries {
                    Section {
                        if data.hasLogEntries {
                            AdaptiveValueRow {
                                Text("Einträge").font(.headline)
                            } value: {
                                Button {
                                    withAnimation { proxy.scrollTo("capture.entries", anchor: .top) }
                                } label: { Label("Alle anzeigen", systemImage: "arrow.down") }
                                .buttonStyle(.borderless)
                                .frame(minHeight: 44)
                                .accessibilityLabel("Tagesprotokoll")
                            }
                        }
                        recentEntry(data)
                    }
                }
                if model.showsHealthCard {
                    Section { HealthCard(model: model) }
                }
                HabitsSection(model: environment.habits, day: data.day, workouts: data.workouts) { showsHabitList = true }
                // Below the routine cards: the card is an overview of the day, so the cards of the day stay within reach of the head.
                // The nutrients come before the entry to the trends (#318): the card belongs to the day, the entry is a way out of it.
                Section { NutrientCardView(rows: model.nutrientRows(for: data.figures)) }
                // The trends of the intake and the weight, below the nutrients: the entry is used less often than the routine, habit and
                // nutrient cards, which stay within reach of the head (a row between them pushed the evening wrap-up off the screen).
                Section {
                    // The value is the weight of the latest 7 days, when there is one.
                    Button { showsTrends = true } label: {
                        HStack {
                            AdaptiveValueRow {
                                Label("Verlauf und Ziele", systemImage: "chart.line.uptrend.xyaxis")
                            } value: {
                                if let kilograms = model.weightOverview.mean ?? model.weightOverview.latest {
                                    Text(WeightFormat.kilograms(kilograms)).monospacedDigit().foregroundStyle(.secondaryText)
                                }
                            }
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier(AccessibilityID.Trend.entry)
                }
                if data.hasLogEntries {
                    Text("Tagesprotokoll").font(.headline).accessibilityAddTraits(.isHeader)
                        .listRowBackground(Color.clear).id("capture.entries")
                }
                mealSection(data)
                drinkSection(data)
                workoutSection(data)
                FocusCaptureSection()
            }
            .listSectionSpacing(.compact)
            .contentMargins(.top, 12, for: .scrollContent)
        }
        // Give each day a fresh list so the previous scroll position cannot carry over.
        .id(data.day)
    }

    /// A link or shortcut asked for a sheet: entries from Siri belong to now, so the tab returns to today first.
    private func applyPrefill() {
        guard let prefill = environment.router.takeCapturePrefill() else { return }
        if prefill != .review, prefill != .trends, !model.isToday {
            // The day switches at once; the sheet does not wait for the Health query of the reload.
            model.day = model.today
            Task { await model.reload() }
        }
        switch prefill {
        case .today: break
        case .meal(let text): sheet = .newMeal(text: text)
        case .workout(let activity, let minutes): sheet = .newWorkout(activity: activity, minutes: minutes)
        case .review: showsReview = true
        case .trends: showsTrends = true
        }
    }

    // MARK: Quick entry

    private var quickEntry: some View {
        VStack(spacing: 10) {
            // Text size sets an upper bound. The longest translated label decides how many tiles fit.
            ActionGridLayout(maximumColumns: QuickEntryLayout.columns(for: dynamicTypeSize)) {
                quickButton("Essen", symbol: "fork.knife") { sheet = .newMeal() }
                quickButton("Trinken", symbol: "drop.fill") { sheet = .drinks }
                quickButton("Training", symbol: "figure.run") { sheet = .newWorkout() }
                quickButton("Gewicht", symbol: "scalemass") { sheet = .newWeight }
                    .accessibilityIdentifier(AccessibilityID.Capture.quickWeight)
            }
            // SI3: shown once, directly above the portions; renders nothing when the shortcuts are not registered.
            if SiriTipPolicy.isVisible(done: model.settings.siriTipWaterDone) {
                SiriTip(intent: LogWaterIntent(), isDone: siriTipDone)
            }
            ActionGridLayout(maximumColumns: dynamicTypeSize.isAccessibilitySize ? 1 : 3) {
                // By index: two portions may be equal, so the amount is no identity.
                ForEach(Array(model.settings.drinkPresets.enumerated()), id: \.offset) { _, amount in
                    Button {
                        Task { await model.addWater(amount) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "drop.fill").font(.caption).accessibilityHidden(true)
                            Text("+ \(amount) ml").font(.subheadline.weight(.medium)).monospacedDigit()
                        }
                        .foregroundStyle(.probeText)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                        .background(Color.probeText.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(amount) Milliliter Wasser erfassen")
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var siriTipDone: Binding<Bool> {
        let settings = model.settings
        return Binding(get: { settings.siriTipWaterDone }, set: { settings.siriTipWaterDone = $0 })
    }

    private func quickButton(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        let layout = QuickEntryLayout.columns(for: dynamicTypeSize) == 1
            ? AnyLayout(HStackLayout(spacing: 8))
            : AnyLayout(VStackLayout(spacing: 4))
        return Button(action: action) {
            layout {
                Image(systemName: symbol).font(.title3).foregroundStyle(.tint).accessibilityHidden(true)
                Text(title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 60, maxHeight: .infinity)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Sections

    @ViewBuilder
    private func recentEntry(_ data: CaptureDay) -> some View {
        if let (date, title, editor) = latestEntry(data) {
            Button { sheet = editor } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        let time = CaptureText.time(date, calendar: model.calendar)
                        WrappingTextLabel(text: [String(localized: "Letzter Eintrag"), time].joined(separator: " · "),
                                          style: .caption1, color: UIColor(Color.secondaryText))
                        WrappingTextLabel(text: title, lineLimit: dynamicTypeSize.isAccessibilitySize ? 0 : 2)
                    }
                    Image(systemName: "pencil")
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityHidden(true)
                }
            }
            .accessibilityLabel(Text("Letzten Eintrag bearbeiten"))
            .accessibilityValue([title, CaptureText.time(date, calendar: model.calendar)].joined(separator: ", "))
            .listRowBackground(Color.teal.opacity(0.10))
        }
    }

    /// Compare entry times on the displayed day, excluding imports that have no editor.
    private func latestEntry(_ data: CaptureDay) -> (Date, String, CaptureSheet)? {
        var entries: [(Date, String, CaptureSheet)] = []
        if let meal = data.meals.max(by: { $0.date < $1.date }) {
            entries.append((meal.date, meal.title, .meal(meal)))
        }
        if let drink = data.drinks.max(by: { $0.date < $1.date }) {
            entries.append((drink.date, IntakeFormat.liters(drink.milliliters), .drink(drink)))
        }
        if let workout = data.workouts.filter({ $0.isOwn }).max(by: { $0.start < $1.start }) {
            entries.append((workout.start, workout.activity.displayName, .workout(workout)))
        }
        if let weight = data.latestWeight {
            entries.append((weight.date, WeightFormat.kilograms(weight.kilograms), .weight(weight)))
        }
        return entries.max { $0.0 < $1.0 }
    }

    @ViewBuilder
    private func mealSection(_ data: CaptureDay) -> some View {
        let foreign = data.figures.totals.foreign
        if !data.meals.isEmpty || foreign != nil {
            Section {
                ForEach(data.meals) { meal in
                    Button { sheet = .meal(meal) } label: { MealRow(meal: meal, calendar: model.calendar) }
                        .tint(.primary)
                        .contextMenu {
                            Button("Für heute übernehmen", systemImage: "calendar.badge.plus") {
                                sheet = .copyMealToToday(meal)
                            }
                            deleteButton(meal.id)
                        }
                }
                // Entries of other apps: one row with the day total and the app names; it has no editor and no delete.
                if let foreign {
                    Button { sheet = .foreignIntake } label: { ForeignIntakeRow(foreign: foreign) }
                        .tint(.primary)
                }
            } header: {
                AdaptiveValueRow {
                    Text("Essen")
                } value: {
                    // Everything the day counts as eaten, the entries of other apps included.
                    Text(IntakeFormat.kcal(data.figures.totals.kcal, estimated: data.figures.totals.hasEstimate))
                }
                .foregroundStyle(.secondaryText)
            }
        }
    }

    @ViewBuilder
    private func drinkSection(_ data: CaptureDay) -> some View {
        if !data.drinks.isEmpty {
            Section {
                Button { sheet = .drinks } label: {
                    HStack {
                        AdaptiveValueRow {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Wasser")
                                Text(drinkCaption(data)).font(.caption).foregroundStyle(.secondaryText)
                            }
                        } value: {
                            Text(IntakeFormat.liters(data.intake.waterMilliliters)).monospacedDigit().foregroundStyle(.secondaryText)
                        }
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .tint(.primary)
            } header: {
                Text("Trinken").foregroundStyle(.secondaryText)
            }
        }
    }

    private func drinkCaption(_ data: CaptureDay) -> String {
        let count = data.drinks.count
        let entries = String(localized: "\(count) Einträge")
        guard let last = data.drinks.last else { return entries }
        return entries + " · " + String(localized: "zuletzt \(CaptureText.time(last.date, calendar: model.calendar))")
    }

    @ViewBuilder
    private func workoutSection(_ data: CaptureDay) -> some View {
        if !data.workouts.isEmpty {
            Section {
                ForEach(data.workouts) { workout in
                    if workout.isOwn {
                        Button { sheet = .workout(workout) } label: { WorkoutRow(workout: workout, calendar: model.calendar) }
                            .tint(.primary)
                            .contextMenu {
                                Button("Als Vorlage für heute verwenden", systemImage: "calendar.badge.plus") {
                                    if let draft = WorkoutDraft(model: model, template: workout, locale: locale) {
                                        sheet = .workoutForToday(draft)
                                    }
                                }
                                if let id = UUID(uuidString: workout.id) { deleteButton(id) }
                            }
                    } else {
                        WorkoutRow(workout: workout, calendar: model.calendar)
                    }
                }
            } header: {
                // The day's training time, like the calories in the head of "Essen" (ST1).
                AdaptiveValueRow {
                    Text("Training")
                } value: {
                    Text(IntakeFormat.duration(minutes: data.dayMinutes))
                        .accessibilityLabel(IntakeFormat.spokenDuration(minutes: data.dayMinutes))
                }
                .foregroundStyle(.secondaryText)
            } footer: {
                if data.workouts.contains(where: { !$0.isOwn }) {
                    Text("Trainings aus Health änderst oder löschst du in der App „Fitness“ oder „Health“.")
                        .foregroundStyle(.secondaryText)
                }
            }
        }
    }

    private func deleteButton(_ id: UUID) -> some View {
        Button(role: .destructive) {
            Task { await model.delete(id) }
        } label: {
            Label("Löschen", systemImage: "trash")
        }
    }
}

// MARK: - Header

private struct DayNavigation: View {
    let model: CaptureModel
    /// The day of the page this header belongs to.
    let day: PlanDay
    @State private var picking = false

    /// "MI., 18. NOV. · KW 47" above the short title "Heute" / "Gestern" / "Montag" (mockup EK1).
    private var caption: String {
        let week = model.calendar.component(.weekOfYear, from: day.startDate(in: model.calendar))
        return "\(CaptureText.date(day, calendar: model.calendar)) · \(String(localized: "KW \(week)"))".uppercased()
    }

    var body: some View {
        let isToday = day == model.today
        let title = CaptureText.relativeDay(day, today: model.today, calendar: model.calendar)
        PeriodHeader {
            Button { picking = true } label: {
                PageTitleLabel(caption: caption, title: title, isCurrent: isToday)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(CaptureText.date(day, calendar: model.calendar))
            .accessibilityHint("Datum wählen")
            .accessibilityAddTraits(.isHeader)
            .popover(isPresented: $picking) {
                DateJumpPopover(selected: day, today: model.today, latest: model.today, calendar: model.calendar,
                                todayTitle: "Heute") { day in
                    picking = false
                    model.navigate(to: day)
                }
            }
        } controls: {
            if !isToday { PageTodayButton { model.navigate(to: model.today) } }
            PageArrowCapsule(backLabel: String(localized: "Vorheriger Tag"), forwardLabel: String(localized: "Nächster Tag"),
                             canGoForward: model.canGoForward) { model.navigate(by: $0) }
        }
    }
}

extension CaptureModel {
    /// Changes the day at once (animatable) and adds Health in the background.
    /// Returns `false` at the limit (no day after today).
    @discardableResult
    func navigate(to target: PlanDay) -> Bool {
        guard show(target) else { return false }
        Task { await reload(refreshingLocalFirst: false) }
        return true
    }

    @discardableResult
    func navigate(by direction: PageSwipe) -> Bool {
        navigate(to: day.adding(days: direction.step, calendar: calendar))
    }
}

private struct DaySummary: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: CaptureModel
    let data: CaptureDay
    let onShowActive: () -> Void

    var body: some View {
        let budget = data.figures.budget
        VStack(alignment: .leading, spacing: 10) {
            BudgetHead(budget: budget, activeEnergyNotConnected: model.activeEnergyNeedsAccess(for: budget), onShowActive: onShowActive)
            // ST1: water and protein, then steps and the weekly training; single tiles share one row.
            ForEach(Array(model.summaryRows(steps: data.steps, plan: data.figures.plan).enumerated()), id: \.offset) { _, row in
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                layout {
                    ForEach(row, id: \.self) { tile($0) }
                }
            }
        }
        .padding(.vertical, 4)
        // Each tile is its own element, so the "In Health erlauben" button stays reachable.
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func tile(_ tile: CaptureModel.SummaryTile) -> some View {
        let plan = data.figures.plan
        let totals = data.figures.totals
        switch tile {
        case .water:
            let value = "\(IntakeFormat.liters(totals.waterMilliliters)) / \(IntakeFormat.liters(plan.waterMilliliters))"
            metric("Wasser", value,
                   progress: Double(totals.waterMilliliters) / Double(max(1, plan.waterMilliliters)), tint: .cyan,
                   spokenLabel: String(localized: "Wasser"), spokenValue: value)
                .accessibilityIdentifier(AccessibilityID.Capture.waterMetric)
        case .steps:
            stepsTile
        case .training:
            let goal = plan.workoutMinutesPerWeek
            metric("Training · Woche", IntakeFormat.duration(minutes: data.weekMinutes, goal: goal),
                   progress: Double(data.weekMinutes) / Double(max(1, goal)), tint: .mint,
                   spokenLabel: String(localized: "Training diese Woche"),
                   spokenValue: String(localized: "\(IntakeFormat.spokenDuration(minutes: data.weekMinutes)) von \(IntakeFormat.spokenDuration(minutes: goal))"))
        }
    }

    @ViewBuilder
    private var stepsTile: some View {
        let goal = data.figures.plan.stepsPerDay
        switch model.stepsTile(for: data.steps) {
        case .hidden:
            EmptyView()
        case .allow:
            VStack(alignment: .leading, spacing: 3) {
                Text("Schritte").font(.caption).foregroundStyle(.secondaryText).accessibilityHidden(true)
                Button { Task { await model.allowSteps() } } label: {
                    Text("In Health erlauben \(Image(systemName: "chevron.right"))")
                        .font(.subheadline.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                }
                // Borderless: only the button reacts, not the whole summary row.
                .buttonStyle(.borderless)
                .accessibilityLabel("Schritte in Health erlauben")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .value(let count):
            let spoken = count.map { count in
                goal > 0 ? String(localized: "\(IntakeFormat.steps(count)) von \(IntakeFormat.grouped(goal))") : IntakeFormat.steps(count)
            } ?? String(localized: "keine Daten")
            metric("Schritte", IntakeFormat.stepsValue(count, goal: goal),
                   progress: goal > 0 ? Double(count ?? 0) / Double(goal) : nil, tint: .indigo,
                   spokenLabel: String(localized: "Schritte"), spokenValue: spoken)
        }
    }

    /// One tile: caption, value and an optional bar. `spokenLabel`/`spokenValue` replace the combined reading.
    @ViewBuilder
    private func metric(_ title: LocalizedStringResource, _ value: String, progress: Double?, tint: Color,
                        spokenLabel: String? = nil, spokenValue: String? = nil) -> some View {
        let tile = VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondaryText)
            Text(value).font(.subheadline.weight(.medium)).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            if let progress {
                ProgressView(value: min(1, max(0, progress))).tint(tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let spokenLabel, let spokenValue {
            tile.accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenLabel)
                .accessibilityValue(spokenValue)
        } else {
            tile.accessibilityElement(children: .combine)
        }
    }
}

// MARK: - Rows

struct MealRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let meal: MealValue
    let calendar: Calendar

    var body: some View {
        AdaptiveValueRow {
            VStack(alignment: .leading, spacing: 2) {
                WrappingTextLabel(text: meal.title, lineLimit: typeSize.isAccessibilitySize ? 0 : 3)
                Text("\(meal.kind.displayName) · \(CaptureText.time(meal.date, calendar: calendar))")
                    .font(.caption).foregroundStyle(.secondaryText)
            }
        } value: {
            VStack(alignment: typeSize >= .xxLarge ? .leading : .trailing, spacing: 2) {
                Text(IntakeFormat.kcal(meal.kcal, estimated: meal.hasEstimate)).monospacedDigit()
                Text(meal.hasEstimate ? IntakeFormat.shortRange(min: meal.kcalMin, max: meal.kcalMax) : String(localized: "eingetragen"))
                    .font(.caption).foregroundStyle(.secondaryText)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

struct WorkoutRow: View {
    let workout: WorkoutValue
    let calendar: Calendar

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: workout.activity.symbolName).foregroundStyle(.mint)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 28).accessibilityHidden(true)
            AdaptiveValueRow {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.displayName)
                    Text(caption).font(.caption).foregroundStyle(.secondaryText)
                }
            } value: {
                if let kilocalories = workout.kilocalories.flatMap(WorkoutEnergy.roundedKilocalories) {
                    Text("\(kilocalories) kcal").monospacedDigit().foregroundStyle(.secondaryText)
                }
            }
        }
        .multilineTextAlignment(.leading)
    }

    private var caption: String {
        var parts = [CaptureText.time(workout.start, calendar: calendar), IntakeFormat.duration(minutes: workout.minutes)]
        if let source = workout.sourceName { parts.append(source) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Health card

private struct HealthCard: View {
    let model: CaptureModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Mit Apple Health verbinden")
            } icon: {
                Image(systemName: "heart.fill").foregroundStyle(.pink)
            }
            .font(.headline)
            Text("Tagwerk speichert Mahlzeiten, Wasser, Trainings, Gewicht und Größe zusätzlich in Health und liest Schritte, aktive Energie, Gewicht sowie Trainings der Apple Watch und anderer Apps. iOS fragt einmal nach allem. Deine Einträge bleiben auch ohne Health in Tagwerk.")
                .font(.subheadline)
            ActionGridLayout {
                Button { Task { await model.connectHealth() } } label: {
                    Text("Verbinden").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                Button { model.dismissHealthCard() } label: {
                    Text("Nicht jetzt").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .controlSize(.large)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Quick entry layout

enum QuickEntryLayout {
    static func columns(for size: DynamicTypeSize) -> Int {
        if size >= .accessibility3 { return 1 }
        return size >= .xLarge ? 2 : 4
    }
}

// MARK: - Texts

enum CaptureText {
    static func time(_ date: Date, calendar: Calendar, locale: Locale = .current) -> String {
        DateText.time(date, calendar: calendar, locale: locale)
    }

    static func relativeDay(_ day: PlanDay, today: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        if day == today { return String(localized: "Heute") }
        if day == today.adding(days: -1, calendar: calendar) { return String(localized: "Gestern") }
        var style = Date.FormatStyle.dateTime.weekday(.wide).locale(locale)
        style.timeZone = calendar.timeZone
        return day.startDate(in: calendar).formatted(style)
    }

    /// The day inside a sentence ("zuletzt heute"): relative words in lower case, weekday names as the language writes them.
    static func lastUsedDay(_ day: PlanDay, today: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        if day == today { return String(localized: "heute") }
        if day == today.adding(days: -1, calendar: calendar) { return String(localized: "gestern") }
        return relativeDay(day, today: today, calendar: calendar, locale: locale)
    }

    /// "Mi., 18. Nov."
    static func date(_ day: PlanDay, calendar: Calendar, locale: Locale = .current) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(locale)
        style.timeZone = calendar.timeZone
        return day.startDate(in: calendar).formatted(style)
    }
}
