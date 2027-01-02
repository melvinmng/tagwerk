import SwiftUI
import TagwerkCore

/// The weekly review (mockup R1a, R2a, ST1; provisional): calories per day with a goal line and the days within budget, the weight
/// figures of the week, the macros and further nutrients against the goals, water, training time, steps per day with a goal line
/// and completed tasks.
struct WeekReviewView: View {
    @State var model: WeekReviewModel
    @State private var decisionDestination: DecisionDestination?
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var scenePhase
    @State private var picking = false
    @State private var experimentDestination: ExperimentDestination?
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tagwerk.patternLabEnabled") private var patternLabEnabled = false
    @State private var showingPatterns = false

    var body: some View {
        PagedContainer(canGoBack: true, canGoForward: model.canGoForward, isLocked: false, excludesLeadingEdge: true,
                       onPage: { direction in Task { direction == .back ? await model.goBack() : await model.goForward() } },
                       onBlockedEdge: {}) { slot in
            switch slot {
            case .current: reviewList
            case .previous, .arrived: WeekReviewPagePreview(model: model, weekStart: model.weekStart.adding(days: -7, calendar: model.calendar))
            case .next: WeekReviewPagePreview(model: model, weekStart: model.weekStart.adding(days: 7, calendar: model.calendar))
            }
        }
        .opaqueNavigationBar()
        .navigationTitle("Wochenrückblick")
        .navigationDestination(item: $decisionDestination) { target in
            DecisionsPage(initialCardID: target.cardID)
        }
        .navigationBarTitleDisplayMode(.inline)
        .animation(.snappy, value: model.review)
        .sensoryFeedback(.selection, trigger: model.weekStart)
        .task { await model.reload() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refreshSleep() } }
            else { model.clearSleepHealth() }
        }
        // Keep the presentation alive across lazy list updates, including when a start or stop replaces the source row.
        .sheet(item: $experimentDestination) { destination in
            if environment.modules.isEnabled(.experiments) {
                ExperimentSheet(planning: environment.planning, destination: destination)
            }
        }
        .sheet(isPresented: $showingPatterns) {
            if patternLabEnabled && environment.modules.isEnabled(.capture) {
                PatternLab(model: model)
            }
        }
        .safeAreaInset(edge: .top) { ReflectionFailureBar(model: model) }
        .navigationBarBackButtonHidden(model.hasUnsavedReflection)
        .toolbar {
            if model.hasUnsavedReflection {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        if model.saveReflection() { dismiss() }
                    } label: {
                        Label("Zurück", systemImage: "chevron.backward")
                    }
                }
            }
        }
        .task(id: model.reflection) {
            guard model.hasUnsavedReflection else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, !model.reflectionSaveFailed else { return }
            model.saveReflection()
        }
        .onDisappear {
            if !model.reflectionSaveFailed { model.saveReflection() }
        }
    }

    private var reviewList: some View {
        ScrollViewReader { proxy in
            List {
                Section {
                    header
                    let end = model.weekStart.adding(days: 6, calendar: model.calendar)
                    let range = ProjectProgress.range(of: .custom(start: model.weekStart, end: end),
                                                      now: UITestMode.now(), calendar: model.calendar)
                    ProjectStatusDraftButton(project: nil, range: range)
                }
                DecisionReviewSection(scope: .week(start: model.weekStart, today: model.today),
                                      destination: $decisionDestination)
                if let review = model.review, review.weekStart == model.weekStart {
                    summary(review, proxy: proxy)
                    if let sleep = model.weekSleep, sleep.isVisible {
                        SleepWeekSection(review: sleep) { await model.refreshSleep() }
                    }
                    if review.daysWithMeals > 0 { caloriesSection(review) }
                    // Steps can be the only recorded values in a week.
                    if model.showsSteps { stepsSection(review) }
                    waterSection(review)
                    if !model.isWeekEmpty {
                        weightSection(review)
                        nutrientsSection(review)
                    }
                }
                GoalPlanningEntries(offer: .reviewOnly,
                                    note: model.goalAge.map { IntakeFormat.goalsSince($0, calendar: model.calendar) })
                EffortReviewSection(model: model)
                // Phase 7: also in a week without any entry.
                WeekReflectionSections(model: model, experimentDestination: $experimentDestination)
                if environment.modules.isEnabled(.capture) {
                    Section {
                        Toggle(isOn: $patternLabEnabled) {
                            WrappingTextLabel(text: String(localized: "Musterlabor aktivieren"))
                        }
                        .accessibilityLabel("Musterlabor aktivieren")
                        .accessibilityIdentifier("patterns.enable")
                        if patternLabEnabled {
                            Button("Musterlabor öffnen") { showingPatterns = true }
                                .accessibilityIdentifier("patterns.open")
                        }
                    } footer: {
                        Text("Vergleiche zwei Signale aus bereits vorhandenen Daten auf diesem Gerät.")
                    }
                }
            }
            .listSectionSpacing(.compact)
            .contentMargins(.top, 12, for: .scrollContent)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func summary(_ review: WeekReview, proxy: ScrollViewProxy) -> some View {
        Section {
            WeekSummaryRows(review: review, model: model)
            Button {
                withAnimation { proxy.scrollTo("week.reflection", anchor: .top) }
            } label: {
                Label {
                    WrappingTextLabel(text: String(localized: "Woche reflektieren"), color: UIColor(Color.accentColor))
                } icon: {
                    Image(systemName: "square.and.pencil")
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel("Woche reflektieren")
        } header: {
            header(review.isCurrentWeek ? "Bisherige Wochenbilanz" : "Wochenbilanz")
        }
    }

    /// Mockup EK1: caption "DIESE WOCHE · KW 47" above the week "16.–22. Nov." with ▾, then "Heute" and the arrows.
    private var header: some View {
        let range = model.weekStart...model.weekStart.adding(days: 6, calendar: model.calendar)
        let current = !model.canGoForward
        let caption = PlanHeaderText.caption(scope: .week, anchor: model.weekStart, today: model.today, range: range,
                                             calendar: model.calendar)
        let title = PlanHeaderText.title(scope: .week, anchor: model.weekStart, range: range, calendar: model.calendar)
        return PeriodHeader {
            Button { picking = true } label: {
                PageTitleLabel(caption: caption, title: title, isCurrent: current)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(caption.capitalized)
            .accessibilityHint("Woche wählen")
            .accessibilityAddTraits(.isHeader)
            .popover(isPresented: $picking) {
                DateJumpPopover(selected: model.weekStart, today: model.today, latest: model.today, calendar: model.calendar,
                                todayTitle: "Diese Woche") { day in
                    picking = false
                    Task { await model.go(toWeekOf: day) }
                }
            }
        } controls: {
            if !current {
                PageTodayButton { Task { await model.go(toWeekOf: model.today) } }
                    .fixedSize(horizontal: true, vertical: false)
            }
            PageArrowCapsule(backLabel: String(localized: "Vorherige Woche"), forwardLabel: String(localized: "Nächste Woche"),
                             canGoForward: model.canGoForward) { direction in
                Task { direction == .back ? await model.goBack() : await model.goForward() }
            }
        }
    }

    private func header(_ title: LocalizedStringResource) -> some View {
        WrappingTextLabel(text: String(localized: title), style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }

    private func dayCount(_ count: Int) -> String { String(localized: "\(count) Tagen") }

    @ViewBuilder
    private func caloriesSection(_ review: WeekReview) -> some View {
        Section {
            if let average = review.averageKcal {
                Text("Ø \(IntakeFormat.kcalNumber(average, estimated: review.hasEstimate)) kcal an \(dayCount(review.daysWithMeals))")
                Text(IntakeFormat.weekBudgetDays(within: review.daysWithinBudget, of: review.daysWithMeals))
                if let budget = review.averageBudgetKcal {
                    Text(IntakeFormat.weekBudgetAverage(budget)).foregroundStyle(.secondaryText)
                }
            }
            // Each day is measured against its own budget: the plan that held on it plus the activity it credited.
            GoalBars(days: review.days, values: review.days.map(\.kcal), goals: review.days.map { Double($0.goalKcal) },
                     calendar: model.calendar,
                     color: { index, value in value > Double(review.days[index].goalKcal) ? .orange : .green },
                     label: { day, name in
                         guard let kcal = day.kcal else {
                             return day.isFuture ? name : String(localized: "\(name), keine Mahlzeit erfasst")
                         }
                         let amount = IntakeFormat.grouped(IntakeFormat.roundedKcal(kcal))
                         return day.hasEstimate ? String(localized: "\(name), etwa \(amount) Kilokalorien")
                             : String(localized: "\(name), \(amount) Kilokalorien")
                     })
                .frame(height: 140)
                .padding(.vertical, 4)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(AccessibilityID.WeekReview.calorieChart)
        } header: { header("Kalorien") } footer: {
            Text("Das Ziel jedes Tages ist sein Grundziel plus die angerechnete Aktivität; die Striche zeigen es je Tag.").foregroundStyle(.secondaryText)
        }
    }

    /// The macros and the further nutrients that are switched on in one group: the mean over the days that know the value, against
    /// the goal where the goals of the week have one (decision OR4b). Carbohydrate and fat goals are the mean of the daily goals,
    /// which grow with the credited activity.
    @ViewBuilder
    private func nutrientsSection(_ review: WeekReview) -> some View {
        let nutrients = model.settings.visibleNutrients
        let hasMacros = review.proteinDays + review.carbsDays + review.fatDays > 0
        if hasMacros || nutrients.contains(where: { (review.nutrientDays[$0] ?? 0) > 0 }) {
            Section {
                macroRow("Eiweiß", mean: review.averageProtein, days: review.proteinDays, goal: review.goals.proteinGrams, review: review)
                macroRow("Kohlenhydrate", mean: review.averageCarbs, days: review.carbsDays, goal: review.averageGoalCarbs, review: review)
                macroRow("Fett", mean: review.averageFat, days: review.fatDays, goal: review.averageGoalFat, review: review)
                ForEach(nutrients, id: \.self) { nutrient in
                    NutrientAmountLabel(title: nutrient.displayName, value: Self.nutrientText(nutrient, review: review))
                        .accessibilityElement(children: .combine)
                }
            } header: { header("Nährwerte") } footer: {
                Text("Tagesmittel aus den Tagen, an denen der Wert bekannt ist. Mahlzeiten ohne Angabe fehlen in der Summe, das Mittel liegt dann eher zu niedrig.").foregroundStyle(.secondaryText)
            }
        }
    }

    private func macroRow(_ title: LocalizedStringResource, mean: Double?, days: Int, goal: Int?, review: WeekReview) -> some View {
        let value = IntakeFormat.weekMacro(mean: mean, days: days, goal: goal, estimated: review.hasEstimate)
        return NutrientAmountLabel(title: String(localized: title), value: value)
            .accessibilityElement(children: .combine)
    }

    /// "Ø 22 / 30 g an 3 Tagen", or "–" when no day knows the value (never 0).
    static func nutrientText(_ nutrient: Nutrient, review: WeekReview) -> String {
        let goal: Int? = switch nutrient {
        case .fiber: review.goals.fiberGrams
        case .sugar: review.goals.sugarLimitGrams
        case .saturatedFat, .salt: nil
        }
        return IntakeFormat.weekNutrient(nutrient, mean: review.averageNutrients[nutrient], days: review.nutrientDays[nutrient] ?? 0,
                                         goal: goal)
    }

    /// The weight of the week as compact figures (decision variant A): 7-day mean at the end of the week, change against the week
    /// before, the trend of four weeks and the distance to the target, with the way to "Verlauf und Ziele". A week without a
    /// measurement keeps the section with a hint. Signs are part of the text, never carried by colour alone.
    @ViewBuilder
    private func weightSection(_ review: WeekReview) -> some View {
        if let weight = model.weekWeight {
            let figures = weight.figures
            Section {
                if let mean = figures.mean {
                    LabeledContent {
                        Text(WeightFormat.kilograms(mean)).monospacedDigit().fontWeight(.semibold)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("7-Tage-Mittel")
                            Text(WeightFormat.measurementsInWeek(figures.measurementCount)).font(.caption).foregroundStyle(.secondaryText)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if let change = figures.change {
                        LabeledContent("Veränderung zur Vorwoche") {
                            Text(WeightFormat.change(change)).monospacedDigit().foregroundStyle(.secondaryText)
                        }
                    }
                    LabeledContent("Trend · 4 Wochen") {
                        Text(figures.trendPerWeek.map { WeightFormat.changePerWeek($0) } ?? "–").monospacedDigit()
                            .foregroundStyle(.secondaryText)
                    }
                } else if figures.measurementCount > 0, let latest = figures.latest, latest.day >= review.weekStart {
                    VStack(alignment: .leading, spacing: 6) {
                        WrappingTextLabel(text: WeightFormat.latestLine(latest, calendar: model.calendar), bold: true)
                        WrappingTextLabel(text: String(localized: "Für ein 7-Tage-Mittel fehlen Messungen: es braucht mindestens drei in sieben Tagen."),
                                          style: .subheadline, color: UIColor(Color.secondaryText))
                    }
                    .accessibilityElement(children: .contain)
                } else {
                    Text("Kein Gewicht erfasst")
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier(AccessibilityID.WeekReview.noWeight)
                }
                if let target = weight.targetKg {
                    LabeledContent("Zielgewicht") {
                        Text(WeightFormat.targetLine(targetKg: target, remaining: figures.remainingToTarget)).monospacedDigit()
                            .foregroundStyle(.secondaryText)
                    }
                }
                NavigationLink {
                    TrendView(model: environment.makeTrendModel(), planning: { GoalPlanningEntries() })
                } label: {
                    Text("Verlauf und Ziele öffnen")
                }
                .accessibilityIdentifier(AccessibilityID.WeekReview.trendLink)
            } header: { header("Gewicht") } footer: {
                if figures.measurementCount > 0 || figures.mean != nil {
                    Text("7-Tage-Mittel am Ende der Woche; der Trend vergleicht mit dem Stand vier Wochen davor. Eigene Einträge und, wenn erlaubt, Messungen aus Health.").foregroundStyle(.secondaryText)
                }
            }
        }
    }

    @ViewBuilder
    private func waterSection(_ review: WeekReview) -> some View {
        let values = review.days.map(\.waterChartValue)
        if values.contains(where: { $0 != nil }) {
            Section {
                GoalBars(days: review.days, values: values,
                         goals: review.days.map { Double($0.goalWaterMilliliters) }, calendar: model.calendar,
                         color: { _, _ in .blue },
                         label: { day, name in day.waterChartLabel(weekday: name) })
                    .frame(height: 100)
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(AccessibilityID.WeekReview.waterChart)
            } header: { header("Wasser") } footer: {
                Text("Die Striche zeigen das tägliche Trinkziel. Gestrichelte Umrisse markieren Tage ohne Eintrag.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    /// ST1: mean and goal days, seven bars with a goal line; days without a value are dashed, never 0.
    private func stepsSection(_ review: WeekReview) -> some View {
        Section {
            if model.stepsReadFailed {
                WeekHealthReadWarning(message: "Schritte konnten nicht aus Health geladen werden.", model: model, week: review.weekStart)
            } else {
                Text(IntakeFormat.weekSteps(average: review.averageSteps, goalDays: review.stepGoalDays,
                                            elapsedDays: review.days.filter { !$0.isFuture }.count, goal: review.goals.stepsPerDay))
                    .accessibilityIdentifier(AccessibilityID.WeekReview.steps)
            }
            if review.daysWithSteps > 0 {
                GoalBars(days: review.days, values: review.days.map { $0.steps.map(Double.init) },
                         goals: review.days.map { Double($0.goalSteps) }, calendar: model.calendar,
                         color: { _, _ in .indigo },
                         label: { day, name in
                             guard let steps = day.steps else {
                                 return day.isFuture ? name : String(localized: "\(name), keine Schritte")
                             }
                             return String(localized: "\(name), \(IntakeFormat.steps(steps)) Schritte")
                         })
                    .frame(height: 100)
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(AccessibilityID.WeekReview.stepChart)
            }
        } header: { header("Schritte") } footer: {
            Text("Schritte kommen aus Health (iPhone und Apple Watch, von Health zusammengeführt).").foregroundStyle(.secondaryText)
        }
    }
}

private struct WeekHealthReadWarning: View {
    let message: LocalizedStringResource
    let model: WeekReviewModel
    let week: PlanDay

    var body: some View {
        Label {
            Text(message).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        Button("Erneut laden") {
            Task { await model.retryHealthReads(for: week) }
        }
    }
}

/// The review and the first step of weekly planning show the same metrics and empty states.
struct WeekSummaryRows: View {
    let review: WeekReview
    let model: WeekReviewModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            rows.labelStyle(.titleOnly)
        } else {
            rows
        }
    }

    @ViewBuilder
    private var rows: some View {
        summaryMetric("Erledigt", icon: "checkmark.circle.fill",
                      value: String(localized: "\(review.completedTasks) Aufgaben"),
                      detail: model.jira.addingJira(to: WeekReviewModel.completedFooter(model.gitHub)))
        if model.workoutsReadFailed {
            WeekHealthReadWarning(message: "Trainings aus anderen Apps konnten nicht aus Health geladen werden.",
                                  model: model, week: review.weekStart)
        }
        if !model.workoutsReadFailed && review.workoutMinutes == 0 && review.daysWithWater == 0 && review.daysWithMeals == 0 {
            summaryHint(String(localized: "Keine Mahlzeiten, Getränke oder Trainings erfasst."), icon: "list.bullet")
        } else {
            if review.workoutMinutes > 0 {
                let goal = review.goals.workoutMinutesPerWeek
                let duration = IntakeFormat.weekTraining(minutes: review.workoutMinutes, count: review.workoutCount, goal: goal)
                summaryMetric("Training", icon: "figure.run", value: duration,
                              progress: goal > 0 ? min(1, Double(review.workoutMinutes) / Double(goal)) : nil)
            } else if !model.workoutsReadFailed {
                summaryHint(IntakeFormat.weekTraining(minutes: 0, count: 0, goal: 0), icon: "figure.run")
            }
            if review.daysWithWater > 0 {
                summaryMetric("Wasser", icon: "drop.fill", value: waterText)
            } else {
                summaryHint(waterText, icon: "drop.fill")
            }
            if review.daysWithMeals == 0 {
                summaryHint(String(localized: "Keine Mahlzeiten erfasst"), icon: "fork.knife")
            }
        }
    }

    private func summaryMetric(_ title: LocalizedStringResource, icon: String, value: String,
                               detail: String? = nil, progress: Double? = nil) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 5) {
                AdaptiveValueRow {
                    WrappingTextLabel(text: String(localized: title), style: .subheadline, bold: true)
                } value: {
                    WrappingTextLabel(text: value, style: .subheadline, compact: true)
                }
                if let detail {
                    WrappingTextLabel(text: detail, style: .footnote, color: UIColor(Color.secondaryText))
                }
                if let progress {
                    ProgressView(value: progress).tint(.teal).accessibilityHidden(true)
                }
            }
            .padding(.vertical, 3)
        } icon: {
            Image(systemName: icon)
        }
        .accessibilityElement(children: .combine)
    }

    private func summaryHint(_ text: String, icon: String) -> some View {
        Label {
            WrappingTextLabel(text: text, style: .subheadline, color: UIColor(Color.secondaryText))
        } icon: {
            Image(systemName: icon).foregroundStyle(.secondaryText)
        }
    }

    private var waterText: String {
        guard let average = review.averageWaterMilliliters else { return String(localized: "Kein Wasser erfasst") }
        let days = review.days.filter { !$0.isFuture }.count
        return String(localized: "Ziel an \(review.waterGoalDays) von \(days) Tagen · Ø \(IntakeFormat.liters(average))")
    }
}

extension WeekReview.Day {
    var waterChartValue: Double? {
        isFuture ? nil : waterMilliliters.map(Double.init)
    }

    func waterChartLabel(weekday: String) -> String {
        let goal = IntakeFormat.grouped(goalWaterMilliliters)
        if isFuture {
            return String(localized: "\(weekday), liegt in der Zukunft, Trinkziel \(goal) Milliliter")
        }
        guard let waterMilliliters else {
            return String(localized: "\(weekday), kein Wasser erfasst, Trinkziel \(goal) Milliliter")
        }
        let amount = IntakeFormat.grouped(waterMilliliters)
        return String(localized: "\(weekday), \(amount) Milliliter Wasser, Trinkziel \(goal) Milliliter")
    }
}

/// Seven bars with a goal line (R2a, ST1): one per weekday; days without a value are dashed placeholders, never 0,
/// later days stay empty. A goal of 0 draws no line.
private struct GoalBars: View {
    let days: [WeekReview.Day]
    let values: [Double?]
    /// The goal of each day; a goal of 0 draws no mark.
    let goals: [Double]
    let calendar: Calendar
    /// The colour of a bar, from the index of the day and its value.
    let color: (Int, Double) -> Color
    /// VoiceOver text of a day, given the full weekday name.
    let label: (WeekReview.Day, String) -> String
    private var weekdays: [String] { DateText.shortStandaloneWeekdaySymbols(calendar: calendar) }
    private var longWeekdays: [String] { DateText.fullWeekdaySymbols(calendar: calendar) }

    var body: some View {
        let highest = values.compactMap { $0 }.max() ?? 0
        let highestGoal = goals.max() ?? 0
        let top = max(highestGoal * 1.2, highest * (highestGoal > 0 ? 1 : 1.1), 1)
        let names = weekdays
        let fullNames = longWeekdays
        HStack(spacing: 8) {
            ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                VStack(spacing: 4) {
                    // Reserve the actual height of the labels before measuring the bars.
                    GeometryReader { geometry in
                        let height = geometry.size.height
                        ZStack(alignment: .bottom) {
                            bar(values[index], index: index, isFuture: day.isFuture, height: height, top: top)
                            if goals[index] > 0 {
                                Rectangle()
                                    .fill(Color.secondaryText)
                                    .frame(height: 1)
                                    .offset(y: -height * min(1, goals[index] / top))
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                    Text(names[index])
                        .font(.caption2).foregroundStyle(.secondaryText)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityShowsLargeContentViewer { Text(fullNames[index]) }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(day, fullNames[index]))
            }
        }
    }

    @ViewBuilder
    private func bar(_ value: Double?, index: Int, isFuture: Bool, height: CGFloat, top: Double) -> some View {
        if let value {
            RoundedRectangle(cornerRadius: 4)
                .fill(color(index, value))
                .frame(height: max(3, height * value / top))
        } else if isFuture {
            Color.clear.frame(height: 3)
        } else {
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .frame(height: 24)
        }
    }
}
