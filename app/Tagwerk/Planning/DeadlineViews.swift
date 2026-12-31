import SwiftUI
import TagwerkCore

/// What deadline rows can open (deadline card, week, month; plan deadline-marking DL2).
struct DeadlineActions {
    var openEvent: (CalendarEvent) -> Void
    var openTask: (TaskID) -> Void
    var showDay: (PlanDay) -> Void
    /// Opens the preparation of a deadline ("Termin zuordnen …", DV1).
    var prepare: (ImportantDeadline) -> Void
}

/// Tap opens the deadline (event sheet or task), holding offers "Öffnen / Zum Tag springen / Termin zuordnen … /
/// Markierung entfernen". Removing a mark with preparation links asks once.
struct DeadlineInteractions: ViewModifier {
    @Environment(AppEnvironment.self) private var environment
    let deadline: ImportantDeadline
    let model: PlanningModel
    let actions: DeadlineActions
    @State private var confirmingUnmark: CalendarEvent?

    func body(content: Content) -> some View {
        Button(action: open) { content.contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Öffnen", systemImage: "chevron.right", action: open)
                Button("Zum Tag springen", systemImage: "arrow.right") { actions.showDay(deadline.day) }
                Button("Termin zuordnen …", systemImage: "link") { actions.prepare(deadline) }
                if deadline.kind == .markedEvent {
                    Button("Markierung entfernen", systemImage: "flag.slash", role: .destructive, action: unmark)
                }
            }
            .unmarkConfirmation(event: $confirmingUnmark, model: model, undo: environment.undo)
    }

    private func open() {
        if let id = deadline.eventID, let event = model.event(id: id) {
            actions.openEvent(event)
        } else if let task = deadline.taskID {
            actions.openTask(task)
        } else {
            actions.prepare(deadline)
        }
    }

    private func unmark() {
        guard let id = deadline.eventID, let event = model.event(id: id) else { return }
        if model.needsUnmarkConfirmation(event) {
            confirmingUnmark = event
        } else {
            Task { await model.unmarkDeadline(event, undo: environment.undo) }
        }
    }
}

extension View {
    func deadlineInteractions(_ deadline: ImportantDeadline, model: PlanningModel, actions: DeadlineActions) -> some View {
        modifier(DeadlineInteractions(deadline: deadline, model: model, actions: actions))
    }

    /// "Markierung entfernen?" naming a whole series and the number of preparation links that are dissolved.
    func unmarkConfirmation(event: Binding<CalendarEvent?>, model: PlanningModel, undo: UndoCenter,
                            onDone: @escaping () -> Void = {}) -> some View {
        let title = event.wrappedValue.map { model.isSeriesMark($0) } == true
            ? String(localized: "Markierung für alle Termine der Serie entfernen?") : String(localized: "Markierung entfernen?")
        return confirmationDialog(title, isPresented: Binding(get: { event.wrappedValue != nil },
                                                              set: { if !$0 { event.wrappedValue = nil } }),
                                  titleVisibility: .visible, presenting: event.wrappedValue) { target in
            Button("Markierung entfernen", role: .destructive) {
                Task { await model.unmarkDeadline(target, undo: undo); onDone() }
            }
        } message: { target in
            let count = model.preparationLinkCount(forDeadlineEvent: target)
            if count > 0 {
                Text("\(count) zugeordnete Termine werden gelöst. Im Kalender ändert sich nichts.")
            } else {
                Text("Im Kalender ändert sich nichts.")
            }
        }
    }
}

/// Keep the entire first line available for the title. Dates and calendar names can wrap independently.
struct DeadlineRowLabel: View {
    let deadline: ImportantDeadline
    let model: PlanningModel
    var showsPreparation = true
    @Environment(\.dayPageExtras) private var pageExtras

    var body: some View {
        let text = DeadlineText(calendar: model.calendar)
        let calendarName = deadline.calendarID.flatMap(model.calendarTitle)
        let preparation = showsPreparation ? (pageExtras?.preparation ?? model.preparation)[deadline.preparationKey] : nil
        VStack(alignment: .leading, spacing: 4) {
            WrappingTextLabel(text: deadline.title, style: .subheadline, bold: true)
            WrappingRowLayout(spacing: 8) {
                Text(text.relative(deadline.day, today: model.today))
                    .fontWeight(.semibold)
                    .foregroundStyle(deadline.day <= model.today ? Color.redText : Color.primary)
                Text(text.detail(deadline, calendarName: calendarName)).foregroundStyle(.secondaryText)
                if let badge = text.badge(deadline) { DeadlineBadge(text: badge) }
            }
            .font(.caption)
            if let line = text.preparation(preparation) {
                Label(line, systemImage: "link").font(.caption).foregroundStyle(.secondaryText)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.accessibilityLabel(deadline, calendarName: calendarName, today: model.today,
                                                    preparation: preparation))
    }
}

/// The text mark "markiert" (text, not only colour).
struct DeadlineBadge: View {
    let text: String

