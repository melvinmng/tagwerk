import EventKit
import EventKitUI
import RemindersKit
import SwiftUI
import TagwerkCore
import TagwerkTelemetry

/// Present the native editor directly. Keep one EventKit object for the lifetime of the sheet.
struct NewEventSheet: View {
    let model: PlanningModel
    let day: PlanDay
    var gridRange: Range<Int>?
    var template: CalendarEvent?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @State private var request: SystemEditorRequest?
    @State private var creation: TelemetryMeasurement?
    @State private var usingTagwerkEditor = false

    private var draft: EventDraft {
        model.newEventDraft(on: day, gridRange: gridRange, template: template)
    }

    var body: some View {
        if let request {
            SystemEventEditor(store: request.store, event: request.event) { action, _ in
                if let outcome = action.telemetryOutcome { creation?.finish(outcome) }
                creation = nil
                if action != .canceled { Task { await model.reload() } }
                dismiss()
            }
            .ignoresSafeArea()
            .onDisappear { creation?.finish(.calendarCancelled) }
        } else if !usingTagwerkEditor, environment.gateway.calendarAccessState == .fullAccess, !model.writableCalendars.isEmpty {
            ProgressView().onAppear {
                guard request == nil else { return }
                guard let pair = environment.gateway.eventForSystemEditor(id: nil, draft: draft) else {
                    dismiss()
                    return
                }
                creation = AppTelemetry.client.begin()
                request = SystemEditorRequest(store: pair.store, event: pair.event)
            }
        } else {
            // Creating the first writable calendar must not replace the open form with Apple's editor.
            EventEditSheet(model: model, draft: draft)
                .onAppear { usingTagwerkEditor = true }
        }
    }
}

/// Short form to create or change an event in any writable calendar (mockup J2). New events default to
/// the plan calendar; series ask "Nur diesen Termin" / "Diesen und alle folgenden" on saving (J6).
struct EventEditSheet: View {
    private static let durationChoices = [15, 30, 45, 60, 90]

