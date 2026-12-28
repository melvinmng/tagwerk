import SwiftUI
import TagwerkCore

struct TomorrowSection: View {
    @Environment(AppEnvironment.self) private var environment
    let day: PlanDay
    @State private var plan: DayPlan?
    @State private var loading = true
    var body: some View {
        let calendar = environment.planning.calendar
        let date = day.startDate(in: calendar)
        // Keep the alarm reachable even before a long list of appointments and deadlines.
        if environment.modules.isEnabled(.alarm) { TomorrowAlarm(day: date) }
        Section {
            if let plan {
                let events = (plan.events + plan.blocks).sorted { $0.start < $1.start }
                let recurring = plan.recurring.filter { !$0.isDone }
                let tasks = environment.routines.tasks(of: day)
                if events.isEmpty && tasks.isEmpty && recurring.isEmpty {
                    WrappingTextLabel(text: String(localized: "Keine Termine oder Aufgaben"), color: UIColor(Color.secondaryText))
                }
                ForEach(events.indices, id: \.self) { i in
                    let event = events[i]
                    let time = event.isAllDay ? String(localized: "Ganztägig") : DateText.time(event.start, calendar: calendar)
                    row(event.title, icon: "calendar", detail: time)
                }
                ForEach(recurring) { task in
                    row(task.title, icon: "repeat")
                }
                ForEach(tasks, id: \.id) { task in
                    let dueText = task.due.map { due in
                        var format = Date.FormatStyle(date: .abbreviated, time: due.hour == nil ? .omitted : .shortened)
                        format.timeZone = calendar.timeZone
                        return due.startDate(in: calendar).formatted(format)
                    }
                    row(task.title, icon: "checklist", detail: dueText)
                }
            } else if loading {
                ProgressView()
            } else {
                Label("Vorschau nicht verfügbar", systemImage: "calendar.badge.exclamationmark")
                Button("Erneut versuchen") { Task { await load() } }.buttonStyle(.borderless)
            }
        } header: {
            Text("Morgen").accessibilityIdentifier("routine.tomorrow").foregroundStyle(.secondaryText)
        }
        .task(id: day) { await load() }
    }

    private func row(_ title: String, icon: String, detail: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondaryText)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 26)
                .accessibilityHidden(true)
            AdaptiveValueRow {
                WrappingTextLabel(text: title)
            } value: {
                if let detail {
                    Text(detail).font(.subheadline.weight(.medium)).monospacedDigit()
                        .foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        loading = true
        plan = nil
        let result = await environment.planning.dayPlans(in: day...day, withDeadlines: false).first
        guard !Task.isCancelled else { return }
        plan = result
        loading = false
    }
}
