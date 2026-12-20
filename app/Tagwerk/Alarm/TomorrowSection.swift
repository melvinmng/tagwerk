import SwiftUI
import TagwerkCore

struct TomorrowSection: View {
    @Environment(AppEnvironment.self) private var environment
    let day: PlanDay
    @State private var events: [PlanInputEvent]?
    var body: some View {
        let calendar = environment.planning.calendar
        let date = day.startDate(in: calendar)
        Section("Morgen") {
            if let events {
                let tasks = environment.routines.tasks(of: day)
                if events.isEmpty && tasks.isEmpty { Text("Keine Termine oder Aufgaben") }
                ForEach(events.indices, id: \.self) { i in
                    let event = events[i]
                    LabeledContent(event.title) {
                        if let start = event.start { Text(DateText.time(minutes: start, calendar: calendar)) }
                        else { Text("Ganztägig") }
                    }
                }
                ForEach(tasks, id: \.id) { task in
                    LabeledContent(task.title) {
                        if let due = task.due {
                            Text(due.startDate(in: calendar).formatted(date: .abbreviated, time: due.hour == nil ? .omitted : .shortened))
                        } else { Image(systemName: "checklist") }
                    }
                }
            } else { ProgressView() }
        }
        .task(id: day) { events = await environment.planning.planInputs(in: day...day).first?.events ?? [] }
        TomorrowAlarm(day: date)
    }
}
