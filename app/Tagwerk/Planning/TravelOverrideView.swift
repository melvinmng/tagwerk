import SwiftUI
import TagwerkCore

/// The page "Fahrzeit" of one event (PL13b, PL14c): "Automatisch" (Apple Maps, with the value that applies now), "Feste Dauer"
/// or "Keine". Only for "Automatisch" the transport and the start of the trip can be chosen as well.
/// The choice is a draft until "Sichern"; for a repeating event the question "Nur diesen Termin / Diesen und alle folgenden"
/// comes then. The dialog hangs on the form, not on a row.
struct TravelOverrideView: View {
    let event: CalendarEvent
    let model: PlanningModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var draft: TravelOverrideDraft
    @State private var askingSeries = false
    /// What the plan shows for the event now: the value next to "Automatisch" and the rule that applies to the start.
    private let shown: TravelSegment?
    private let hasPreviousPlace: Bool

    init(event: CalendarEvent, model: PlanningModel) {
        self.event = event
        self.model = model
        let current = model.travelChoice(for: event)
        let shown = model.days.lazy.compactMap { $0.travel.first { $0.eventID == event.id && $0.direction == .toEvent } }.first
        self.shown = shown
        hasPreviousPlace = model.hasPreviousPlace(before: event)
        let suggested = shown?.minutes ?? TravelRules.defaultProvisionalMinutes
        _draft = State(initialValue: TravelOverrideDraft(current: current, suggestedMinutes: suggested))
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 5) {
                    Text(event.title).font(.headline)
                    Text(event.start, format: Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale,
                                                               calendar: model.calendar, timeZone: model.calendar.timeZone))
                        .foregroundStyle(.secondaryText)
                    if event.isRecurring {
                        if draft.series != nil {
                            Picker("Gilt für", selection: $draft.series) {
                                Text("Nur diesen Termin").tag(false)
                                Text("Diesen und alle folgenden").tag(true)
                            }
                        } else {
                            Label("Beim Sichern wählst du, für welche Termine die Änderung gilt.", systemImage: "repeat")
                                .font(.footnote).foregroundStyle(.secondaryText)
                        }
                    }
                }
            }
            Section {
                modeRow(String(localized: "Automatisch"), detail: shown.map(TravelText.valueText), selected: draft.mode == .automatic) {
                    draft.mode = .automatic
                }
                modeRow(String(localized: "Feste Dauer"), detail: nil, selected: draft.mode == .fixed) { draft.mode = .fixed }
                if draft.mode == .fixed {
                    ValueStepper("Dauer", value: $draft.minutes,
                                 in: TravelOverrideRules.minimumFixedMinutes...TravelOverrideRules.maximumFixedMinutes,
                                 step: TravelOverrideRules.stepMinutes, kind: .durationMinutes, unit: "min",
                                 display: CapacityText.duration)
                    if let preview = FixedTravelDeparturePreview(eventStart: event.start, mode: draft.choice.mode,
                                                                 calendar: model.calendar, locale: locale) {
                        departureRow(preview)
                    }
                }
                modeRow(String(localized: "Keine"), detail: nil, selected: draft.mode == .none) { draft.mode = .none }
            } footer: {
                Text("Automatisch berechnet Apple Karten die Fahrzeit. „Keine“ und eine feste Dauer gelten nur in Tagwerk, auch ohne Netz, und haben Vorrang.")
                    .foregroundStyle(.secondaryText)
            }
            if draft.mode == .automatic {
                Section {
                    optionRow(TravelText.transportRule(model.settings.travelTransport), selected: draft.transport == nil) { draft.transport = nil }
                    ForEach(TravelTransport.allCases, id: \.self) { option in
                        optionRow(TravelText.name(option), symbol: TravelText.symbol(option), selected: draft.transport == option) {
                            draft.transport = option
                        }
                    }
                } header: {
                    Text("Verkehrsmittel").foregroundStyle(.secondaryText)
                }
                Section {
                    optionRow(TravelText.startRule(shown?.origin ?? .home), selected: draft.start == nil) { draft.start = nil }
                    optionRow(String(localized: "Zuhause"), selected: draft.start == .home) { draft.start = .home }
                    optionRow(String(localized: "Vorheriger Termin"), selected: draft.start == .previousEvent,
                              isEnabled: hasPreviousPlace || draft.start == .previousEvent) { draft.start = .previousEvent }
                } header: {
                    Text("Start").foregroundStyle(.secondaryText)
                }
            }
        }
        .navigationTitle("Fahrzeit")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { SheetToolbarButton(.save) { save() } } }
        .disabled(draft.isSaving)
        .interactiveDismissDisabled(draft.isSaving)
        // A write can fail while the scope dialog is still dismissing. Keep retry in the form.
        .safeAreaInset(edge: .bottom) {
            if draft.series != nil && !draft.isSaving {
                VStack(spacing: 8) {
                    Label("Die Fahrzeit konnte nicht gesichert werden.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                    Button("Erneut versuchen") { save() }
                        .buttonStyle(.bordered)
                }
                .padding()
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
            }
        }
        .confirmationDialog("Dieser Termin wiederholt sich", isPresented: $askingSeries, titleVisibility: .visible) {
            Button("Nur diesen Termin") { apply(series: false) }
            Button("Diesen und alle folgenden") { apply(series: true) }
        }
    }

    private func departureRow(_ preview: FixedTravelDeparturePreview) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            AdaptiveValueRow {
                Text("Abfahrtszeit")
            } value: {
                Text(verbatim: preview.text).foregroundStyle(.secondaryText)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Abfahrtszeit"))
            .accessibilityValue(Text(verbatim: preview.text))
            .accessibilityIdentifier(AccessibilityID.Travel.departurePreview)
            if preview.beginsBeforeEventDay {
                Text("Im Tagesraster des Termins siehst du die Fahrt ab Mitternacht.")
                    .font(.footnote).foregroundStyle(.secondaryText)
            }
        }
    }

    /// A row of the first section: the title, what applies now (if any) and a tick on the chosen one.
    private func modeRow(_ title: String, detail: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        FormSelectionButton(isSelected: selected, action: action) {
            AdaptiveValueRow {
                WrappingTextLabel(text: title)
            } value: {
                if let detail {
                    WrappingTextLabel(text: detail, color: UIColor(Color.secondaryText), compact: true)
                }
            }
        }
        .accessibilityLabel(title)
        .accessibilityValue(detail ?? "")
    }

    private func optionRow(_ title: String, symbol: String? = nil, selected: Bool, isEnabled: Bool = true,
                           action: @escaping () -> Void) -> some View {
        FormSelectionButton(isSelected: selected, action: action) {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .frame(width: 26)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityLabel(title)
        .disabled(!isEnabled)
    }

    private func save() {
        guard !draft.isSaving else { return }
        if event.isRecurring, draft.series == nil {
            askingSeries = true
        } else {
            apply(series: draft.series ?? false)
        }
    }

    private func apply(series: Bool) {
        guard let chosen = draft.beginSave(series: series) else { return }
        Task {
            if await model.setTravelChoice(chosen, for: event, series: series) {
                AppTelemetry.client.record(.planningTravel)
                dismiss()
            } else {
                draft.saveFailed()
            }
        }
    }
}
