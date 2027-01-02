import Combine
import SwiftUI
import TagwerkCore

extension DailySignal {
    var patternTitle: String {
        switch self {
        case .inBedMinutes: String(localized: "Bettzeit (Min.)")
        case .steps: String(localized: "Schritte")
        case .eatenKcal: String(localized: "Energieaufnahme (kcal)")
        case .waterMilliliters: String(localized: "Wasser (ml)")
        case .focusMinutes: String(localized: "Fokuszeit (Min.)")
        case .estimationErrorMinutes: String(localized: "Ist minus Schätzung (Min.)")
        case .highLoadShare: String(localized: "Hoher Anspruch (Anteil 0–1)")
        case .manualHabitCount: String(localized: "Manuell abgehakte Gewohnheiten")
        }
    }

    var sourceDescription: String {
        switch self {
        case .inBedMinutes: String(localized: "Tagwerk-Timer erfassen Bettzeit, keine Schlafdauer. Überlappende Timer zählen einmal am Tag, an dem der letzte endet.")
        case .steps: String(localized: "Nur bereits geladene Schrittzahlen aus Gewohnheiten und Wochenrückblick.")
        case .eatenKcal, .waterMilliliters:
            String(localized: "Erfasste Tagesmenge einschließlich gespeicherter Werte anderer Apps, falls aktiviert. Einträge können unvollständig sein.")
        case .focusMinutes: String(localized: "Beendete freie und lokale Aufgaben-Timer ohne Pausen, auf Kalendertage verteilt.")
        case .estimationErrorMinutes: String(localized: "Tagesmedian der Abweichungen lokaler Abschlüsse mit Messung und positiver Schätzung.")
        case .highLoadShare: String(localized: "Anteil hoher Bewertungen an lokal erledigten Aufgaben mit noch belegbarer manueller Bewertung beim Abschluss.")
        case .manualHabitCount: String(localized: "Verschiedene manuelle Gewohnheiten mit Haken. Automatische Quellen zählen nie.")
        }
    }

    /// Editable starting points, independent of the observations.
    var suggestedSplit: Double {
        switch self {
        case .inBedMinutes: 420
        case .steps: 7000
        case .eatenKcal: 2000
        case .waterMilliliters: 1500
        case .focusMinutes: 60
        case .estimationErrorMinutes: 0
        case .highLoadShare: 0.5
        case .manualHabitCount: 2
        }
    }
}

struct PatternRequest {
    let first: DailySignal
    let second: DailySignal
    let period: SignalTable.Period
    let window: ClosedRange<PlanDay>
    let threshold: Double

    func draft(start: PlanDay, calendar: Calendar) -> ExperimentPlan {
        var plan = ExperimentKind.custom.draft(start: start, calendar: calendar)
        let x = first.patternTitle, y = second.patternTitle
        plan.question = String(localized: "Wie unterscheidet sich „\(y)“ bei zwei Varianten von „\(x)“?")
        let split = threshold.formatted(.number.precision(.fractionLength(0...6)))
        plan.a = String(localized: "\(x) bis einschließlich \(split)")
        plan.b = String(localized: "\(x) über \(split)")
        plan.eligibility = String(localized: "Vergleichbare Tage, an denen beide Varianten sicher möglich sind.")
        plan.metric = String(localized: "Wie hoch war „\(y)“ heute im Vergleich zu sonst?")
        plan.low = String(localized: "Viel niedriger")
        plan.high = String(localized: "Viel höher")
        return plan
    }
}

struct PatternLab: View {
    let model: WeekReviewModel
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var first = DailySignal.waterMilliliters
    @State private var second = DailySignal.eatenKcal
    @State private var period = SignalTable.Period.day
    @State private var from: Date
    @State private var through: Date
    @State private var split = DailySignal.waterMilliliters.suggestedSplit.formatted(.number.grouping(.never))
    @State private var unlocked = UIApplication.shared.isProtectedDataAvailable

    init(model: WeekReviewModel) {
        self.model = model
        let last = min(model.today, model.weekStart.adding(days: 6, calendar: model.calendar))
        _through = State(initialValue: last.startDate(in: model.calendar))
        _from = State(initialValue: last.adding(days: -111, calendar: model.calendar).startDate(in: model.calendar))
    }