    var body: some View {
        Text(text).font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .foregroundStyle(.redText)
            .overlay(Capsule().strokeBorder(Color.red.opacity(0.6), lineWidth: 1))
    }
}

/// A mark whose event is gone or moved: "übernehmen" for a candidate, "Termin zuordnen …" to pick another event,
/// "Entfernen" to drop the mark (never done silently).
struct OrphanedMarkRow: View {
    @Environment(AppEnvironment.self) private var environment
    let orphan: OrphanedMark
    let model: PlanningModel
    @State private var reassigning = false

    var body: some View {
        let text = DeadlineText(calendar: model.calendar)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.orangeText)
                    .accessibilityHidden(true)
                WrappingTextLabel(text: orphan.title, style: .subheadline, bold: true)
            }
            WrappingTextLabel(text: text.orphan(orphan, calendarName: model.calendarTitle(orphan.calendarID)),
                              style: .footnote, color: UIColor(Color.secondaryText))
            ActionGridLayout {
                Button {
                    if orphan.candidate != nil {
                        Task { await model.adoptCandidate(orphan) }
                    } else {
                        reassigning = true
                    }
                } label: {
                    let action = orphan.candidate.map { text.adopt($0) } ?? String(localized: "Termin zuordnen …")
                    WrappingTextLabel(text: action, style: .subheadline, compact: true, bold: true, alignment: .center)
                        .accessibilityLabel(action)
                }
                .buttonStyle(PlanningChoiceStyle())
                .accessibilityIdentifier("deadline.reassign")
                Button(role: .destructive) {
                    Task { await model.removeOrphanedMark(orphan, undo: environment.undo) }
                } label: {
                    WrappingTextLabel(text: String(localized: "Markierung entfernen"), style: .subheadline,
                                      color: UIColor(Color.redText), compact: true, bold: true, alignment: .center)
                }
                .buttonStyle(PlanningChoiceStyle())
                .accessibilityLabel("Markierung entfernen")
                .accessibilityIdentifier("deadline.removeMark")
            }
            .padding(.top, 4)
        }
        .sheet(isPresented: $reassigning) { MarkReassignSheet(orphan: orphan, model: model).modifier(UITestAppearance()) }
    }
}

/// Picks the event that carries a mark from now on (the old one is no longer in the calendar).
private struct MarkReassignSheet: View {
    let orphan: OrphanedMark
    let model: PlanningModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
            let items = filterEventChoices(model.reassignCandidates(for: orphan), query: query, model: model)
            List {
                Section {
                    WrappingTextLabel(text: orphan.title, style: .headline, identifier: "deadline.original")
                } header: {
                    Text("Bisherige Deadline").foregroundStyle(.secondaryText)
                }
                Section {
                    if items.isEmpty {
                        if query.isEmpty { ContentUnavailableView("Keine passenden Termine", systemImage: "calendar") }
                        else { ContentUnavailableView.search(text: query) }
                    }
                    ForEach(items) { event in
                        Button {
                            Task { await model.reassignMark(orphan, to: event) }
                            dismiss()
                        } label: { EventPickRow(event: event, model: model) }
                            .foregroundStyle(.primary)
                            .accessibilityIdentifier("eventPicker.result")
                    }
                } header: {
                    Text("Neuer Termin").foregroundStyle(.secondaryText)
                }
            }
            .opaqueNavigationBar()
            .scrollDismissesKeyboard(.interactively)
            .adaptiveListSearch(text: $search, prompt: Text("Titel oder Kalendername"))
            .navigationTitle("Termin wählen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } } }
        }
    }
}

/// The keyword card (DL3): an upcoming event whose title looks like an exam or a submission, detected locally.
struct DeadlineSuggestionCard: View {
    let model: PlanningModel
    @State private var askingSeries = false
    @Environment(\.dayPageExtras) private var pageExtras

