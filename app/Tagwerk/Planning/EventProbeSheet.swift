import RemindersKit
import SwiftUI
import TagwerkCore
import UIKit

/// What opens the sheet "Terminprobe": the draft to start with and, in the UI tests, fixed answers for the parts of the system
/// that the simulator cannot be made to give (the calendar access, a failing write).
struct EventProbeLaunch: Identifiable {
    let id = UUID()
    var draft: EventDraft
    /// Replaces the calendar access of the system; only the UI test mode sets it.
    var calendarAccess: (@MainActor () -> AccessState)?
    /// Replaces the write path; only the UI test mode sets it.
    var write: (@MainActor (EventDraft) async throws -> CalendarEvent)?
}

/// The sheet "Terminprobe" (design section 9, mockups TP1 to TP3): the input of a draft event and what it would cost, before
/// anything is written. "Verwerfen" (top left) leaves without a trace; "Übernehmen …" (bottom) only opens the confirmation sheet.
struct EventProbeSheet: View {
    @State private var model: EventProbeModel
    let onAccepted: (CalendarEvent) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirming = false
    @State private var editingDetails = false
    @State private var comparing = false
    @State private var announced: ProbeResult?

    init(launch: EventProbeLaunch, planning: PlanningModel, calendarAccess: @escaping @MainActor () -> AccessState,
         onAccepted: @escaping (CalendarEvent) -> Void) {
        _model = State(initialValue: EventProbeModel(planning: planning, draft: launch.draft,
                                                     calendarAccess: launch.calendarAccess ?? calendarAccess, write: launch.write))
        self.onAccepted = onAccepted
    }

    private var planning: PlanningModel { model.planning }
    private var calendar: Calendar { planning.calendar }

    /// The result that the sheet shows: the one of the preview, of the confirmation and of a failed write.
    private var result: ProbeResult? {
        switch model.phase {
        case .preview(let result), .confirming(let result), .failed(_, let result): result
        default: nil
        }
    }

    private var isUnavailable: Bool {
        if case .unavailable = model.phase { return true }
        return false
    }