    private var choices: [DailySignal] {
        DailySignal.allCases.filter { $0 != .inBedMinutes || environment.modules.isEnabled(.alarm) }
    }

    private var threshold: Double? {
        let input = split.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        guard let value = Double(input), value.isFinite, abs(value) <= Double(Int.max),
              first == .estimationErrorMinutes || value >= 0,
              first != .highLoadShare || value <= 1 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            if unlocked {
                Form {
                    Section {
                        signalMenu(title: "Erstes Signal", selection: $first, other: $second, id: "patterns.first")
                        signalMenu(title: "Zweites Signal", selection: $second, other: $first, id: "patterns.second")
                    } footer: {
                        WrappingTextLabel.footnote("Explorativ. Ein Zusammenhang belegt keine Ursache.")
                    }
                    Section {
                        Picker("Zeiteinheit", selection: $period) {
                            Text("Tage").tag(SignalTable.Period.day)
                            Text("Wochen").tag(SignalTable.Period.week)
                        }
                        .pickerStyle(.menu)
                        .accessibilityIdentifier("patterns.period")
                        DatePicker("Von", selection: $from, in: ...through, displayedComponents: .date)
                        DatePicker("Bis", selection: $through, in: from...model.today.startDate(in: model.calendar), displayedComponents: .date)
                    } footer: {
                        if period == .week {
                            Text("Wochenwerte sind Mediane von Montag bis Sonntag. Nur sieben vollständig erfasste Tage bilden ein Wochenpaar.")
                        }
                    }
                    Section {
                        TextField("Grenzwert", text: $split)
                            .keyboardType(.numbersAndPunctuation)
                            .accessibilityIdentifier("patterns.threshold")
                        if threshold == nil { Text("Gib einen gültigen Grenzwert ein.").foregroundStyle(.redText) }
                    } header: {
                        Text(first.patternTitle)
                    } footer: {
                        Text("Lege die Grenze vor dem Vergleich fest. Der Startwert ist frei änderbar und keine Empfehlung.")
                    }
                    if let threshold {
                        NavigationLink {
                            PatternResults(model: model, request: PatternRequest(
                                first: first, second: second, period: period,
                                window: PlanDay(date: from, calendar: model.calendar)...PlanDay(date: through, calendar: model.calendar),
                                threshold: threshold))
                        } label: {
                            Text("Signale vergleichen")
                        }
                        .accessibilityIdentifier("patterns.compare")
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle("Musterlabor")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fertig") { dismiss() } } }
            }
        }
        .environment(\.calendar, model.calendar)
        .environment(\.timeZone, model.calendar.timeZone)
        .privacySensitive()
        .onChange(of: first) { _, value in split = value.suggestedSplit.formatted(.number.grouping(.never)) }
        .onChange(of: choices) { _, _ in dismiss() }
        .onChange(of: environment.settings.countsForeignNutrition) { _, _ in dismiss() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            unlocked = false
            dismiss()
        }
        .onAppear { if !unlocked { dismiss() } }
    }

    private func signalMenu(title: LocalizedStringResource, selection: Binding<DailySignal>,
                            other: Binding<DailySignal>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline).foregroundStyle(.secondaryText)
            Menu {
                ForEach(choices, id: \.self) { signal in
                    Button(signal.patternTitle) {
                        if signal == other.wrappedValue { other.wrappedValue = selection.wrappedValue }
                        selection.wrappedValue = signal
                    }
                }
            } label: {
                Label(selection.wrappedValue.patternTitle, systemImage: "chevron.up.chevron.down")
                    .fixedSize(horizontal: false, vertical: true).frame(minHeight: 44)
            }
            .accessibilityLabel(Text(title))
            .accessibilityValue(selection.wrappedValue.patternTitle)
            .accessibilityIdentifier(id)
            WrappingTextLabel(text: selection.wrappedValue.sourceDescription, style: .footnote,
                              color: UIColor(Color.secondaryText), identifier: "\(id).source")
        }
    }
}