    var body: some View {
        if let event = (pageExtras?.deadlineSuggestions ?? model.deadlineSuggestions).first {
            let text = DeadlineText(calendar: model.calendar)
            VStack(alignment: .leading, spacing: 8) {
                Label("Sieht nach einer Prüfung aus", systemImage: "flag")
                    .font(.caption.weight(.bold)).foregroundStyle(.redText)
                VStack(alignment: .leading, spacing: 1) {
                    Text(event.title).font(.subheadline.weight(.semibold))
                    Text(text.moment(event.start, isAllDay: event.isAllDay)
                         + (model.calendarTitle(event.calendarID).map { " · " + $0 } ?? ""))
                        .font(.caption).foregroundStyle(.secondaryText)
                }
                HStack(spacing: 8) {
                    Button("Als Deadline markieren") {
                        if event.isRecurring { askingSeries = true } else { Task { await model.markDeadline(event, series: false) } }
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                    Button("Nein") { Task { await model.dismissDeadlineSuggestion(event) } }
                        .buttonStyle(.bordered)
                }
                .font(.caption)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.red.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .seriesMarkQuestion(isPresented: $askingSeries, event: event, model: model)
        }
    }
}

extension View {
    /// "Nur diesen Termin / Alle Termine der Serie" before marking a recurring event (decision 3).
    func seriesMarkQuestion(isPresented: Binding<Bool>, event: CalendarEvent?, model: PlanningModel) -> some View {
        confirmationDialog("Dieser Termin wiederholt sich", isPresented: isPresented, titleVisibility: .visible,
                           presenting: event) { event in
            Button("Nur diesen Termin") { Task { await model.markDeadline(event, series: false) } }
            Button("Alle Termine der Serie") { Task { await model.markDeadline(event, series: true) } }
        }
    }
}

/// Filters the picker's eligible events, keeping their original order.
@MainActor
private func filterEventChoices(_ events: [CalendarEvent], query: String, model: PlanningModel) -> [CalendarEvent] {
    guard !query.isEmpty, !events.isEmpty else { return events }
    let matchingCalendarIDs = Set(model.calendarStore.eventCalendars()
        .filter { $0.title.localizedStandardContains(query) }
        .map(\.id))
    return events.filter { $0.title.localizedStandardContains(query) || matchingCalendarIDs.contains($0.calendarID) }
}

/// A calendar event in a picker: title, series sign, time and calendar.
struct EventPickRow: View {
    let event: CalendarEvent
    let model: PlanningModel
    var isLinked = false

    var body: some View {
        let text = DeadlineText(calendar: model.calendar)
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                WrappingTextLabel(text: event.title + (event.isRecurring ? " ↻" : ""))
                WrappingTextLabel(text: timeText(text) + (model.calendarTitle(event.calendarID).map { " · " + $0 } ?? ""),
                                  style: .caption1, color: UIColor(Color.secondaryText))
            }
            if isLinked { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func timeText(_ text: DeadlineText) -> String {
        guard !event.isAllDay else { return text.moment(event.start, isAllDay: true) }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = model.calendar.timeZone
        return text.moment(event.start, isAllDay: false) + " – " + event.end.formatted(style)
    }
}

// MARK: Preparation (DV1)

/// The linked events of a deadline, their total duration and actions to link or unlink them.
/// A tap on a row jumps to the event's day (`onSelect`).
struct PreparationSection: View {
    @Environment(AppEnvironment.self) private var environment
    let deadline: ImportantDeadline
    let model: PlanningModel
    let onSelect: (CalendarEvent) -> Void

    var body: some View {
        let events = model.preparationEvents(for: deadline)
        let summary = preparationSummary(events, now: model.now(), deadline: model.deadlineMoment(deadline))
        Section {
            ForEach(events) { event in
                Button { onSelect(event) } label: {
                    EventPickRow(event: event, model: model)
                        .opacity(event.end <= model.now() ? 0.5 : 1)
                }
                .foregroundStyle(.primary)
                .swipeActions {
                    Button("Lösen", role: .destructive) { Task { await model.unlinkPreparation(event, from: deadline, undo: environment.undo) } }
                }
                .contextMenu {
                    Button("Zuordnung lösen", systemImage: "link.badge.minus", role: .destructive) {
                        Task { await model.unlinkPreparation(event, from: deadline, undo: environment.undo) }
                    }
                }
            }
            NavigationLink {
                EventLinkPicker(deadline: deadline, model: model)
            } label: {
                FormActionLabel("Termin zuordnen", systemImage: "link.badge.plus")
            }
        } header: {
            Text(DeadlineText(calendar: model.calendar).preparation(summary) ?? String(localized: "Zugeordnete Termine"))
                .foregroundStyle(.secondaryText)
        } footer: {
            Text("Die Termine bleiben in ihren Kalendern und zählen wie bisher als belegte Zeit.")
                .foregroundStyle(.secondaryText)
        }
    }
}

/// The same deadline details are reachable from its card and from any linked preparation.
struct DeadlinePreparationForm: View {
    let deadline: ImportantDeadline
    let model: PlanningModel
    let onSelect: (CalendarEvent) -> Void

    var body: some View {
        Form {
            Section {
                DeadlineRowLabel(deadline: deadline, model: model, showsPreparation: false)
            }
            PreparationSection(deadline: deadline, model: model, onSelect: onSelect)
        }
        .navigationTitle("Vorbereitung")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
    }
}

/// The preparation of any deadline (P1 task, epic or event; decision 7) as its own sheet.
struct PreparationSheet: View {
    let deadline: ImportantDeadline
    let model: PlanningModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DeadlinePreparationForm(deadline: deadline, model: model) { event in
                model.showDay(of: event)
                dismiss()
            }
            .undoCapsuleHost(.sheet)
            .toolbar { ToolbarItem(placement: .confirmationAction) { SheetToolbarButton(.done) { dismiss() } } }
        }
        .formSheetPresentation()
    }
}

/// Events between now and the deadline to link as preparation, with search; a series asks
/// "Nur diesen Termin / Alle bis zur Deadline".
struct EventLinkPicker: View {
    @Environment(AppEnvironment.self) private var environment
    let deadline: ImportantDeadline
    let model: PlanningModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var askingSeries: CalendarEvent?
    @State private var linkedIDs: Set<String> = []
    @State private var candidates: [CalendarEvent] = []

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = filterEventChoices(candidates, query: query, model: model)
        List {
            Section {
                ForEach(items) { event in
                    Button { pick(event, linked: linkedIDs.contains(event.id)) } label: {
                        EventPickRow(event: event, model: model, isLinked: linkedIDs.contains(event.id))
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("eventPicker.result")
                }
                if items.isEmpty && query.isEmpty {
                    Text("Keine Termine bis zur Deadline").foregroundStyle(.secondaryText)
                }
            } header: {
                WrappingTextLabel(text: rangeTitle, style: .subheadline, color: UIColor(Color.secondaryText), bold: true)
            }
        }
        .overlay {
            if items.isEmpty && !query.isEmpty { ContentUnavailableView.search(text: query) }
        }
        .scrollDismissesKeyboard(.interactively)
        .adaptiveListSearch(text: $search, prompt: Text("Titel oder Kalendername"))
        .navigationTitle("Termin wählen")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .task(id: model.days) { refreshChoices() }
        .confirmationDialog(askingSeries.map { String(localized: "„\($0.title)“ wiederholt sich") } ?? "",
                            isPresented: Binding(get: { askingSeries != nil }, set: { if !$0 { askingSeries = nil } }),
                            titleVisibility: .visible, presenting: askingSeries) { event in
            Button("Nur diesen Termin") { link(event, series: false) }
            Button("Alle bis zur Deadline") { link(event, series: true) }
        }
    }

