import SwiftUI
import TagwerkCore

/// The page "Wiederholung" (mockup RK3), shared by the task editor and "Neue Aufgabe": sentence, presets,
/// controls, end, the next occurrences and what the change means. Changes reach the form only after the
/// user's first choice, so opening the page never rewrites a rule.
struct RecurrenceEditorView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model: RecurrenceEditorModel
    @State private var offSeriesBlocks: [CalendarEvent] = []
    /// The rule saved at the source, shown as "Bisher" once the user changes it.
    let previous: Recurrence?
    /// The due date the series starts on; `nil` when the form has none yet (it is set with the first rule).
    let dueDay: PlanDay?
    /// Planned blocks that would lie on days without an occurrence (existing series only).
    let blocksOffSeries: ((Recurrence) -> [CalendarEvent])?
    let onChange: (Recurrence?) -> Void
    /// Moves the due date to the suggested day.
    let onMoveDue: (PlanDay) -> Void
    @Environment(\.dismiss) private var dismiss

    init(original: Recurrence?, previous: Recurrence? = nil, start: PlanDay, dueDay: PlanDay?, calendar: Calendar,
         blocksOffSeries: ((Recurrence) -> [CalendarEvent])? = nil,
         onChange: @escaping (Recurrence?) -> Void, onMoveDue: @escaping (PlanDay) -> Void) {
        _model = State(initialValue: RecurrenceEditorModel(original: original, start: start, calendar: calendar))
        self.previous = previous
        self.dueDay = dueDay
        self.blocksOffSeries = blocksOffSeries
        self.onChange = onChange
        self.onMoveDue = onMoveDue
    }

    private var calendar: Calendar { model.calendar }

    var body: some View {
        Form {
            let needsWarning = model.isUnsupportedOriginal && !model.isChanged
            if needsWarning { ruleSection }
            presetSection
            if !needsWarning && (!model.isNever || model.original != nil) { ruleSection }
            if model.frequency != nil {
                previewSection
                frequencySection
                endSection
            }
        }
        .navigationTitle("Wiederholung")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SheetToolbarButton(.done) { dismiss() }
            }
        }
        .task(id: model.recurrence) { updateOffSeriesBlocks() }
        .onChange(of: model.isChanged) { _, _ in updateOffSeriesBlocks() }
        .onChange(of: model.recurrence) { _, recurrence in
            if model.isChanged { onChange(recurrence) }
        }
    }

    private func updateOffSeriesBlocks() {
        guard model.isChanged, let recurrence = model.recurrence else {
            offSeriesBlocks = []
            return
        }
        offSeriesBlocks = blocksOffSeries?(recurrence) ?? []
    }

    // MARK: Sections

    private var ruleSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.isUnsupportedOriginal && !model.isChanged ? String(localized: "Eigene Regel aus Erinnerungen") : model.summary)
                    .font(.headline)
                if model.isChanged, let previous, previous.rule != .unsupported,
                   RecurrenceText.summary(previous, calendar: calendar) != model.summary {
                    Text("Bisher: \(RecurrenceText.summary(previous, calendar: calendar))")
                        .font(.subheadline).foregroundStyle(.secondaryText)
                }
                if let last = model.lastOccurrence {
                    Text("Letzter Termin: \(longDay(last))")
                        .font(.subheadline).foregroundStyle(.secondaryText)
                }
            }
            .accessibilityElement(children: .combine)
        } header: {
            Text("Regel").foregroundStyle(.secondaryText)
        } footer: {
            if model.isUnsupportedOriginal && !model.isChanged {
                Text("Tagwerk kann diese Regel nicht darstellen und reserviert nur am nächsten Fälligkeitstag. Solange hier nichts gewählt wird, bleibt die Regel in Erinnerungen genau so, wie sie ist. Eine Auswahl ersetzt sie vollständig.")
                    .foregroundStyle(.secondaryText)
            }
        }
    }

    private var presetSection: some View {
        Section {
            LazyVGrid(columns: typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 138))], spacing: 8) {
                chip(String(localized: "Nie"), isSelected: model.isNever) { model.selectNever() }
                ForEach(RecurrencePreset.allCases, id: \.self) { preset in
                    chip(Self.title(of: preset), isSelected: model.selectedPreset == preset) { model.apply(preset: preset) }
                }
            }
            .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
        } footer: {
            if model.isNever || model.frequency == nil {
                EmptyView()
            } else {
                Text("Wochentag und Tag des Monats kommen vom Fälligkeitsdatum.").foregroundStyle(.secondaryText)
            }
        }
    }

    private var frequencySection: some View {
        Section {
            AdaptiveSegments(title: "Häufigkeit", selection: frequency, options: RecurrenceEditorModel.Frequency.allCases) {
                switch $0 {
                case .day: Text("Tag")
                case .week: Text("Woche")
                case .month: Text("Monat")
                case .year: Text("Jahr")
                }
            }
            ValueStepper("Intervall", value: interval, in: model.intervalRange, display: intervalText)
            if model.frequency == .week { weekdayButtons }
            if model.frequency == .month { monthOptions }
        } footer: {
            if model.skipsShortMonths {
                Text("Monate ohne den \(model.monthDay). werden übersprungen.").foregroundStyle(.secondaryText)
            }
        }
    }

    private var weekdayButtons: some View {
        WeekdayStrip(calendar: calendar, selected: model.weekdays, toggle: model.toggleWeekday)
    }

    @ViewBuilder private var monthOptions: some View {
        optionRow(String(localized: "Am \(model.monthDay). des Monats"), isSelected: !usesWeekdayOfMonth) {
            model.setMonthOption(.dayOfMonth)
        }
        if model.canUseWeekdayOfMonth {
            optionRow(String(localized: "Am \(ordinalText(model.ordinal)) \(weekdayName(model.ordinalWeekday))"), isSelected: usesWeekdayOfMonth) {
                model.setMonthOption(.weekdayOfMonth)
            }
        }
    }

    private var endSection: some View {
        Section {
            AdaptiveSegments(title: "Ende", selection: endKind, options: RecurrenceEditorModel.EndKind.allCases) {
                switch $0 {
                case .never: Text("Nie")
                case .date: Text("Bis Datum")
                case .count: Text("Nach Anzahl")
                }
            }
            if model.endKind == .date {
                DatePicker("Bis", selection: endDate, in: model.start.startDate(in: calendar)..., displayedComponents: .date)
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
            }
            if model.endKind == .count {
                ValueStepper("Anzahl", value: count, in: 1...999) { String(localized: "\($0) Mal") }
            }
        } header: {
            Text("Ende").foregroundStyle(.secondaryText)
        }
    }

    private var previewSection: some View {
        Section {
            if let suggested = model.suggestedDue {
                Label("Das Fälligkeitsdatum ist kein Termin dieser Regel.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orangeText)
                Button("Fälligkeit auf \(longDay(suggested)) setzen") {
                    model.updateStart(suggested)
                    onMoveDue(suggested)
                }
            }
            if !offSeriesBlocks.isEmpty {
                DisclosureGroup {
                    ForEach(offSeriesBlocks, id: \.id) { block in
                        Text((block.start..<block.end).formatted(date: .abbreviated, time: .shortened))
                    }
                } label: {
                    Label("Blöcke außerhalb der Serie bleiben im Kalender · \(offSeriesBlocks.count)",
                          systemImage: "exclamationmark.triangle").foregroundStyle(.orangeText)
                }
            }
            switch model.preview {
            case .hidden:
                EmptyView()
            case .empty(let suggestedEnd):
                if let suggestedEnd {
                    Label("Der erste passende Termin liegt nach dem Enddatum.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orangeText)
                    Button("Enddatum auf \(longDay(suggestedEnd, includeYear: true)) verlängern") {
                        model.setEndDate(suggestedEnd)
                    }
                } else {
                    Label("Im gewählten Zeitraum gibt es keinen passenden Termin.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orangeText)
                }
            case .dates(let dates):
                DisclosureGroup {
                    ForEach(dates, id: \.self) { day in Text(longDay(day)) }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Nächste Termine")
                        Text(dates.prefix(3).map { DateText.numericDay($0, calendar: calendar) }.joined(separator: " · "))
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondaryText)
                    }
                }
            }
        } footer: {
            if dueDay == nil {
                Text("Fällig am \(longDay(model.start, inSentence: true)). Eine Serie braucht ein Fälligkeitsdatum.")
                    .foregroundStyle(.secondaryText)
            } else {
                Text("Gilt ab \(longDay(model.start, inSentence: true)).").foregroundStyle(.secondaryText)
            }
        }
    }

    // MARK: Pieces

    private func chip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isSelected { Image(systemName: "checkmark").accessibilityHidden(true) }
                Text(title).fixedSize(horizontal: false, vertical: true)
            }
            .font(.subheadline.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? Color.accentColor.opacity(0.17) : Color.primary.opacity(0.055),
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if isSelected { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func optionRow(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        FormSelectionRow(title: Text(title), isSelected: isSelected, action: action)
    }

    private var usesWeekdayOfMonth: Bool { model.monthOption == .weekdayOfMonth && model.canUseWeekdayOfMonth }

    /// "Alle 2 Wochen" for the given interval.
    private func intervalText(_ value: Int) -> String {
        switch model.frequency {
        case .week: String(localized: "Alle \(value) Wochen")
        case .month: String(localized: "Alle \(value) Monate")
        case .year: String(localized: "Alle \(value) Jahre")
        case .day, nil: String(localized: "Alle \(value) Tage")
        }
    }

    private static let ordinalFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter
    }()

    /// "3." in German, "3rd" in English.
    private func ordinalText(_ number: Int) -> String {
        Self.ordinalFormatter.locale = .current
        return Self.ordinalFormatter.string(from: NSNumber(value: number)) ?? "\(number)."
    }

    private func weekdayName(_ weekday: Int) -> String {
        var localized = calendar
        localized.locale = .current
        return localized.standaloneWeekdaySymbols[(weekday - 1) % 7]
    }

    private func longDay(_ day: PlanDay, inSentence: Bool = false, includeYear: Bool = false) -> String {
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated).day().month(inSentence ? .wide : .abbreviated)
        return day.startDate(in: calendar).formatted(includeYear ? style.year() : style)
    }

    static func title(of preset: RecurrencePreset) -> String {
        switch preset {
        case .daily: String(localized: "Täglich")
        case .weekdays: String(localized: "Werktags")
        case .weekend: String(localized: "Wochenende")
        case .weekly: String(localized: "Wöchentlich")
        case .biweekly: String(localized: "Alle 2 Wochen")
        case .monthly: String(localized: "Monatlich")
        case .yearly: String(localized: "Jährlich")
        }
    }

    // MARK: Bindings

    private var frequency: Binding<RecurrenceEditorModel.Frequency> {
        Binding(get: { model.frequency ?? .day }, set: { model.setFrequency($0) })
    }

    private var interval: Binding<Int> {
        Binding(get: { model.interval }, set: { model.setInterval($0) })
    }

    private var endKind: Binding<RecurrenceEditorModel.EndKind> {
        Binding(get: { model.endKind }, set: { model.setEndKind($0) })
    }

    private var endDate: Binding<Date> {
        Binding(get: { model.endDate.startDate(in: calendar) },
                set: { model.setEndDate(PlanDay(date: $0, calendar: calendar)) })
    }

    private var count: Binding<Int> {
        Binding(get: { model.count }, set: { model.setCount($0) })
    }
}

/// "Do., 26. Nov., 09:00 bis 10:00" for the blocks named in notices and the save question.
enum BlockListText {
    static func text(_ blocks: [CalendarEvent], calendar: Calendar) -> String {
        blocks.map { block in
            let day = block.start.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
                .weekday(.abbreviated).day().month(.abbreviated))
            let from = DateText.time(block.start, calendar: calendar)
            let to = DateText.time(block.end, calendar: calendar)
            return String(localized: "\(day), \(from) bis \(to)")
        }
        .formatted(.list(type: .and))
    }
}
