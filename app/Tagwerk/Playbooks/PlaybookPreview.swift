import RemindersKit
import SwiftUI
import TagwerkCore

struct PlaybookDatePicker: View {
    let title: LocalizedStringResource
    @Binding var day: PlanDay
    @Environment(\.calendar) private var calendar

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
            DatePicker(selection: Binding(get: { day.startDate(in: calendar) },
                                          set: { day = PlanDay(date: $0, calendar: calendar) }),
                       displayedComponents: .date) { Text(title) }
                .labelsHidden()
                .accessibilityLabel(Text(title))
        }
    }
}

struct PlaybookPreview: View {
    let template: PlaybookTemplate
    let planning: PlanningModel
    @State private var target: PlanDay
    @State private var event: CalendarEvent?
    @State private var choosingEvent = false
    @State private var excluded: Set<UUID> = []
    @State private var destinations: [UUID: PlaybookDestination] = [:]
    @State private var choosing: PlaybookPreviewStep?
    @State private var review: PlaybookReview?
    @State private var previous: [PlaybookRun]?
    @State private var saved: PlaybookRun?
    @State private var historyFailed = false

    init(template: PlaybookTemplate, planning: PlanningModel) {
        self.template = template
        self.planning = planning
        _target = State(initialValue: planning.today)
    }

    var body: some View {
        Form {
            Section {
                if let event {
                    PlaybookEventLabel(event: event)
                    Button("Datum manuell wählen") { self.event = nil }
                } else {
                    PlaybookDatePicker(title: "Zieltermin", day: $target)
                }
                Button("Kalendertermin wählen") { choosingEvent = true }
                    .accessibilityIdentifier("playbooks.events")
            } footer: {
                Text("Aufgaben werden erst nach deiner Bestätigung angelegt. Die Auswahl ändert die Vorlage nicht.")
            }
            if let rows = try? template.preview(target: target, calendar: planning.calendar) {
                selection(rows)
            } else {
                Text("Fristen konnten nicht berechnet werden. Wähle einen anderen Zieltermin.")
            }
        }
        .navigationTitle("Vorschau")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $choosingEvent) {
            PlaybookEventPicker(planning: planning, start: target) { chosen in
                event = chosen
                target = PlanDay(date: chosen.start, calendar: planning.calendar)
                choosingEvent = false
            }
        }
        .onChange(of: target, initial: true) { reload() }
        .sheet(item: $choosing) { row in
            PlaybookDestinationPicker(row: row, source: destinations[row.id]?.target.source ?? row.step.source) {
                destinations[row.id] = $0
            }
        }
        .sheet(item: $review, onDismiss: reload) { proposal in
            PlaybookRunSheet(review: proposal).formSheetPresentation(requiresFullHeight: true)
        }
        .sheet(item: $saved, onDismiss: reload) { run in PlaybookRunSheet(run: run) }
    }

    @ViewBuilder private func selection(_ rows: [PlaybookPreviewStep]) -> some View {
        if historyFailed {
            Text("Verlauf nicht lesbar. Prüfe die bisherigen Ausführungen vor einer neuen Bestätigung.")
            Button("Erneut versuchen", action: reload)
        }
        if let previous, !previous.isEmpty {
            Section {
                Text("Diese Vorlage wurde für diesen Zieltag bereits bestätigt. Prüfe die bisherigen Ausführungen auf Duplikate.")
                    .accessibilityIdentifier("playbooks.duplicate")
                ForEach(previous) { run in
                    PlaybookRunButton(run: run) { saved = run }
                }
            }
        }
        Section {
            ForEach(rows) { row in
                PlaybookPreviewRow(row: row, destination: destinations[row.id], included: Binding(
                    get: { !excluded.contains(row.id) },
                    set: { if $0 { excluded.remove(row.id) } else { excluded.insert(row.id) } }
                )) { choosing = row }
            }
        } header: {
            Text("Ausgewählt: \(rows.count - excluded.count) von \(rows.count)")
                .accessibilityIdentifier("playbooks.count")
        }
        Section {
            Button {
                guard let previous else { return }
                review = try? PlaybookReview(template: template, target: target, calendar: planning.calendar, excluded: excluded,
                                            destinations: destinations, previous: Set(previous.map(\.id)))
            } label: {
                FormActionLabel("Aufgaben prüfen", systemImage: "checklist")
            }
            .disabled(previous == nil || excluded.count == rows.count || rows.contains { row in
                guard !excluded.contains(row.id) else { return false }
                return (try? row.resolvedTask(destination: destinations[row.id], calendar: planning.calendar)) == nil
            })
            .accessibilityIdentifier("playbooks.review")
        }
    }

    private func reload() {
        previous = try? PlaybookHistory.device.previous(templateID: template.id, target: target)
        historyFailed = previous == nil
    }
}

