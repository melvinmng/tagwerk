import RemindersKit
import SwiftUI
import TagwerkCore

/// One submission per sheet. Claim the tap synchronously and stay locked through dismissal.
@MainActor @Observable
final class BlockDuplication {
    private(set) var isSubmitting = false
    private(set) var errorMessage: String?

    @discardableResult
    func submit(_ block: CalendarEvent, target: Range<Int>, model: PlanningModel,
                onSuccess: @escaping () -> Void) -> Task<Void, Never>? {
        guard !isSubmitting else { return nil }
        isSubmitting = true
        errorMessage = nil
        return Task {
            do {
                try await model.duplicateBlock(block, target: target)
                onSuccess()
            } catch {
                errorMessage = TaskListModel.message(for: error)
                isSubmitting = false
            }
        }
    }
}

/// One sheet for events, Tagwerk blocks and the lunch break (design §13.15 U1): head, start and end,
/// "Zählt als", task and actions in the same order; locked rows stay visible and say why.
struct EntrySheet: View {
    let entry: DayEntry
    let model: PlanningModel
    let onShowTask: (TaskID) -> Void
    var onStudyFocus: ((StudyBlockFocus) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(AppEnvironment.self) private var environment
    @State private var updatedEvent: CalendarEvent?
    @State private var eventReminders: EventReminderModel?
    @State private var showingReminders = false
    @State private var savingReminders = false
    @State private var askingReminderReach = false
    /// Why the last write of the alarms failed; the change stays in the model for a second attempt.
    @State private var reminderError: String?
    @State private var timeDraft: EventDraft?
    @State private var savingTime = false
    @State private var timeError: String?
    @State private var copiedEventLink: URL?
    @State private var showingStaleEventLink = false
    @State private var editing = false
    @State private var usingTemplate = false
    @State private var duplication = BlockDuplication()
    @State private var unlinking = EventLinkSubmission()
    @State private var movingDay = false
    @State private var askingDelete = false
    @State private var pendingSeriesChange: SeriesChange?
    /// Deadline marking (DL2): series question and removal with preparation links.
    @State private var askingMarkSeries = false
    @State private var confirmingUnmark: CalendarEvent?
    @State private var pendingLunchDefault: LunchDefaultProposal?

    /// A change of a series occurrence waiting for "Nur diesen / alle folgenden".
    private enum SeriesChange: Identifiable {
        case time(EventDraft)
        case availability(free: Bool)
        var id: String {
            switch self {
            case .time: "time"
            case .availability(let free): "free-\(free)"
            }
        }
    }

    var body: some View {
        NavigationStack {
            eventPresentations(Form {
                switch current {
                case .lunch(let day, _): lunchContent(day: day, range: model.lunch(on: day))
                case .event(let event, let taskID): eventContent(event, taskID: taskID)
                }
            })
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .opaqueNavigationBar()
            .alert("Hinweis", isPresented: $showingStaleEventLink) {
                Button("OK") {}
            } message: {
                Text("Der Termin wurde geändert oder ist nicht mehr verfügbar. Prüfe den Link im Kalender.")
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SheetToolbarButton(.done) {
                        if let timeDraft, let event = current.calendarEvent { saveTime(timeDraft, event: event) }
                        else { dismiss() }
                    }
                    .disabled(savingTime || (timeDraft.map { $0.end <= $0.start } ?? false))
                }
            }
        }
        .disabled(duplication.isSubmitting)
        // "Erledigt" for the linked task leaves the sheet open: the capsule with "Rückgängig" belongs inside it.
        .undoCapsuleHost(.sheet)
        // Unsaved changes of the page "Erinnerungen" would be lost or written without the question for a series.
        .interactiveDismissDisabled(duplication.isSubmitting || eventReminders?.hasChanges == true || timeDraft != nil)
        .formSheetPresentation()
    }

