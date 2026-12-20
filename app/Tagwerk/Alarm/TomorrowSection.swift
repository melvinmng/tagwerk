import SwiftUI
import TagwerkCore

struct TomorrowSection: View {
    @Environment(AppEnvironment.self) private var environment
    let day: PlanDay
    @State private var plan: DayPlan?
    var body: some View {
        let calendar = environment.planning.calendar
        let date = day.startDate(in: calendar)
        Section("Morgen") {
            if let plan {
                let events = (plan.events + plan.blocks).sorted { $0.start < $1.start }
                let recurring = plan.recurring.filter { !$0.isDone }
                let tasks = environment.routines.tasks(of: day)
                if events.isEmpty && tasks.isEmpty && recurring.isEmpty { Text("Keine Termine oder Aufgaben") }
                ForEach(events.indices, id: \.self) { i in
                    let event = events[i]
                    LabeledContent(event.title) {
                        if !event.isAllDay { Text(event.start, style: .time) }
                        else { Text("Ganztägig") }
                    }
                }
                ForEach(recurring) { task in
                    Label(task.title, systemImage: "repeat")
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
        .task(id: day) { plan = await environment.planning.dayPlans(in: day...day, withDeadlines: false).first }
        TomorrowAlarm(day: date)
    }
}