    private func refreshChoices() {
        linkedIDs = Set(model.preparationEvents(for: deadline).map(\.id))
        candidates = model.preparationCandidates(for: deadline)
    }

    private var rangeTitle: String {
        let text = DeadlineText(calendar: model.calendar)
        let from = text.moment(model.now(), isAllDay: true)
        let to = text.moment(deadline.day.startDate(in: model.calendar), isAllDay: true)
        return String(localized: "Bis zur Deadline · \(from) – \(to)")
    }

    private func pick(_ event: CalendarEvent, linked: Bool) {
        if linked {
            Task {
                await model.unlinkPreparation(event, from: deadline, undo: environment.undo) { refreshChoices() }
                refreshChoices()
            }
        } else if event.isRecurring {
            askingSeries = event
        } else {
            link(event, series: false)
        }
    }

    private func link(_ event: CalendarEvent, series: Bool) {
        Task {
            await model.linkPreparation(event, to: deadline, series: series)
            refreshChoices()
            dismiss()
        }
    }
}

/// Deadlines after an event, to link the event as their preparation ("Zu Deadline zuordnen …").
struct DeadlinePicker: View {
    let event: CalendarEvent
    let model: PlanningModel
    let onDone: () -> Void
    @State private var search = ""
    @State private var askingSeries: ImportantDeadline?
    @State private var deadlines: [ImportantDeadline] = []

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = matchingDeadlines(query)
        List {
            ForEach(items) { deadline in
                Button { pick(deadline) } label: { DeadlineRowLabel(deadline: deadline, model: model) }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("deadlinePicker.result")
            }
            if deadlines.isEmpty {
                Text("Keine Deadline nach diesem Termin").foregroundStyle(.secondaryText)
            } else if items.isEmpty {
                Text("Keine Treffer für „\(query)“.").foregroundStyle(.secondaryText)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .adaptiveListSearch(text: $search, prompt: Text("Deadline suchen"))
        .navigationTitle("Deadline wählen")
        .navigationBarTitleDisplayMode(.inline)
        .opaqueNavigationBar()
        .task(id: model.days) { deadlines = model.linkableDeadlines(for: event) }
        .confirmationDialog(String(localized: "„\(event.title)“ wiederholt sich"),
                            isPresented: Binding(get: { askingSeries != nil }, set: { if !$0 { askingSeries = nil } }),
                            titleVisibility: .visible, presenting: askingSeries) { deadline in
            Button("Nur diesen Termin") { link(to: deadline, series: false) }
            Button("Alle bis zur Deadline") { link(to: deadline, series: true) }
        }
    }

    private func matchingDeadlines(_ query: String) -> [ImportantDeadline] {
        guard !query.isEmpty else { return deadlines }
        let matchingCalendarIDs = Set(deadlines.compactMap(\.calendarID)).filter { id in
            model.calendarTitle(id)?.localizedCaseInsensitiveContains(query) == true
        }
        return deadlines.filter { deadline in
            deadline.title.localizedCaseInsensitiveContains(query)
                || deadline.calendarID.map { matchingCalendarIDs.contains($0) } == true
        }
    }

    private func pick(_ deadline: ImportantDeadline) {
        if event.isRecurring { askingSeries = deadline } else { link(to: deadline, series: false) }
    }

    private func link(to deadline: ImportantDeadline, series: Bool) {
        Task {
            await model.linkPreparation(event, to: deadline, series: series)
            onDone()
        }
    }
}

/// "Zu Deadline zuordnen …" from a menu: the deadline picker as its own sheet.
struct DeadlinePickerSheet: View {
    let event: CalendarEvent
    let model: PlanningModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            DeadlinePicker(event: event, model: model) { dismiss() }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { SheetToolbarButton(.cancel) { dismiss() } } }
        }
    }
}