    /// Refresh the event while the sheet is open. The lunch form reads its day directly.
    private var current: DayEntry {
        switch entry {
        case .lunch:
            return entry
        case .event(let event, let taskID):
            let known = updatedEvent ?? event
            let fresh = model.days.lazy.flatMap { $0.events + $0.blocks }.first { $0.id == known.id }
            return .event(fresh ?? model.event(id: known.id) ?? known, taskID)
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
            if !isBlock, lockReason(event) == nil, model.writableCalendars.contains(where: { $0.id == event.calendarID }) {
                let selection = Binding(get: { timeDraft?.calendarID ?? event.calendarID }, set: { id in
                    var draft = timeDraft ?? EventDraft(event)
                    draft.calendarID = id
                    timeDraft = draft
                })
                Group {
                    // Keep the same wrapping control while Dynamic Type changes.
                    if let title = model.calendarTitle(selection.wrappedValue) {
                        Menu {
                            Picker("Kalender", selection: selection) {
                                ForEach(model.writableCalendars) { Text($0.title).tag($0.id) }
                            }
                        } label: {
                            AdaptiveValueRow {
                                HStack(spacing: 8) {
                                    Image(systemName: "chevron.up.chevron.down")
                                        .fixedSize()
                                        .accessibilityHidden(true)
                                    WrappingTextLabel(text: String(localized: "Kalender"), color: UIColor(Color.accentColor), compact: true)
                                }
                            } value: {
                                Text(verbatim: title)
                                    .lineLimit(nil)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityLabel("Kalender")
                        .accessibilityValue(Text(verbatim: title))
                    } else {
                        Picker("Kalender", selection: selection) {
                            ForEach(model.writableCalendars) { Text($0.title).tag($0.id) }
                        }
                    }
                }
                .disabled(savingTime)
                if let timeDraft, timeDraft.calendarID != event.calendarID {
                    Text("Alle mit Zugriff auf den Zielkalender können den Termin einschließlich Notizen sehen.")
                        .foregroundStyle(Color.secondaryText)
                }
            } else if let calendar = model.calendarTitle(event.calendarID) {
                eventAttribute("Kalender", value: calendar, locked: !event.isEditable)
            }
            if event.isRecurring {
                Label("Wiederholt sich", systemImage: "arrow.trianglehead.2.clockwise").foregroundStyle(.secondaryText)
            }
            if let location = EventLocation(event.location) {
                eventAttribute("Ort", value: location.text)
                Button("Ort kopieren", systemImage: "document.on.document") {
                    UIPasteboard.general.string = location.text
                }
                Button("In Apple Karten suchen", systemImage: "map") {
                    if let url = location.mapsSearchURL { openURL(url) }
                }
            }
            if let link = EventWebLink(event.url) {
                eventLinkRows(link)
            }
            TravelInfoRow(event: event, model: model)
            if let notes = event.notes, !notes.isEmpty, !CalendarBlockRules.isBlockNote(notes) {
                WrappingTextLabel(text: notes, style: .subheadline, color: UIColor(Color.secondaryText))
            }
        }

        if let onStudyFocus, let opened = entry.calendarEvent, StudyBlock.sameOccurrence(opened, event) {
            StudyBlockFocusSection(event: opened) { selection in
                onStudyFocus(selection)
                dismiss()
            }
            .disabled(timeDraft != nil || savingTime || savingReminders)
        }

        if !isBlock, MeetingPreparation(environment: environment, model: model).canPrepare(event) {
            Section {
                NavigationLink {
                    MeetingPreparationView(event: event, model: model)
                } label: {
                    FormActionLabel("Vorbereiten", systemImage: "list.bullet.clipboard")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier(AccessibilityID.Meeting.prepare)
                .disabled(timeDraft != nil || savingTime)
                NavigationLink {
                    MeetingFollowUpView(store: MeetingFollowUpStore(environment: environment, model: model, event: event))
                } label: {
                    FormActionLabel("Nachbereiten", systemImage: "checklist")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier(AccessibilityID.Meeting.followUp)
                .accessibilityHint("Hält Entscheidungen und Aufgaben fest. Die Einladung bleibt unverändert.")
                .disabled(timeDraft != nil || savingTime)
            }
        }

        Section {
            EventTimeFields(draft: Binding(get: { timeDraft ?? EventDraft(event) }, set: { timeDraft = $0 }),
                            calendar: model.calendar)
                .disabled(lockReason(event) != nil || savingTime)
            if let timeError { Text(timeError).foregroundStyle(Color.redText) }
            if let timeDraft {
                Button("Änderung verwerfen") { self.timeDraft = nil; timeError = nil }.disabled(savingTime)
                Button("Änderung sichern") { saveTime(timeDraft, event: event) }
                    .disabled(timeDraft.end <= timeDraft.start || savingTime)
            }
        } footer: {
            if let reason = lockReason(event) { Text(reason).foregroundStyle(.secondaryText) }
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
                Button("Erledigt") {
                    AppTelemetry.client.record(.tasksComplete)
                    Task { await model.taskList.complete(task.id); await model.reload() }
                }
                if model.linkOrigin(eventID: event.id) == .manual {
                    Button("Verknüpfung lösen", role: .destructive) {
                        unlinking.submit(change: { await model.unlink(eventID: event.id) })
                    }
                    .disabled(unlinking.isSubmitting)
                    .alert("Speichern fehlgeschlagen. Bitte erneut versuchen.", isPresented: $unlinking.failed) {
                        Button("OK") {}
                    }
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
            ShareLink(item: CalendarAttachment(draft: timeDraft ?? EventDraft(event)),
                      preview: SharePreview(Text(verbatim: event.title), icon: Image(systemName: "calendar"))) {
                Label("Termin teilen", systemImage: "square.and.arrow.up")
            }
            .disabled(timeDraft.map { $0.end <= $0.start } ?? false)
            if !isBlock {
                Button("Als Vorlage verwenden", systemImage: "doc.on.doc") { usingTemplate = true }
            }
            if let linked = model.linkedTask(eventID: event.id) {
                // A linked calendar event starts the timer for its task; a time block also sizes the session to the block.
                if isBlock { FocusStartButton(block: event) } else { FocusStartButton(task: linked) }
            }
            if isBlock && model.linkedTask(eventID: event.id) != nil { duplicateRow(event) }
            // Keep the failure visible even if the reload removed the task link and its button.
            if let message = duplication.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.redText)
            }
            if isBlock { Button("Auf anderen Tag …") { movingDay = true } }
            if event.isEditable && !event.isInvitation {
                Button("Bearbeiten …") { editing = true }
                    .disabled(savingReminders)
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
            let reminderSource = self.reminderSource(for: event)
            content
                .sheet(isPresented: $editing) {
                    EventEditSheet(model: model, existing: event) { updatedEvent = $0 }
                }
                .sheet(isPresented: $usingTemplate) {
                    let day = max(model.today, PlanDay(date: event.start, calendar: model.calendar))
                    NewEventSheet(model: model, day: day, template: event)
                }
                .sheet(isPresented: $movingDay) { BlockDaySheet(block: event, model: model) { dismiss() } }
                .navigationDestination(isPresented: $showingReminders) {
                    if let eventReminders { EventReminderPage(model: eventReminders, calendar: model.calendar) }
                }
                .task(id: reminderSource) {
                    if !Task.isCancelled, let reminderSource { loadEventReminders(from: reminderSource) }
                }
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
                .alert("Mittagspause als Standard übernehmen?", isPresented: hasLunchDefault,
                       presenting: pendingLunchDefault) { proposal in
                    Button("Als Standard übernehmen") { Task { await model.applyLunchDefault(proposal) } }
                    Button("Abbrechen", role: .cancel) {}
                } message: { proposal in
                    let date = DateText.numericDate(proposal.day, calendar: model.calendar)
                    let time = DayPanelText.lunchDefaultTime(proposal.range, calendar: model.calendar)
                    Text(verbatim: "\(date)\n\(time)")
                }
                .onChange(of: pendingLunchDefault.flatMap { model.lunchDefaultProposal(on: $0.day) }) { _, current in
                    if pendingLunchDefault != current { pendingLunchDefault = nil }
                }
                .onChange(of: model.anchor) { _, _ in pendingLunchDefault = nil }
        }
    }

    // MARK: Reminders of an event or block (KE1b)

    /// Whether the reminders of this event are those of a deadline: the notifications of Tagwerk for a deadline and the alarms of
    /// its calendar event, on the same page as for every other event.
    private func showsDeadlineReminders(_ event: CalendarEvent) -> Bool {
        environment.settings.deadlineCalendarNotifications && (model.isInDeadlineCalendar(event) || model.isMarkedDeadline(event))
    }

    /// Returning to the form or finishing a write can restart the task. Reuse the edit model for the same source.
    private func reminderSource(for event: CalendarEvent) -> EventReminderModel.Source? {
        guard !showingReminders, !savingReminders, eventReminders?.hasChanges != true else { return nil }
        return .init(event: event, isDeadline: showsDeadlineReminders(event))
    }

    private func loadEventReminders(from source: EventReminderModel.Source) {
        guard eventReminders?.needsReload(from: source) != false else { return }
        let event = source.event
        reminderError = nil
        let alarms = model.alarms(ofEvent: event.id)
        if source.isDeadline {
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
        Button {
            if case .event(let event, _) = current, let source = reminderSource(for: event) {
                loadEventReminders(from: source)
            }
            showingReminders = true
        } label: {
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
        .disabled(savingReminders)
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
        guard !savingReminders, let reminders = eventReminders else { return }
        AppTelemetry.client.record(.eventsRemind)
        savingReminders = true
        let notificationsChanged = reminders.notificationsChanged
        let addsNotifications = reminders.addsNotifications
        Task {
            defer { savingReminders = false }
            do {
                try await reminders.commit(span: span) { alarms, span in
                    guard case .event(let fresh, _) = current else { return }
                    var draft = EventDraft(fresh)
                    draft.alarms = alarms
                    updatedEvent = try await model.updateEventReportingErrors(fresh, with: draft, span: span)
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
        AppTelemetry.client.record(.eventsDeadline)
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

    private func saveTime(_ draft: EventDraft, event: CalendarEvent) {
        if event.isRecurring { pendingSeriesChange = .time(draft) }
        else { writeTime(draft, event: event, span: .thisEvent) }
    }

    private func writeTime(_ draft: EventDraft, event: CalendarEvent, span: EventSpan) {
        guard !savingTime, draft.end > draft.start else { return }
        AppTelemetry.client.record(.eventsTime)
        savingTime = true
        Task {
            defer { savingTime = false }
            do {
                var updated = EventDraft(event)
                updated.calendarID = draft.calendarID
                updated.start = draft.start
                updated.end = draft.end
                let result = try await model.updateEventReportingErrors(event, with: updated, span: span)
                timeDraft = nil
                if !model.calendar.isDate(event.start, inSameDayAs: result.start) { model.showDay(of: result) }
                dismiss()
            } catch {
                timeError = error.localizedDescription
            }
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
        case .time(let draft):
            writeTime(draft, event: event, span: series ? .futureEvents : .thisEvent)
        case .availability(let free):
            Task { await model.setFree([event], free: free, series: series) }
        }
    }

    private var hasSeriesChange: Binding<Bool> {
        Binding(get: { pendingSeriesChange != nil }, set: { if !$0 { pendingSeriesChange = nil } })
    }

    private func delete(_ event: CalendarEvent, _ span: EventSpan) {
        AppTelemetry.client.record(.eventsDelete)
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
    private func lunchContent(day: PlanDay, range: Range<Int>?) -> some View {
        let hasOwnLunch = model.hasOwnLunch(on: day)
        Section {
            Text("Mittagspause").font(.headline)
            Text(DateText.numericDate(day, calendar: model.calendar))
            Text(hasOwnLunch ? "Nur an diesem Tag geändert" : "Standard aus den Einstellungen")
                .foregroundStyle(.secondaryText)
        }
        if let range {
            Section {
                DatePicker("Beginn", selection: lunchStart(range, on: day), displayedComponents: .hourAndMinute)
                ValueStepper("Dauer", value: lunchDuration(range, on: day), in: 15...max(15, 24 * 60 - range.lowerBound), step: 15,
                             kind: .durationMinutes, unit: "min", appliesWhileTyping: false, display: CapacityText.duration)
            } footer: {
                Text("Änderungen gelten nur für diesen Tag.").foregroundStyle(.secondaryText)
            }
        } else {
            Text(DayPanelText.removeLunchTitle(day: day, today: model.today))
        }
        Section {
            if hasOwnLunch {
                if range != nil {
                    Button("Für alle Tage übernehmen") { pendingLunchDefault = model.lunchDefaultProposal(on: day) }
                }
                Button("Standard wiederherstellen") { Task { await model.resetLunch(on: day) } }
            }
            if range != nil {
                Button(DayPanelText.removeLunchTitle(day: day, today: model.today), role: .destructive) {
                    Task { await model.removeLunch(on: day) }
                    dismiss()
                }
            }
        }
    }

    private var hasLunchDefault: Binding<Bool> {
        Binding(get: { pendingLunchDefault != nil }, set: { if !$0 { pendingLunchDefault = nil } })
    }

    // MARK: Helpers

    /// The start of the lunch break as a time of day for the time picker; a change moves the break and keeps its length.
    private func lunchStart(_ range: Range<Int>, on day: PlanDay) -> Binding<Date> {
        let calendar = model.calendar
        return Binding(
            get: { day.date(wallMinutes: range.lowerBound, calendar: calendar) },
            set: { date in
                guard let current = model.lunch(on: day) else { return }
                let parts = calendar.dateComponents([.hour, .minute], from: date)
                let start = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                model.storeLunch(startMinutes: start, minutes: current.count, on: day)
                Task { await model.reload() }
            }
        )
    }

    /// The length of the lunch break; a change keeps its start.
    private func lunchDuration(_ range: Range<Int>, on day: PlanDay) -> Binding<Int> {
        Binding(
            get: { range.count },
            set: { minutes in
                guard let current = model.lunch(on: day) else { return }
                model.storeLunch(startMinutes: current.lowerBound, minutes: minutes, on: day)
                Task { await model.reload() }
            }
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
                WrappingTextLabel(text: value, color: UIColor(Color.secondaryText))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func withConfirmedLink(_ link: EventWebLink, perform: (URL) -> Void) {
        guard let opened = entry.calendarEvent, let url = model.confirmedEventLink(link, for: opened) else {
            copiedEventLink = nil
            showingStaleEventLink = true
            return
        }
        perform(url)
    }

    @ViewBuilder
    private func eventLinkRows(_ link: EventWebLink) -> some View {
        Button {
            withConfirmedLink(link) { openURL($0) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Link öffnen")
                    .fixedSize(horizontal: false, vertical: true)
                WrappingTextLabel(text: link.host, style: .subheadline, color: UIColor(Color.secondaryText))
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Link öffnen")
        .accessibilityValue(Text(verbatim: link.host))
        .accessibilityIdentifier(AccessibilityID.EventLink.open)

        Button {
            withConfirmedLink(link) { url in
                UIPasteboard.general.url = url
                copiedEventLink = url
                AccessibilityNotification.Announcement(String(localized: "Link kopiert")).post()
            }
        } label: {
            FormActionLabel("Link kopieren", systemImage: "doc.on.doc")
        }
        .accessibilityValue(Text(verbatim: link.host))
        .accessibilityIdentifier(AccessibilityID.EventLink.copy)

        if copiedEventLink == link.url {
            Text("Link kopiert").font(.footnote).foregroundStyle(.secondaryText)
        }
    }

    /// Free slots count elapsed minutes from the original block's local midnight.
    static func duplicateStartText(blockStart: Date, target: Range<Int>, calendar: Calendar, locale: Locale = .current) -> String {
        let day = PlanDay(date: blockStart, calendar: calendar)
        return DateText.time(elapsedMinutes: target.lowerBound, on: day, calendar: calendar, locale: locale)
    }

    /// "Duplizieren" with its target (mockup DU1); disabled with a reason when the day has no free stretch.
    @ViewBuilder
    private func duplicateRow(_ event: CalendarEvent) -> some View {
        if let target = model.duplicateTarget(for: event) {
            let start = Self.duplicateStartText(blockStart: event.start, target: target, calendar: model.calendar)
            Button {
                duplication.submit(event, target: target, model: model) { dismiss() }
            } label: {
                LabeledContent("Duplizieren") {
                    Text(verbatim: "\(start) · \(CapacityText.duration(target.count))")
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

/// Claim the tap before starting the write. Only a confirmed change may close the picker.
@MainActor @Observable
final class EventLinkSubmission {
    private(set) var isSubmitting = false
    var failed = false

    @discardableResult
    func submit(change: @escaping @MainActor () async -> Bool,
                onSuccess: @escaping @MainActor () -> Void = {}) -> Task<Void, Never>? {
        guard !isSubmitting else { return nil }
        isSubmitting = true
        failed = false
        return Task {
            let saved = await change()
            isSubmitting = false
            if saved { onSuccess() }
            else { failed = true }
        }
    }
}

/// Picks a task to link an event to.
struct TaskLinkPicker: View {
    let model: PlanningModel
    let eventID: String
    let onDone: @MainActor () -> Void
    @State private var search = ""
    @State private var linking = EventLinkSubmission()

    var body: some View {
        let query = TaskLinkSearch(search)
        let items = query.results(in: model.taskList.items, calendar: model.calendar)
        List(items) { task in
            Button {
                linking.submit(change: { await model.link(eventID: eventID, to: task.id) }, onSuccess: onDone)
            } label: {
                TaskChoiceLabel(task: task, symbol: "link", titleOverride: BlockPlanner.blockTitle(for: task))
            }
            .foregroundStyle(.primary)
            .disabled(linking.isSubmitting)
        }
        .alert("Speichern fehlgeschlagen. Bitte erneut versuchen.", isPresented: $linking.failed) {
            Button("OK") {}
        }
        .overlay {
            if items.isEmpty {
                if query.isEmpty { ContentUnavailableView("Keine offenen Aufgaben", systemImage: "checkmark.circle") }
                else { ContentUnavailableView.search(text: search) }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .adaptiveListSearch(text: $search, prompt: Text("Titel, Liste, #42 oder ABC-7"))
        .navigationTitle("Aufgabe wählen")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }
}

/// Include the source when several lists or projects have identically named tasks.
struct TaskChoiceLabel: View {
    let task: TaskItem
    let symbol: String
    var titleOverride: String? = nil

    var body: some View {
        let path = TaskLinkSearch.pathComponents(for: task).joined(separator: " · ")
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(titleOverride ?? task.title)
                if !path.isEmpty { Text(path).font(.caption).foregroundStyle(.secondaryText) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.callout).foregroundStyle(.tint).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(titleOverride ?? task.title)
        .accessibilityValue(path)
    }
}