    private var canAccept: Bool {
        if case .preview = model.phase { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    Form {
                        draftMark
                        if !isUnavailable { inputSections }
                        resultSections {
                            proxy.scrollTo(AccessibilityID.EventProbe.title, anchor: .top)
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
                if !isUnavailable { acceptBar }
            }
            .navigationTitle("Terminprobe")
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                if !isUnavailable {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Details", systemImage: "slider.horizontal.3") { editingDetails = true }
                            .disabled(model.phase == .writing)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Label(isUnavailable ? "Schließen" : "Verwerfen", systemImage: "xmark")
                            .labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier(AccessibilityID.EventProbe.discard)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.phase)
        }
        .interactiveDismissDisabled(model.phase == .writing)
        .task { await model.recompute() }
        .onChange(of: model.draft) { _, _ in model.inputChanged() }
        .onChange(of: model.travel) { _, _ in model.inputChanged() }
        .onChange(of: model.phase) { _, phase in handle(phase) }
        // Present from the stable sheet root. Form sections can be recycled while scrolling.
        .sheet(isPresented: $editingDetails) {
            EventEditSheet(model: planning, draft: model.draft) { model.draft = $0 }
                .formSheetPresentation(requiresFullHeight: true)
        }
        .sheet(isPresented: $comparing) {
            if let result, case .found(let places, _, _) = result.alternatives {
                ProbeCompareSheet(model: model, result: result, places: places)
                    .formSheetPresentation(requiresFullHeight: true)
            }
        }
        .sheet(isPresented: confirmBinding) {
            ProbeConfirmSheet(model: model, result: result, calendar: calendar, onBack: leaveConfirmation, onWrite: write)
                .formSheetPresentation(requiresFullHeight: true)
        }
    }

    // MARK: Sections

    private var draftMark: some View {
        Section {
            HStack(alignment: .top) {
                Image(systemName: "square.and.pencil").foregroundStyle(.probeText).accessibilityHidden(true)
                WrappingTextLabel(text: String(localized: "ENTWURF · nicht im Kalender"), style: .caption1,
                                  color: UIColor(Color.probeText), bold: true)
            }
        }
    }

    private var inputSections: some View {
        Section {
            TextField(form: "Titel", text: Bindable(model).draft.title)
                .accessibilityIdentifier(AccessibilityID.EventProbe.title)
                .id(AccessibilityID.EventProbe.title)
            Toggle("Ganztägig", isOn: allDay).accessibilityIdentifier(AccessibilityID.EventProbe.allDay)
            EventTimeFields(draft: Bindable(model).draft, calendar: calendar)
            if !model.draft.isAllDay {
                LabeledContent("Dauer", value: CapacityText.duration(model.durationMinutes))
                    .accessibilityIdentifier(AccessibilityID.EventProbe.duration)
            }
            TextField(form: "Ort", text: location).accessibilityIdentifier(AccessibilityID.EventProbe.location)
            travelRow
        } footer: {
            if case .editing = model.phase {
                Text("Mit einem Titel rechnet die Probe, was der Termin kostet.").foregroundStyle(.secondaryText)
            }
        }
    }

    @ViewBuilder
    private var travelRow: some View {
        // Keep the editor mounted while a typed value triggers a new computation.
        if !model.draft.isAllDay, let note = model.phase.travelNote,
           let travel = EventProbeText.travel(note, start: model.draft.start, end: model.draft.end, calendar: calendar) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Fahrzeit")
                    Spacer(minLength: 8)
                    Text(travel.value).foregroundStyle(.secondaryText)
                }
                if let detail = travel.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondaryText)
                }
            }
            .accessibilityElement(children: .combine)
            Toggle("Ohne Fahrzeit rechnen", isOn: noTravel).accessibilityIdentifier(AccessibilityID.EventProbe.noTravel)
            if !noTravelIsOn {
                ValueStepper("Minuten eintragen", value: travelMinutes, in: 0...TravelOverrideRules.maximumFixedMinutes,
                             unit: "min", buttonStep: TravelOverrideRules.stepMinutes) {
                    $0 == 0 ? String(localized: "automatisch") : ValueStepper.minutesText($0)
                }
                .accessibilityIdentifier(AccessibilityID.EventProbe.travelMinutes)
            }
        }
    }

    @ViewBuilder
    private func resultSections(changeInput: @escaping () -> Void) -> some View {
        switch model.phase {
        case .editing:
            EmptyView()
        case .computing:
            Section { HStack(spacing: 10) { ProgressView(); Text("Rechnet …").foregroundStyle(.secondaryText) } }
        case .unavailable:
            unavailableSection
        case .writing:
            if let result { resultBody(result, changeInput: changeInput) }
            Section { HStack(spacing: 10) { ProgressView(); Text("Trägt ein …").foregroundStyle(.secondaryText) } }
        case .accepted:
            EmptyView()
        case .preview, .confirming, .failed:
            if let result { resultBody(result, changeInput: changeInput) }
        }
    }

    @ViewBuilder
    private func resultBody(_ result: ProbeResult, changeInput: @escaping () -> Void) -> some View {
        let touched = touchedDays(of: result)
        if model.calendarChangedNotice {
            Section {
                WrappingTextLabel(text: String(localized: "Der Kalender hat sich geändert. Die Probe wurde neu gerechnet."), style: .subheadline)
            }
        }
        if result.isEntirelyInThePast {
            Section {
                Label {
                    Text(EventProbeText.inThePastNote).font(.subheadline)
                } icon: {
                    Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.secondaryText)
                }
                .accessibilityIdentifier(AccessibilityID.EventProbe.note)
            }
        } else {
            ProbeSummarySection(impact: result.impact, days: touched)
            ProbeNotesSection(days: touched, calendar: calendar, workHours: { planning.workHours(on: $0) })
            if !model.draft.isAllDay {
                Section {
                    ForEach(result.draftDays, id: \.day) { plan in
                        ProbeTimeline(plan: plan, probeID: model.probeID, draftTitle: model.draft.title, calendar: calendar,
                                      impactDay: result.impact.days.first { $0.day == plan.day },
                                      usesGrid: planning.showsHourGrid, workHours: planning.workHours(on: plan.day))
                    }
                }
            }
            ProbeFreeTimeSection(days: touched, calendar: calendar)
            ProbeDeadlinesSection(impact: result.impact, calendar: calendar)
            ProbeDisplacedSection(days: result.impact.days.filter { !$0.displacedBlocks.isEmpty || !$0.newlyUnfitting.isEmpty || !$0.overlappedEvents.isEmpty },
                                  calendar: calendar)
            ProbeAlternativesSection(model: model, result: result, changeInput: changeInput, comparing: $comparing)
        }
    }

    /// The days of the impact that the draft touches, in time order.
    private func touchedDays(of result: ProbeResult) -> [ProbeImpact.Day] {
        let plans = Set(result.draftDays.map(\.day))
        let touched = result.impact.days.filter { plans.contains($0.day) }
        return touched.isEmpty ? Array(result.impact.days.prefix(1)) : touched
    }

    private var unavailableSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                WrappingTextLabel(text: String(localized: "Kein Zugriff auf den Kalender"), style: .headline)
                WrappingTextLabel(text: String(localized: "Ohne Zugriff auf den Kalender kann Tagwerk die Folgen nicht rechnen. Die Probe liest deine Termine und ändert nichts."), style: .subheadline)
            }
            WrappingActionButton(title: String(localized: "Einstellungen öffnen"), identifier: AccessibilityID.EventProbe.openSettings) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
        } footer: {
            WrappingTextLabel(text: String(localized: "Gilt auch, wenn nur „Termine hinzufügen“ erlaubt ist."), style: .footnote)
        }
    }

    // MARK: Bottom bar

    private var acceptBar: some View {
        VStack(spacing: 6) {
            WrappingTextLabel(text: String(localized: "Trägt erst nach deiner Bestätigung ein"), style: .caption1,
                              identifier: AccessibilityID.EventProbe.acceptNote)
            Button {
                model.requestAccept()
                confirming = true
            } label: {
                Text("Übernehmen …")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .primaryFormAction()
            .tint(Color.primary)
            .foregroundStyle(Color(.systemBackground))
            .disabled(!canAccept)
            .accessibilityHint("Fragt vor dem Eintragen nach.")
            .accessibilityIdentifier(AccessibilityID.EventProbe.accept)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    // MARK: Actions

    private var confirmBinding: Binding<Bool> {
        Binding(get: { confirming }, set: { isShown in
            // A swipe down closes the confirmation like "Zurück zur Probe": nothing is written.
            if !isShown && confirming { leaveConfirmation() }
        })
    }

    private func leaveConfirmation() {
        confirming = false
        model.cancelAccept()
    }

    private func write() {
        AppTelemetry.client.record(.planningProbe)
        Task { _ = await model.confirmAccept() }
    }

    private func handle(_ phase: EventProbeModel.Phase) {
        switch phase {
        case .accepted(let event):
            confirming = false
            dismiss()
            onAccepted(event)
        case .preview(let result):
            // A recheck that found another calendar closes the confirmation: the new result is shown first.
            if confirming && model.calendarChangedNotice { confirming = false }
            // A change in the separate search does not announce the same probe result again.
            var resultToAnnounce = result
            resultToAnnounce.alternatives = .notSearched
            if !result.isEntirelyInThePast, announced != resultToAnnounce {
                announced = resultToAnnounce
                AccessibilityNotification.Announcement(EventProbeText.spokenSummary(result.impact)).post()
            }
        default:
            break
        }
    }

    // MARK: Input bindings

    private var allDay: Binding<Bool> {
        Binding(get: { model.draft.isAllDay }, set: { model.setAllDay($0) })
    }

    private var location: Binding<String> {
        Binding(get: { model.draft.location ?? "" }, set: { model.draft.location = $0.isEmpty ? nil : $0 })
    }

    private var noTravelIsOn: Bool { model.travel == .none }

    private var noTravel: Binding<Bool> {
        Binding(get: { noTravelIsOn }, set: { model.travel = $0 ? .none : .known })
    }

    /// The minutes of a travel time that the person typed; 0 leaves the way to the memory of known ways.
    private var travelMinutes: Binding<Int> {
        Binding(get: {
            if case .manual(let minutes) = model.travel { return minutes }
            return 0
        }, set: { model.travel = .entered(minutes: $0) })
    }
}

// MARK: - Input helpers

extension PlanningModel {
    /// Start from new-event defaults. Only the title, location and duration come from a template.
    func newEventDraft(on day: PlanDay, gridRange: Range<Int>? = nil, template: CalendarEvent? = nil) -> EventDraft {
        let start: Date
        let end: Date
        if let template, template.isAllDay {
            // EventKit's end is exclusive. Count calendar days across daylight saving changes.
            let first = PlanDay(date: template.start, calendar: calendar)
            let limit = PlanDay(date: template.end, calendar: calendar)
            let days = max(1, first.days(to: limit, calendar: calendar))
            start = day.startDate(in: calendar)
            end = day.adding(days: days, calendar: calendar).startDate(in: calendar)
        } else {
            let duration = template.map { max(0, $0.end.timeIntervalSince($0.start)) }
                ?? TimeInterval((gridRange?.count ?? settings.defaultEventMinutes) * 60)
            start = gridRange.map { day.startDate(in: calendar).addingTimeInterval(TimeInterval($0.lowerBound * 60)) }
                ?? suggestedBlockStart(on: day, hours: workHours(on: day), minutes: Int(ceil(duration / 60)), now: now(), calendar: calendar)
            end = start.addingTimeInterval(duration)
        }
        let allDay = template?.isAllDay ?? false
        return EventDraft(title: template?.title ?? "", start: start, end: end, isAllDay: allDay,
                          calendarID: defaultEventCalendarID ?? "", notes: nil, location: template?.location, url: nil,
                          alarms: defaultEventReminders(isAllDay: allDay))
    }
}

extension EventProbeModel {
    var durationMinutes: Int { max(0, Int(draft.end.timeIntervalSince(draft.start) / 60)) }

    func setDuration(minutes: Int) {
        draft.end = draft.start.addingTimeInterval(TimeInterval(minutes * 60))
    }

    /// Moves the draft to the day of `date` and keeps the time of the day and the duration.
    func setDay(to date: Date) {
        let calendar = planning.calendar
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        var time = calendar.dateComponents([.hour, .minute], from: draft.start)
        time.year = day.year
        time.month = day.month
        time.day = day.day
        guard let moved = calendar.date(from: time) else { return }
        draft.moveStart(to: moved)
        if draft.isAllDay { setAllDay(true) }
    }

    /// An all-day draft spans its day; leaving "Ganztägig" gives an hour at nine o'clock back.
    func setAllDay(_ allDay: Bool) {
        let calendar = planning.calendar
        let first = calendar.startOfDay(for: draft.start)
        if allDay {
            draft.isAllDay = true
            draft.start = first
            draft.end = calendar.date(byAdding: .day, value: 1, to: first) ?? first.addingTimeInterval(86_400)
        } else {
            draft.isAllDay = false
            draft.start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: first) ?? first
            draft.end = draft.start.addingTimeInterval(3600)
        }
    }
}

// MARK: - After the write

/// What happens when the probe has written the event: the plan shows the day of the event and a capsule offers "Rückgängig".
enum EventProbeAcceptance {
    @MainActor
    static func accepted(_ event: CalendarEvent, planning: PlanningModel, undo: UndoCenter) {
        planning.scope = .day
        planning.jump(to: PlanDay(date: event.start, calendar: planning.calendar))
        var notice = UndoCenter.Notice(title: event.title, action: { Task { await planning.deleteEvent(event, span: .thisEvent) } })
        notice.caption = "Termin eingetragen"
        notice.symbol = "calendar.badge.plus"
        notice.actionHint = "Entfernt den Termin wieder aus dem Kalender"
        undo.show(notice)
    }
}

// MARK: - Presenting

/// Presents the sheet "Terminprobe" for a launch and hands the written event to the plan.
private struct EventProbePresentation: ViewModifier {
    let planning: PlanningModel
    @Binding var launch: EventProbeLaunch?
    /// Called after the probe has written and closed (the form that opened the probe closes with it).
    let onAccepted: (CalendarEvent) -> Void
    @Environment(AppEnvironment.self) private var environment

    func body(content: Content) -> some View {
        content.sheet(item: $launch) { launch in
            EventProbeSheet(launch: launch, planning: planning,
                            calendarAccess: { [environment] in environment.gateway.calendarAccessState },
                            onAccepted: { event in
                                EventProbeAcceptance.accepted(event, planning: planning, undo: environment.undo)
                                onAccepted(event)
                            })
                .modifier(UITestAppearance())
        }
    }
}

extension View {
    /// The sheet "Terminprobe" for `launch`; `onAccepted` runs after the event was written.
    func eventProbeSheet(planning: PlanningModel, launch: Binding<EventProbeLaunch?>,
                         onAccepted: @escaping (CalendarEvent) -> Void = { _ in }) -> some View {
        modifier(EventProbePresentation(planning: planning, launch: launch, onAccepted: onAccepted))
    }
}