/// The menu of a calendar event in list mode and in the all-day row (DL2): "Öffnen", "Als Deadline markieren" or
/// "Markierung entfernen", "Zu Deadline zuordnen …", "Auf Frei setzen". Not in the hour grid, where holding moves.
struct EventDeadlineMenu: View {
    @Environment(AppEnvironment.self) private var environment
    let event: CalendarEvent
    let model: PlanningModel
    let onOpen: () -> Void
    let onMarkSeries: () -> Void
    let onLinkToDeadline: () -> Void
    let onConfirmUnmark: () -> Void

    var body: some View {
        Button("Öffnen", systemImage: "chevron.right", action: onOpen)
        if !model.isInDeadlineCalendar(event) {
            if model.isMarkedDeadline(event) {
                Button("Markierung entfernen", systemImage: "flag.slash", role: .destructive) {
                    if model.needsUnmarkConfirmation(event) {
                        onConfirmUnmark()
                    } else {
                        Task { await model.unmarkDeadline(event, undo: environment.undo) }
                    }
                }
            } else {
                Button("Als Deadline markieren", systemImage: "flag") {
                    if event.isRecurring { onMarkSeries() } else { Task { await model.markDeadline(event, series: false) } }
                }
            }
        }
        if !model.isDeadlineEvent(event) {
            Button("Zu Deadline zuordnen …", systemImage: "link", action: onLinkToDeadline)
        }
        if !event.isAllDay {
            Button(event.isBusy ? "Auf Frei setzen" : "Auf Belegt setzen", systemImage: event.isBusy ? "circle.dashed" : "circle.fill") {
                Task { await model.setFree([event], free: event.isBusy, series: false) }
            }
        }
    }
}
