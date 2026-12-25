import RemindersKit
import SwiftUI
import TagwerkCore

/// One sheet for events, Tagwerk blocks and the lunch break (design §13.15 U1): head, time with ±15 min,
/// "Zählt als", task and actions in the same order; locked rows stay visible and say why.
struct EntrySheet: View {
    let entry: DayEntry
    let model: PlanningModel
    let onShowTask: (TaskID) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(AppEnvironment.self) private var environment
    /// The alarms of the open event or block while its page "Erinnerungen" is edited (plan KE1b); loaded once per opened event.
    @State private var eventReminders: EventReminderModel?
    @State private var showingReminders = false
    /// What the model above was loaded for (`reminderLoadKey`): coming back from the page runs `.task` again and must not replace
    /// the model (a write that is still running would be shown as the old list).
    @State private var eventRemindersLoadKey: String?
    @State private var askingReminderReach = false
    /// Why the last write of the alarms failed; the change stays in the model for a second attempt.
    @State private var reminderError: String?
    @State private var editing = false
    @State private var movingDay = false
    @State private var askingDelete = false
    @State private var pendingSeriesChange: SeriesChange?
    /// Deadline marking (DL2): series question and removal with preparation links.
    @State private var askingMarkSeries = false
    @State private var confirmingUnmark: CalendarEvent?

