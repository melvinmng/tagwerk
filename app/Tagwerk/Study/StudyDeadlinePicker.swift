import RemindersKit
import SwiftUI
import TagwerkCore

/// The picker reads only the displayed month. Re-read the same occurrence before committing.
@MainActor
struct StudyDeadlines {
    let planning: PlanningModel

    func month(containing day: Date) -> [CalendarEvent] {
        let store = planning.calendarStore
        guard store.calendarAccessState == .fullAccess,
              let month = planning.calendar.dateInterval(of: .month, for: day) else { return [] }
        let marks = planning.deadlineMarks.marks()
        let deadlineCalendars = Set(planning.settings.deadlineCalendarIDs ?? [])
        let calendars = deadlineCalendars.union(marks.map(\.calendarID))
        guard !calendars.isEmpty else { return [] }
        let events = store.events(in: month, calendarIDs: calendars)
        let marked = planning.deadlineMarks.markedIDs(in: events)
        return Self.candidates(events, month: month, calendars: calendars) { event in
            deadlineCalendars.contains(event.calendarID) || marked.contains(event.id)
        }
    }

    func contains(_ event: CalendarEvent) -> Bool {
        month(containing: event.start).contains {
            $0.id == event.id && $0.externalID == event.externalID && $0.calendarID == event.calendarID
                && $0.start == event.start && $0.version == event.version && $0.title == event.title
        }
    }

    static func candidates(_ events: [CalendarEvent], month: DateInterval, calendars: Set<String>,
                           isDeadline: (CalendarEvent) -> Bool) -> [CalendarEvent] {
        let grouped = Dictionary(grouping: events, by: \.id)
        return events.filter { event in
            !event.isCancelled && event.start >= month.start && event.start < month.end
                && calendars.contains(event.calendarID) && grouped[event.id]?.count == 1
                && isDeadline(event) && !ChatRegistry.containsCredential(event.title)
        }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}

struct StudyDeadlinePicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    let choose: (CalendarEvent) -> Void

    init(date: Date, choose: @escaping (CalendarEvent) -> Void) {
        _date = State(initialValue: date)
        self.choose = choose
    }

    var body: some View {
        List {
            if phase == .active, environment.planning.calendarStore.calendarAccessState == .fullAccess {
                Section {
                    VStack(alignment: .leading) {
                        Text("Monat auswählen").accessibilityHidden(true)
                        DatePicker("Monat auswählen", selection: $date, displayedComponents: .date)
                            .labelsHidden()
                            .accessibilityLabel("Monat auswählen")
                            .environment(\.calendar, environment.planning.calendar)
                    }
                } footer: {
                    Text("Wähle einen Tag im gewünschten Monat. Angezeigt werden Termine aus Fristenkalendern und als Frist markierte Termine.")
                }
                Section {
                    let events = StudyDeadlines(planning: environment.planning).month(containing: date)
                    if events.isEmpty { Text("Keine Fristtermine in diesem Monat.") }
                    ForEach(events) { event in
                        Button {
                            choose(event)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: event.title)
                                Text(verbatim: event.start.formatted(date: .abbreviated, time: event.isAllDay ? .omitted : .shortened))
                                    .foregroundStyle(.secondaryText)
                            }
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } header: {
                    Text(date, format: .dateTime.month(.wide).year())
                }
            } else {
                Text("Für Fristtermine ist voller Kalenderzugriff erforderlich.")
            }
        }
        .navigationTitle("Fristtermin auswählen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