private struct PlaybookPreviewRow: View {
    let row: PlaybookPreviewStep
    let destination: PlaybookDestination?
    @Binding var included: Bool
    let choose: () -> Void
    @Environment(\.calendar) private var calendar

    private var step: PlaybookStep {
        var step = row.step
        if let destination { step.source = destination.target.source }
        return step
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $included) {
                Text(verbatim: row.step.title).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHint(Text(row.due.startDate(in: calendar), style: .date))
            .accessibilityIdentifier("playbooks.include")
            VStack(alignment: .leading, spacing: 5) {
                Text(row.due.startDate(in: calendar), style: .date).font(.headline)
                if row.original != row.due {
                    Text("Vorgezogen vom \(Text(row.original.startDate(in: calendar), style: .date))")
                }
                Text(verbatim: step.summary).foregroundStyle(.secondaryText)
                ForEach(row.step.checklist.indices, id: \.self) { index in
                    Label(row.step.checklist[index], systemImage: "square")
                }
                if let note = row.step.note { Text(verbatim: note) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if included {
                let name = destination?.name ?? (step.source == .local ? PlaybookStep.sourceName(.local) : String(localized: "Wählen …"))
                Button(action: choose) {
                    FormChoiceLabel(title: String(localized: "Aufgabenziel"), value: name)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Aufgabenziel für \(step.title)")
                .accessibilityValue(name)
                .accessibilityIdentifier("playbooks.destination")
                if destination == nil && step.source != .local {
                    Text("Wähle ein konkretes Ziel oder entferne den Schritt aus der Auswahl.")
                } else if (try? row.resolvedTask(destination: destination, calendar: calendar)) == nil {
                    Text("Prüfe Titel, Frist, Priorität und Checkliste dieses Schritts.")
                }
            }
        }
    }
}

private struct PlaybookEventPicker: View {
    let planning: PlanningModel
    @State var start: PlanDay
    let choose: (CalendarEvent) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var options: PlaybookEventOptions?

    var body: some View {
        NavigationStack {
            List {
                if planning.calendarStore.calendarAccessState == .fullAccess {
                    PlaybookDatePicker(title: "30 Tage ab", day: $start)
                    if let options {
                        if options.events.isEmpty { Text("Keine Termine in diesem Zeitraum.") }
                        ForEach(options.events) { event in
                            Button { choose(event) } label: {
                                PlaybookEventLabel(event: event, deadline: options.deadlines.contains(event.id))
                            }
                            .accessibilityIdentifier("playbooks.event")
                        }
                    }
                } else {
                    Text("Ohne Kalenderzugriff kannst du den Zieltermin manuell wählen.")
                }
            }
            .navigationTitle("Kalender")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
            }
            .task(id: start) { load() }
        }
    }

    private func load() {
        guard planning.calendarStore.calendarAccessState == .fullAccess else { return }
        let calendar = planning.calendar
        let interval = DateInterval(start: start.startDate(in: calendar),
                                    end: start.adding(days: 30, calendar: calendar).startDate(in: calendar))
        let visible = planning.readableCalendarIDs()
        let ids = visible.map { $0.union(planning.deadlineMarks.marks().map(\.calendarID)) }
        let events = planning.calendarStore.events(in: interval, calendarIDs: ids)
        options = PlaybookEventOptions(events: events, visible: visible, deadlines: planning.deadlineEventIDs(among: events),
                                       interval: interval)
    }
}

private struct PlaybookEventLabel: View {
    let event: CalendarEvent
    var deadline = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if deadline { Text("Frist").font(.subheadline) }
            if event.title.isEmpty { Text("Ohne Titel") } else { Text(verbatim: event.title) }
            Text(event.start, style: .date)
            if !event.isAllDay { Text(event.start, style: .time) }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