    /// A change of a series occurrence waiting for "Nur diesen / alle folgenden".
    private enum SeriesChange: Identifiable {
        case time(Range<Int>)
        case availability(free: Bool)
        var id: String {
            switch self {
            case .time(let range): "time-\(range)"
            case .availability(let free): "free-\(free)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            eventPresentations(Form {
                switch current {
                case .lunch(let day, let range): lunchContent(day: day, range: range)
                case .event(let event, let taskID): eventContent(event, taskID: taskID)
                }
            })
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .toolbar { ToolbarItem(placement: .confirmationAction) { SheetToolbarButton(.done) { dismiss() } } }
        }
        // "Erledigt" for the linked task leaves the sheet open: the capsule with "Rückgängig" belongs inside it.
        .undoCapsuleHost(.sheet)
        // Unsaved changes of the page "Erinnerungen" would be lost or written without the question for a series.
        .interactiveDismissDisabled(eventReminders?.hasChanges == true)
        .formSheetPresentation()
    }

    /// The entry as the model shows it now (times change while the sheet is open).
    private var current: DayEntry {
        switch entry {
        case .lunch(let day, let range):
            return .lunch(day: day, range: model.lunch(on: day) ?? range)
        case .event(let event, let taskID):
            let fresh = model.days.lazy.flatMap { $0.events + $0.blocks }.first { $0.id == event.id }
            return .event(fresh ?? event, taskID)
        }
    }

    private var navigationTitle: String {
        switch current {
        case .lunch: String(localized: "Mittagspause")
        case .event(let event, let taskID):
            taskID != nil && model.canEditAsBlock(event) ? String(localized: "Zeitblock") : String(localized: "Termin")
        }
    }

    // MARK: Event and block

    @ViewBuilder
    private func eventContent(_ event: CalendarEvent, taskID: TaskID?) -> some View {
        let isBlock = taskID != nil && model.canEditAsBlock(event)
        let deadline = model.importantDeadline(for: event)
        Section {
            let relative = deadline.map { DeadlineText(calendar: model.calendar).relative($0.day, today: model.today) }
            eventHeader(event, deadline: relative)
            if let calendar = model.calendarTitle(event.calendarID) {
                eventAttribute("Kalender", value: calendar, locked: !event.isEditable)
            }
            if event.isRecurring {
                Label("Wiederholt sich", systemImage: "arrow.trianglehead.2.clockwise").foregroundStyle(.secondaryText)
            }
            if let location = event.location, !location.isEmpty {
                eventAttribute("Ort", value: location)
            }
            TravelInfoRow(event: event, model: model)
            if let notes = event.notes, !notes.isEmpty, !CalendarBlockRules.isBlockNote(notes) {
                WrappingTextLabel(text: notes, style: .subheadline, color: UIColor(Color.secondaryText))
            }
        }

        if !event.isAllDay {
            Section {
                stepRow(.start, value: EventProbeText.clock(event.start, calendar: model.calendar), enabled: model.canDrag(event)) { step in
                    let range = minutesRange(event)
                    change(event, to: (range.lowerBound + step)..<(range.upperBound + step))
                }
                stepRow(.duration, value: CapacityText.duration(minutesRange(event).count), enabled: model.canDrag(event)) { step in
                    let range = minutesRange(event)
                    change(event, to: range.lowerBound..<max(range.lowerBound + 15, range.upperBound + step))
                }
            } footer: {
                if let reason = lockReason(event) { Text(reason).foregroundStyle(.secondaryText) }
            }
        }

        if let eventReminders {
            Section {
                if let reminderError {
                    Label(reminderError, systemImage: "exclamationmark.triangle").foregroundStyle(.redText)
                }
                eventRemindersRow(eventReminders)
            }
        }

        Section {
            AdaptiveSegments(title: "Zählt als",
                             selection: Binding(get: { event.isBusy }, set: { busy in setAvailability(event, free: !busy) }),
                             options: [true, false]) {
                $0 ? Text("Belegt") : Text("Frei")
            }
        } footer: {
            Text("„Frei“ gilt nur in Tagwerk: Der Termin bleibt im Kalender, zählt aber nicht zur belegten Zeit.")
                .foregroundStyle(.secondaryText)
        }

        deadlineSection(event)
        if let deadline {
            PreparationSection(deadline: deadline, model: model) { event in
                model.showDay(of: event)
                dismiss()
            }
        } else {
            preparationTargetSection(event)
        }

        Section {
            if let task = model.linkedTask(eventID: event.id) {
                LabeledContent(task.title) { Text(verbatim: originText(event)).foregroundStyle(.secondaryText) }
                if let progress = model.sessionProgress[task.id] {
                    // Mockup FS1: planned time against the effort.
                    Text("\(CapacityText.duration(progress.blocked)) von \(CapacityText.duration(progress.estimate)) eingeplant")
                        .font(.footnote).foregroundStyle(progress.remaining > 0 ? Color.orangeText : Color.secondaryText)
                }
                Button("Aufgabe zeigen") {
                    dismiss()
                    onShowTask(task.id)
                }
                Button("Erledigt") { Task { await model.taskList.complete(task.id); await model.reload() } }
                if model.linkOrigin(eventID: event.id) == .manual {
                    Button("Verknüpfung lösen", role: .destructive) { Task { await model.unlink(eventID: event.id) } }
                }
            } else {
                NavigationLink("Mit Aufgabe verknüpfen …") { TaskLinkPicker(model: model, eventID: event.id) { dismiss() } }
            }
        } header: {
            Text("Aufgabe").foregroundStyle(.secondaryText)
        }

        if !event.mergedCalendarIDs.isEmpty {
            Section {
                Button("Getrennt anzeigen") {
                    Task { await model.showSeparately(event) }
                    dismiss()
                }
            } header: {
                Text("In \(event.mergedCalendarIDs.count + 1) Kalendern").foregroundStyle(.secondaryText)
            } footer: {
                Text("Zusammengefasst auf deinen Wunsch; gezeigt wird die Kopie mit den meisten Angaben.")
                    .foregroundStyle(.secondaryText)
            }
        }

        Section {
            if let linked = model.linkedTask(eventID: event.id) {
                // A linked calendar event starts the timer for its task; a time block also sizes the session to the block.
                if isBlock { FocusStartButton(block: event) } else { FocusStartButton(task: linked) }
            }
            if isBlock && model.linkedTask(eventID: event.id) != nil { duplicateRow(event) }
            if isBlock { Button("Auf anderen Tag …") { movingDay = true } }
            if event.isEditable && !event.isInvitation {
                Button("Bearbeiten …") { editing = true }
                Button(isBlock ? "Zeitblock löschen" : "Termin löschen", role: .destructive) { askingDelete = true }
            }
            Button(event.isInvitation ? "In Kalender-App antworten" : "Im Kalender öffnen") {
                if let url = URL(string: "calshow:\(Int(event.start.timeIntervalSinceReferenceDate))") { openURL(url) }
            }
        }
    }

    /// Sheets and dialogs of an event. They hang on the form, not on a section: inside a form a section passes
    /// its modifiers on to every row, so several rows presented the same sheet at once and SwiftUI closed the
    /// whole stack, including this sheet ("Auf anderen Tag …").
    @ViewBuilder
    private func eventPresentations(_ content: some View) -> some View {
        if case .event(let event, _) = current {
            content
                .sheet(isPresented: $editing) {
                    EventEditSheet(model: model, existing: event, day: PlanDay(date: event.start, calendar: model.calendar))
                }
                .sheet(isPresented: $movingDay) { BlockDaySheet(block: event, model: model) { dismiss() } }
                .navigationDestination(isPresented: $showingReminders) {
                    if let eventReminders { EventReminderPage(model: eventReminders, calendar: model.calendar, start: event.start, title: event.title) }
                }
                .task(id: reminderLoadKey(for: event)) { loadEventReminders(for: event) }
                .onChange(of: showingReminders) { _, showing in if !showing { finishEditingReminders() } }
                .confirmationDialog(ReminderReachText.title(.event), isPresented: $askingReminderReach, titleVisibility: .visible) {
                    let day = PlanDay(date: event.start, calendar: model.calendar)
                    Button(ReminderReachText.onlyThis(day, calendar: model.calendar)) { saveReminders(span: .thisEvent) }
                    Button(ReminderReachText.fromThis(day, calendar: model.calendar)) { saveReminders(span: .futureEvents) }
                    Button("Abbrechen", role: .cancel) { eventReminders?.discard() }
                }
                .confirmationDialog(event.isRecurring ? "Dieser Termin wiederholt sich" : "Löschen?", isPresented: $askingDelete,
                                    titleVisibility: .visible) {
                    if event.isRecurring {
                        Button("Nur diesen Termin löschen", role: .destructive) { delete(event, .thisEvent) }
                        Button("Diesen und alle folgenden löschen", role: .destructive) { delete(event, .futureEvents) }
                    } else {
                        Button("Löschen", role: .destructive) { delete(event, .thisEvent) }
                    }
                }
                .confirmationDialog("Dieser Termin wiederholt sich", isPresented: hasSeriesChange, titleVisibility: .visible,
                                    presenting: pendingSeriesChange) { change in
                    Button("Nur diesen Termin") { apply(change, to: event, series: false) }
                    Button("Diesen und alle folgenden") { apply(change, to: event, series: true) }
                }
        } else {
            content
        }
    }

    // MARK: Reminders of an event or block (KE1b)

    /// Whether the reminders of this event are those of a deadline: the notifications of Tagwerk for a deadline and the alarms of
    /// its calendar event, on the same page as for every other event.
    private func showsDeadlineReminders(_ event: CalendarEvent) -> Bool {
        environment.settings.deadlineCalendarNotifications && (model.isInDeadlineCalendar(event) || model.isMarkedDeadline(event))
    }

    /// The model is loaded again when the event changes or becomes a deadline (or stops being one) while the sheet is open.
    private func reminderLoadKey(for event: CalendarEvent) -> String {
        "\(event.id)|\(showsDeadlineReminders(event))"
    }

    /// One EventKit read per opened event, not per drawing of the sheet. The row exists for every event and block: for a deadline
    /// the page shows its two lists (`DeadlineReminderModel`), for the others the alarms of the calendar or the notifications of
    /// Tagwerk (KE4b).
    private func loadEventReminders(for event: CalendarEvent) {
        let key = reminderLoadKey(for: event)
        guard eventRemindersLoadKey != key || eventReminders == nil else { return }
        eventRemindersLoadKey = key
        reminderError = nil
        let alarms = model.alarms(ofEvent: event.id)
        if showsDeadlineReminders(event) {
            let environment = environment
            let calendar = model.calendar
            eventReminders = EventReminderModel(event: event, alarms: alarms) { alarms in
                DeadlineReminderModel(event: event, overrides: environment.reminderOverrides,
                                      defaults: environment.settings.reminderDefaults, calendar: calendar, calendarAlarms: alarms)
            }
        } else {
            let notifications = EventNotificationModel(event: event, overrides: environment.reminderOverrides, calendar: model.calendar,
                                                      defaults: environment.settings.reminderDefaults)
            eventReminders = EventReminderModel(event: event, alarms: alarms, notifications: notifications)
        }
    }

    /// "Erinnerungen" with the short form of the alarms; opens the page in the navigation stack of the sheet.
    private func eventRemindersRow(_ reminders: EventReminderModel) -> some View {
        Button { showingReminders = true } label: {
            AdaptiveValueRow {
                WrappingTextLabel(text: String(localized: "Erinnerungen"))
            } value: {
                HStack(spacing: 8) {
                    WrappingTextLabel(text: reminders.rowSummary(calendar: model.calendar),
                                      color: UIColor(Color.secondaryText), compact: true)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .foregroundStyle(.secondaryText)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        // One element for VoiceOver: "Erinnerungen, 15 Minuten vorher + 1 weitere, Taste".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Erinnerungen")
        .accessibilityValue(reminders.rowSummary(calendar: model.calendar))
        .accessibilityIdentifier(AccessibilityID.EventReminders.row)
    }

    /// Called when the page is left: nothing without changes, the question for the reach for a series, else the write.
    private func finishEditingReminders() {
        guard let reminders = eventReminders, reminders.hasChanges else { return }
        if reminders.asksReach { askingReminderReach = true } else { saveReminders(span: .thisEvent) }
    }

    /// Writes the alarms with the current state of the event, so a version changed in the meantime causes no conflict.
    private func saveReminders(span: EventSpan) {
        guard let reminders = eventReminders else { return }
        let notificationsChanged = reminders.notificationsChanged
        let addsNotifications = reminders.addsNotifications
        Task {
            do {
                try await reminders.commit(span: span) { alarms, span in
                    guard case .event(let fresh, _) = current else { return }
                    var draft = EventDraft(fresh)
                    draft.alarms = alarms
                    _ = try await model.updateEventReportingErrors(fresh, with: draft, span: span)
                }
                reminderError = nil
                if notificationsChanged { environment.notifications.scheduleSoon() }
                if addsNotifications { Task { await askForNotificationPermission() } }
            } catch {
                reminderError = TaskListModel.message(for: error)
            }
        }
    }

    /// The first notification of Tagwerk for an event asks iOS for the permission, as the other places that add notifications do.
    /// This runs after the write and does not hold the page back: the system dialog waits for an answer.
    private func askForNotificationPermission() async {
        await environment.notifications.refreshAuthorization()
        if environment.notifications.authorization == .notDetermined { await environment.notifications.requestAuthorization() }
    }

    // MARK: Deadline (DL2, DV1)

    /// "Als Deadline markieren" (Tagwerk only); for deadline calendar events only a note.
    @ViewBuilder
    private func deadlineSection(_ event: CalendarEvent) -> some View {
        let calendarName = model.calendarTitle(event.calendarID) ?? String(localized: "Kalender")
        Section {
            if model.isInDeadlineCalendar(event) {
                Label(String(localized: "Deadline · aus Kalender \(calendarName)"), systemImage: "flag.fill").foregroundStyle(.redText)
            } else {
                Toggle("Als Deadline markieren", isOn: Binding(get: { model.isMarkedDeadline(event) }, set: { mark in
                    setMarked(event, mark)
                }))
                .tint(.red)
            }
        } header: {
            Text("Deadline").foregroundStyle(.secondaryText)
        } footer: {
            if !model.isInDeadlineCalendar(event) {
                Text("Gilt nur in Tagwerk. Der Kalender „\(calendarName)“ bleibt unverändert.")
                    .foregroundStyle(.secondaryText)
            }
        }
        .seriesMarkQuestion(isPresented: $askingMarkSeries, event: event, model: model)
        .unmarkConfirmation(event: $confirmingUnmark, model: model, undo: environment.undo)
    }

    private func setMarked(_ event: CalendarEvent, _ mark: Bool) {
        if mark {
            if event.isRecurring { askingMarkSeries = true } else { Task { await model.markDeadline(event, series: false) } }
        } else if model.needsUnmarkConfirmation(event) {
            confirmingUnmark = event
        } else {
            Task { await model.unmarkDeadline(event, undo: environment.undo) }
        }
    }

    /// For an ordinary event: the deadline it prepares for, or "Zu Deadline zuordnen …".
    @ViewBuilder
    private func preparationTargetSection(_ event: CalendarEvent) -> some View {
        Section {
            if let target = model.preparationTarget(forEventID: event.id) ?? model.deadlineMarks.preparationTarget(for: event) {
                let text = DeadlineText(calendar: model.calendar)
                Label(text.preparationMark(target, today: model.today), systemImage: "link")
                if let deadline = model.deadline(for: target) {
                    NavigationLink("Deadline zeigen") {
                        DeadlinePreparationForm(deadline: deadline, model: model) { event in
                            model.showDay(of: event)
                            dismiss()
                        }
                    }
                    Button("Zuordnung lösen", role: .destructive) {
                        Task { await model.unlinkPreparation(event, from: deadline, undo: environment.undo) }
                    }
                }
            } else {
                NavigationLink("Zu Deadline zuordnen …") { DeadlinePicker(event: event, model: model) {} }
            }
        } header: {
            Text("Vorbereitung").foregroundStyle(.secondaryText)
        }
    }

    private func change(_ event: CalendarEvent, to range: Range<Int>) {
        if event.isRecurring {
            pendingSeriesChange = .time(range)
        } else {
            Task { await model.setTime(of: event, startMinutes: range.lowerBound, endMinutes: range.upperBound, span: .thisEvent) }
        }
    }

    private func setAvailability(_ event: CalendarEvent, free: Bool) {
        if event.isRecurring {
            pendingSeriesChange = .availability(free: free)
        } else {
            Task { await model.setFree([event], free: free, series: false) }
        }
    }

    private func apply(_ change: SeriesChange, to event: CalendarEvent, series: Bool) {
        switch change {
        case .time(let range):
            Task { await model.setTime(of: event, startMinutes: range.lowerBound, endMinutes: range.upperBound,
                                       span: series ? .futureEvents : .thisEvent) }
        case .availability(let free):
            Task { await model.setFree([event], free: free, series: series) }
        }
    }

    private var hasSeriesChange: Binding<Bool> {
        Binding(get: { pendingSeriesChange != nil }, set: { if !$0 { pendingSeriesChange = nil } })
    }

    private func delete(_ event: CalendarEvent, _ span: EventSpan) {
        Task {
            await model.deleteEvent(event, span: span)
            dismiss()
        }
    }

    private func lockReason(_ event: CalendarEvent) -> String? {
        if event.isInvitation { return String(localized: "Einladung: Zeit und Titel legt die einladende Person fest.") }
        if !event.isEditable { return String(localized: "Abonnierter oder schreibgeschützter Kalender: Zeit und Titel sind hier nicht änderbar.") }
        return nil
    }

    // MARK: Lunch

    @ViewBuilder
    private func lunchContent(day: PlanDay, range: Range<Int>) -> some View {
        Section {
            Text("Mittagspause").font(.headline)
            Text(model.hasOwnLunch(on: day) ? "Nur an diesem Tag geändert" : "Standard aus den Einstellungen")
                .foregroundStyle(.secondaryText)
        }
        Section {
            DatePicker("Beginn", selection: lunchStart(range, on: day), displayedComponents: .hourAndMinute)
            ValueStepper("Dauer", value: lunchDuration(range, on: day), in: 15...max(15, 24 * 60 - range.lowerBound), step: 15,
                         kind: .durationMinutes, unit: "min", appliesWhileTyping: false, display: CapacityText.duration)
        } footer: {
            Text("Änderungen gelten nur für diesen Tag.").foregroundStyle(.secondaryText)
        }
        Section {
            if model.hasOwnLunch(on: day) {
                Button("Für alle Tage übernehmen") { Task { await model.applyLunchToAllDays(from: day) } }
                Button("Standard wiederherstellen") { Task { await model.resetLunch(on: day) } }
            }
            Button("Heute keine Pause", role: .destructive) {
                Task { await model.removeLunch(on: day) }
                dismiss()
            }
        }
    }

    // MARK: Helpers

    private enum TimeControl {
        case start, duration

        var title: String {
            switch self {
            case .start: String(localized: "Beginn")
            case .duration: String(localized: "Dauer")
            }
        }

        func action(increasing: Bool) -> String {
            switch (self, increasing) {
            case (.start, false): String(localized: "Beginn 15 Minuten früher")
            case (.start, true): String(localized: "Beginn 15 Minuten später")
            case (.duration, false): String(localized: "Dauer um 15 Minuten kürzen")
            case (.duration, true): String(localized: "Dauer um 15 Minuten verlängern")
            }
        }
    }

    private func stepRow(_ control: TimeControl, value: String, enabled: Bool, step: @escaping (Int) -> Void) -> some View {
        AdaptiveValueRow {
            WrappingTextLabel(text: control.title)
        } value: {
            HStack(spacing: 8) {
                stepButton(control, increasing: false, enabled: enabled) { step(-15) }
                WrappingTextLabel(text: value, compact: true, alignment: .center, digitWeight: .medium)
                    .frame(minWidth: 64)
                stepButton(control, increasing: true, enabled: enabled) { step(15) }
            }
        }
    }

    private func stepButton(_ control: TimeControl, increasing: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: increasing ? "plus" : "minus")
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                // Medium sheets scale the content slightly. Keep a full 44 pt hit area on screen.
                .frame(width: 48, height: 48)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .accessibilityLabel(control.action(increasing: increasing))
    }

    private func minutesRange(_ event: CalendarEvent) -> Range<Int> {
        let dayStart = PlanDay(date: event.start, calendar: model.calendar).startDate(in: model.calendar)
        let start = Int(event.start.timeIntervalSince(dayStart) / 60)
        return start..<(start + max(15, Int(event.end.timeIntervalSince(event.start) / 60)))
    }

    /// The start of the lunch break as a time of day for the time picker; a change moves the break and keeps its length.
    private func lunchStart(_ range: Range<Int>, on day: PlanDay) -> Binding<Date> {
        let calendar = model.calendar
        return Binding(
            get: { day.date(wallMinutes: range.lowerBound, calendar: calendar) },
            set: { date in
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                let start = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                Task { await model.setLunch(startMinutes: start, minutes: range.count, on: day) }
            }
        )
    }

    /// The length of the lunch break; a change keeps its start.
    private func lunchDuration(_ range: Range<Int>, on day: PlanDay) -> Binding<Int> {
        Binding(
            get: { range.count },
            set: { minutes in Task { await model.setLunch(startMinutes: range.lowerBound, minutes: minutes, on: day) } }
        )
    }

    private func eventHeader(_ event: CalendarEvent, deadline: String?) -> some View {
        let schedule = EventScheduleText(start: event.start, end: event.end, allDay: event.isAllDay, calendar: model.calendar)
        return VStack(alignment: .leading, spacing: 6) {
            if let deadline {
                HStack(spacing: 6) {
                    Image(systemName: "flag.fill")
                        .font(.footnote)
                        .foregroundStyle(.redText)
                        .accessibilityHidden(true)
                    WrappingTextLabel(text: String(localized: "Deadline") + " · " + deadline,
                                      style: .subheadline, color: UIColor(Color.redText), bold: true)
                }
            }
            WrappingTextLabel(text: event.title, style: .title3, identifier: "entry.title", bold: true)
                .accessibilityAddTraits(.isHeader)
            WrappingTextLabel(text: schedule.date, style: .subheadline, color: UIColor(Color.secondaryText),
                              identifier: "entry.date")
            WrappingTextLabel(text: schedule.time, identifier: "entry.time", digitWeight: .medium)
        }
        .padding(.vertical, 4)
    }

    private func eventAttribute(_ title: LocalizedStringResource, value: String, locked: Bool = false) -> some View {
        AdaptiveValueRow {
            WrappingTextLabel(text: String(localized: title))
        } value: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if locked {
                    Image(systemName: "lock.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondaryText)
                        .accessibilityLabel("Schreibgeschützt")
                }
                WrappingTextLabel(text: value, color: UIColor(Color.secondaryText), compact: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "Duplizieren" with its target (mockup DU1); disabled with a reason when the day has no free stretch.
    @ViewBuilder
    private func duplicateRow(_ event: CalendarEvent) -> some View {
        if let target = model.duplicateTarget(for: event) {
            Button {
                Task { await model.duplicateBlock(event); dismiss() }
            } label: {
                LabeledContent("Duplizieren") {
                    Text(verbatim: "\(DateText.time(minutes: target.lowerBound, calendar: model.calendar)) · \(CapacityText.duration(target.count))")
                        .foregroundStyle(.secondaryText)
                }
            }
        } else {
            LabeledContent("Duplizieren", value: String(localized: "kein freier Platz mehr"))
                .foregroundStyle(.secondaryText)
        }
    }

    private func originText(_ event: CalendarEvent) -> String {
        switch model.linkOrigin(eventID: event.id) {
        case .url?: String(localized: "Tagwerk-Block")
        case .manual?: String(localized: "manuell verknüpft")
        case .automatic?: String(localized: "automatisch erkannt")
        case nil: ""
        }
    }
}

/// Picks a task to link an event to.
struct TaskLinkPicker: View {
    let model: PlanningModel
    let eventID: String
    let onDone: () -> Void
    @State private var search = ""

    var body: some View {
        let items = filtered
        List(items) { task in
            Button {
                Task {
                    await model.link(eventID: eventID, to: task.id)
                    onDone()
                }
            } label: { TaskChoiceLabel(task: task, symbol: "link") }
            .foregroundStyle(.primary)
        }
        .overlay {
            if items.isEmpty {
                if search.isEmpty { ContentUnavailableView("Keine offenen Aufgaben", systemImage: "checkmark.circle") }
                else { ContentUnavailableView.search(text: search) }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .adaptiveListSearch(text: $search, prompt: Text("Aufgabe suchen"))
        .navigationTitle("Aufgabe wählen")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }

    private var filtered: [TaskItem] {
        let open = sortedTasks(model.taskList.items.filter { !$0.isCompleted }, calendar: model.calendar)
        guard !search.isEmpty else { return open }
        return open.filter { $0.title.localizedCaseInsensitiveContains(search) }
    }
}

/// Include the source when several lists or projects have identically named tasks.
struct TaskChoiceLabel: View {
    let task: TaskItem
    let symbol: String

    var body: some View {
        let path = ([task.container.name] + task.subContainers.map(\.name)).filter { !$0.isEmpty }.joined(separator: " · ")
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                if !path.isEmpty { Text(path).font(.caption).foregroundStyle(.secondaryText) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.callout).foregroundStyle(.tint).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(task.title)
        .accessibilityValue(path)
    }
}
