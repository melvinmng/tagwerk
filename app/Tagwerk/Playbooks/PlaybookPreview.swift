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
                Text("Die Vorschau erstellt keine Aufgaben. Die Auswahl gilt nur hier.")
            }
            if let rows = try? template.preview(target: target, calendar: planning.calendar) {
                PlaybookSelection(rows: rows)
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
    }
}

private struct PlaybookSelection: View {
    let rows: [PlaybookPreviewStep]
    @State private var excluded: Set<UUID> = []

    var body: some View {
        Section {
            ForEach(rows) { row in
                PlaybookPreviewRow(row: row, included: Binding(
                    get: { !excluded.contains(row.id) },
                    set: { if $0 { excluded.remove(row.id) } else { excluded.insert(row.id) } }
                ))
            }
        } header: {
            Text("Ausgewählt: \(rows.count - excluded.count) von \(rows.count)")
                .accessibilityIdentifier("playbooks.count")
        }
    }
}

private struct PlaybookPreviewRow: View {
    let row: PlaybookPreviewStep
    @Binding var included: Bool
    @Environment(\.calendar) private var calendar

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
                Text(verbatim: row.step.summary).foregroundStyle(.secondaryText)
                ForEach(row.step.checklist.indices, id: \.self) { index in
                    Label(row.step.checklist[index], systemImage: "square")
                }
                if let note = row.step.note { Text(verbatim: note) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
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