    let model: PlanningModel
    let existing: CalendarEvent?
    private var onSaved: ((CalendarEvent) -> Void)?
    private var applyToProbe: ((EventDraft) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var environment
    @State private var addingCalendar = false
    @State private var expanded: Field?
    @Environment(\.dynamicTypeSize) private var typeSize
    private enum Field { case startDay, startTime, endDay, endTime }
    @State private var draft: EventDraft
    @State private var askingSpan = false
    /// The reason EventKit refused to save; the sheet stays open with the input so nothing is lost.
    @State private var saveError: String?
    @State private var isSaving = false
    @State private var editing: TelemetryMeasurement?
    @State private var systemEditor: SystemEditorRequest?
    /// The event probe that "Folgen prüfen" opened; the form stays below it and is unchanged when the probe is discarded (A6).
    @State private var probe: EventProbeLaunch?
    /// The alarms of the event (plan P4). A new event starts with the default for events.
    @State private var reminderList: ReminderListModel
    @State private var initial: EventEditSnapshot
    private enum Exit { case close, systemEditor }
    @State private var pendingExit: Exit?

    init(model: PlanningModel, existing: CalendarEvent, onSaved: ((CalendarEvent) -> Void)? = nil) {
        self.model = model
        self.existing = existing
        self.onSaved = onSaved
        let draft = EventDraft(existing)
        _draft = State(initialValue: draft)
        let list = ReminderListModel(list: model.alarms(ofEvent: existing.id), isAllDay: existing.isAllDay)
        _reminderList = State(initialValue: list)
        _initial = State(initialValue: EventEditSnapshot(draft, reminders: list.offsets))
    }

    /// Create a new event, or edit a copy for a probe when it supplies an apply action.
    init(model: PlanningModel, draft: EventDraft, apply: ((EventDraft) -> Void)? = nil) {
        self.model = model
        existing = nil
        applyToProbe = apply
        _draft = State(initialValue: draft)
        let list = ReminderListModel(list: draft.alarms ?? model.defaultEventReminders(isAllDay: draft.isAllDay),
                                     isAllDay: draft.isAllDay)
        _reminderList = State(initialValue: list)
        _initial = State(initialValue: EventEditSnapshot(draft, reminders: list.offsets))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(form: "Titel", text: $draft.title).accessibilityIdentifier(AccessibilityID.EventEdit.title)
                    TextField(form: "Ort", text: location).accessibilityIdentifier(AccessibilityID.EventEdit.location)
                    WrappingToggle("Ganztägig", isOn: $draft.isAllDay)
                        .accessibilityIdentifier(AccessibilityID.EventEdit.allDay)
                    if draft.isAllDay {
                        // Display the last included day and move the range in calendar days.
                        EventTimeFields(draft: $draft, calendar: model.calendar)
                    } else {
                        eventDate("Beginn", selection: start, isStart: true)
                        eventDate("Ende", selection: $draft.end, isStart: false)
                        durationButtons
                    }
                    if existing == nil && applyToProbe == nil {
                        WrappingActionButton(title: String(localized: "Folgen prüfen"), identifier: AccessibilityID.EventEdit.checkConsequences) {
                            checkConsequences()
                        }
                        .disabled(!canSave)
                    }
                } footer: {
                    if !draft.isAllDay {
                        let overlap = model.overlap(start: draft.start, end: draft.end, excluding: existing?.id)
                        let tone = overlap == .none ? Color.greenText : Color.orangeText
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: overlap == .none ? "checkmark.circle" : "exclamationmark.triangle.fill")
                                .font(.subheadline)
                                .foregroundStyle(tone)
                                .accessibilityHidden(true)
                            WrappingTextLabel(text: overlap.fitText, style: .subheadline, color: UIColor(tone),
                                              identifier: AccessibilityID.EventEdit.overlap,
                                              bold: overlap != .none)
                        }
                        .padding(.top, 4)
                    }
                }
                if applyToProbe == nil {
                    Section {
                        Button("Wiederholung und Teilnehmende …") {
                            // For an existing event Apple opens the stored version, without local edits.
                            if existing != nil && hasChanges { pendingExit = .systemEditor }
                            else { openSystemEditor() }
                        }
                        .disabled(!hasValidRange)
                    } footer: {
                        Text("Wiederholung, Teilnehmende und Hinweise stellst du in Apples Termin-Editor ein.")
                            .foregroundStyle(.secondaryText)
                    }
                }
                Section {
                    FormChoiceRow(title: "Kalender", selection: $draft.calendarID, options: model.writableCalendars.map(\.id)) { id in
                        model.writableCalendars.first { $0.id == id }?.title ?? String(localized: "Keine")
                    }
                    if environment.gateway.calendarAccessState == .fullAccess {
                        WrappingActionButton(title: String(localized: "Kalender hinzufügen")) { addingCalendar = true }
                            .sheet(isPresented: $addingCalendar) {
                                CalendarCreationSheet { draft.calendarID = $0.id }
                            }
                    }
                } footer: {
                    WrappingTextLabel(text: String(localized: "Abonnierte Kalender, Feiertage und Geburtstage sind schreibgeschützt und fehlen hier."), style: .footnote)
                }
                Section {
                    TextField(form: "Notiz", text: notes, axis: .vertical).lineLimit(2...6).keyboardDoneButton()
                } header: {
                    WrappingTextLabel(text: String(localized: "Notiz"), style: .headline).accessibilityAddTraits(.isHeader)
                }
                Section {
                    ReminderSelectionRows(model: reminderList, subject: .event, measuresUsage: true, defaultSwitchTitle: nil, customTitle: "Hinweis hinzufügen",
                                          calendar: model.calendar, calendarAlarmStart: draft.start)
                } header: {
                    WrappingTextLabel(text: String(localized: "Hinweise im Kalender"), style: .headline).accessibilityAddTraits(.isHeader)
                } footer: {
                    Text("iOS meldet diese Hinweise selbst, auch in Apple Kalender. Ruhezeiten gelten dafür nicht.")
                        .foregroundStyle(.secondaryText)
                }
            }
            .disabled(isSaving)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: draft.isAllDay) { _, allDay in changeAllDay(to: allDay) }
            .navigationTitle(applyToProbe != nil ? "Details" : (existing == nil ? "Neuer Termin" : "Termin bearbeiten"))
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetToolbarButton(.cancel) {
                        if hasChanges { pendingExit = .close }
                        else { dismiss() }
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if let applyToProbe {
                        SheetToolbarButton(.apply) {
                            draft.alarms = alarmsToWrite()
                            applyToProbe(draft)
                            dismiss()
                        }
                        .disabled(!hasValidRange)
                    } else {
                        SheetToolbarButton(.save) {
                            if existing?.isRecurring == true { askingSpan = true } else { save(span: .thisEvent) }
                        }
                        .disabled(!canSave)
                    }
                }
            }
            .alert("Termin nicht gesichert", isPresented: showsSaveError) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: { Text(saveError ?? "") }
            .confirmationDialog("Dieser Termin wiederholt sich", isPresented: $askingSpan, titleVisibility: .visible) {
                Button("Nur diesen Termin") { save(span: .thisEvent) }
                Button("Diesen und alle folgenden") { save(span: .futureEvents) }
            }
            .sheet(item: $systemEditor) { request in
                SystemEventEditor(store: request.store, event: request.event) { action, event in
                    systemEditor = nil
                    if action == .canceled && existing == nil && hasChanges { return }
                    if let outcome = action.telemetryOutcome { editing?.finish(outcome) }
                    editing = nil
                    if action != .canceled {
                        let saved = action == .saved ? event.map(EventKitGateway.calendarEvent) : nil
                        Task {
                            await model.reload()
                            if let saved { onSaved?(saved) }
                        }
                    }
                    dismiss()
                }
                .ignoresSafeArea()
            }
            // An accepted probe has written the event: the form has nothing left to save.
            .eventProbeSheet(planning: model, launch: $probe, onAccepted: { _ in
                editing = nil
                dismiss()
            })
        }
        .interactiveDismissDisabled(hasChanges || isSaving)
        .alert("Änderungen am Termin verwerfen?", isPresented: askingToDiscard, presenting: pendingExit) { exit in
            switch exit {
            case .close:
                Button("Verwerfen und schließen", role: .destructive) { dismiss() }
            case .systemEditor:
                Button("Verwerfen und Apple-Editor öffnen", role: .destructive) { openSystemEditor() }
            }
            Button("Weiter bearbeiten", role: .cancel) {}
        }
        .onAppear {
            if applyToProbe == nil, editing == nil { editing = AppTelemetry.client.begin() }
        }
        .onDisappear {
            if !isSaving { editing?.finish(.calendarCancelled) }
        }
    }

    private var hasChanges: Bool {
        EventEditSnapshot(draft, reminders: reminderList.offsets) != initial
    }

    private var askingToDiscard: Binding<Bool> {
        Binding(get: { pendingExit != nil }, set: { if !$0 { pendingExit = nil } })
    }

    private var hasValidRange: Bool {
        draft.isAllDay ? draft.end > draft.start : draft.hasValidRange
    }

    private var canSave: Bool {
        !isSaving && !draft.title.trimmingCharacters(in: .whitespaces).isEmpty && !draft.calendarID.isEmpty && hasValidRange
    }

    /// "Folgen prüfen": the draft goes into the probe with its calendar, place and reminders; nothing is written.
    private func checkConsequences() {
        var probeDraft = draft
        probeDraft.alarms = alarmsToWrite()
        probe = EventProbeLaunch(draft: probeDraft)
    }

    private var durationButtons: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Termindauer")
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            WrappingRowLayout(spacing: 8) {
                ForEach(Self.durationChoices, id: \.self) { minutes in
                    durationButton(minutes)
                }
            }
        }
    }

    private func durationButton(_ minutes: Int) -> some View {
        let end = draft.start.addingTimeInterval(TimeInterval(minutes * 60))
        let selected = draft.end == end
        return Button {
            draft.end = end
            expanded = nil
        } label: {
            Text("\(minutes) min")
                .font(.subheadline.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .frame(minWidth: 44, minHeight: 44)
                .background(selected ? Color.accentColor.opacity(0.14) : Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
                .overlay {
                    if selected { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(minutes) Minuten"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(AccessibilityID.EventEdit.duration(minutes))
    }

    private func eventDate(_ title: LocalizedStringKey, selection: Binding<Date>, isStart: Bool) -> some View {
        let day: Field = isStart ? .startDay : .endDay
        let time: Field = isStart ? .startTime : .endTime
        let earliest = isStart ? Date.distantPast : draft.start
        return VStack(alignment: .leading) {
            AdaptiveValueRow {
                Text(title).fixedSize(horizontal: false, vertical: true)
            } value: {
                WrappingRowLayout(spacing: 6) {
                    let date = selection.wrappedValue.formatted(date: typeSize >= .xxLarge ? .numeric : .abbreviated, time: .omitted)
                    Button {
                        expanded = expanded == day ? nil : day
                    } label: {
                        Text(date).frame(minHeight: 32)
                    }
                    .accessibilityLabel(isStart ? Text("Startdatum") : Text("Enddatum"))
                    .accessibilityValue(date)
                    .popover(isPresented: Binding(get: { expanded == day }, set: { if !$0 { expanded = nil } })) {
                        DatePicker(title, selection: selection, in: earliest..., displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .frame(idealWidth: 340)
                            .padding(8)
                            .presentationCompactAdaptation(.popover)
                            .onChange(of: selection.wrappedValue) { _, _ in expanded = nil }
                    }
                    .accessibilityIdentifier(isStart ? AccessibilityID.EventEdit.startDate : AccessibilityID.EventEdit.endDate)
                    let clock = selection.wrappedValue.formatted(date: .omitted, time: .shortened)
                    Button {
                        expanded = expanded == time ? nil : time
                    } label: {
                        Text(clock).frame(minHeight: 32)
                    }
                    .accessibilityLabel(isStart ? Text("Startzeit") : Text("Endzeit"))
                    .accessibilityValue(clock)
                    .accessibilityIdentifier(isStart ? AccessibilityID.EventEdit.startTime : AccessibilityID.EventEdit.endTime)
                }
                .font(.subheadline.monospacedDigit())
                .buttonStyle(.bordered)
            }
            if expanded == time {
                DatePicker(title, selection: selection, in: earliest..., displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel).labelsHidden()
            }
        }
    }

    /// Moving the start moves the end with it, so the duration stays and the range cannot invert.
    private var start: Binding<Date> {
        Binding(get: { draft.start }, set: { draft.moveStart(to: $0) })
    }

    private var showsSaveError: Binding<Bool> {
        Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })
    }

    /// An empty field means no location (`nil`), so the event does not carry an empty string.
    private var location: Binding<String> {
        Binding(get: { draft.location ?? "" }, set: { draft.location = $0.isEmpty ? nil : $0 })
    }

    private var notes: Binding<String> {
        Binding(get: { draft.notes ?? "" }, set: { draft.notes = $0.isEmpty ? nil : $0 })
    }

    /// An all-day event has no hour distances. A new event that still has the default list gets the all-day default.
    private func changeAllDay(to allDay: Bool) {
        let untouchedDefault = existing == nil && reminderList.offsets == model.defaultEventReminders(isAllDay: !allDay)
        reminderList.configure(isAllDay: allDay, defaultOffsets: [])
        if untouchedDefault { reminderList.setList(model.defaultEventReminders(isAllDay: allDay)) }
    }

    /// The alarms to write: `nil` leaves them alone (nothing changed, or a new event without any).
    private func alarmsToWrite() -> [ReminderOffset]? {
        let list = reminderList.offsets
        // A new event always carries Tagwerk's list, also an empty one, so the default alert iOS adds is removed (#358).
        if existing == nil { return list }
        return list == initial.reminders && draft.isAllDay == initial.isAllDay ? nil : list
    }

    private func save(span: EventSpan) {
        guard hasValidRange else { return }
        draft.alarms = alarmsToWrite()
        isSaving = true
        editing = nil
        let attempt = AppTelemetry.client.begin()
        Task {
            defer { isSaving = false }
            do {
                if let existing {
                    let updated = try await model.updateEventReportingErrors(existing, with: draft, span: span)
                    onSaved?(updated)
                } else {
                    _ = try await model.createEventReportingErrors(draft)
                }
                attempt?.finish(.calendarSaved)
                dismiss()
            } catch {
                attempt?.finish(.calendarFailed)
                saveError = TaskListModel.message(for: error)
            }
        }
    }

    private func openSystemEditor() {
        guard hasValidRange else { return }
        draft.alarms = alarmsToWrite()
        guard let pair = environment.gateway.eventForSystemEditor(id: existing?.id, draft: draft) else {
            saveError = TaskListModel.message(for: TaskWriteError.notFound)
            return
        }
        systemEditor = SystemEditorRequest(store: pair.store, event: pair.event)
    }
}

struct SystemEditorRequest: Identifiable {
    let id = UUID()
    let store: EKEventStore
    let event: EKEvent
}

extension EKEventEditViewAction {
    /// A deletion refreshes the calendar but is outside the save and cancellation metrics.
    var telemetryOutcome: TelemetryOutcome? {
        switch self {
        case .saved: .calendarSystemSaved
        case .canceled: .calendarCancelled
        case .deleted: nil
        @unknown default: nil
        }
    }
}

/// Apple's full event editor (repeat rules, attendees, alerts).
struct SystemEventEditor: UIViewControllerRepresentable {
    let store: EKEventStore
    let event: EKEvent
    let onFinish: (EKEventEditViewAction, EKEvent?) -> Void

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let controller = EKEventEditViewController()
        controller.eventStore = store
        controller.event = event
        controller.editViewDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: EKEventEditViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let onFinish: (EKEventEditViewAction, EKEvent?) -> Void

        init(onFinish: @escaping (EKEventEditViewAction, EKEvent?) -> Void) {
            self.onFinish = onFinish
        }

        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            onFinish(action, controller.event)
        }
    }
}
