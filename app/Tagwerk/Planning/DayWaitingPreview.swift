import SwiftUI
import TagwerkCore

extension SuggestionBatch {
    nonisolated static func alternativeLimit(freeMinutes: Int) -> Int {
        freeMinutes >= 4 * 60 ? Int.max : 2
    }

    /// Only point to validated placements already in this proposal. Never allocate a second time slot.
    func alternatives(on day: PlanDay, freeMinutes: Int, eligible: Set<String>) -> [PlanSuggestion] {
        let blocks = suggestions.filter {
            $0.day == day && $0.kind == .block && !$0.isMovement && !$0.isMovedByUser &&
            $0.dependsOn == nil && $0.startMinutes != nil && ($0.minutes ?? 0) > 0 && eligible.contains($0.taskKey)
        }.sorted { ($0.startMinutes ?? 0) < ($1.startMinutes ?? 0) }
        var seen = Set<String>()
        let distinct = blocks.filter { seen.insert($0.taskKey).inserted }
        return Array(distinct.prefix(Self.alternativeLimit(freeMinutes: freeMinutes)))
    }
}

struct DayWaitingPreview: View {
    @Environment(AppEnvironment.self) private var environment
    let batch: SuggestionBatch
    let plan: DayPlan

    private var list: TaskListModel { environment.taskList }
    private var calendar: Calendar { environment.planning.calendar }

    var body: some View {
        if let keys = batch.waitingKeys, !keys.isEmpty {
            let waiting = Set(keys)
            let items = list.items.filter { waiting.contains($0.id.key) && list.waitsForDayPlan($0) }
            if !items.isEmpty {
                Label("Warte auf", systemImage: "hourglass").foregroundStyle(.orangeText)
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: item.jiraKey.map { "\($0) · \(item.title)" } ?? item.title).bold()
                        if let due = item.due {
                            Text(deadline(due)).foregroundStyle(.orangeText)
                        }
                        if item.blockerLogins != nil {
                            Text(verbatim: WaitingText.openDependency(for: item.id.source))
                            ForEach(item.openBlockerReferences ?? [], id: \.self) { reference in
                                Text(verbatim: reference)
                            }
                        } else if item.hasBlockedProjectStatus {
                            Text("Projektstatus „Blockiert“ · keine offene Abhängigkeit bekannt")
                        }
                        if let mark = list.waitingMarks[item.id.key], !mark.isGitHubFollowUp {
                            Text("Manuell · \(WaitingText.waitingLabel(person: mark.personName))")
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                alternatives
            } else {
                Text("Wartestatus geändert. Bitte neu planen.").foregroundStyle(.secondaryText)
            }
        }
    }

    private func deadline(_ due: DueDate) -> String {
        let day = PlanDay(due)
        let date = day == environment.planning.today ? String(localized: "heute")
            : WaitingText.dayText(day, calendar: calendar)
        guard let hour = due.hour else { return String(localized: "Frist: \(date)") }
        let time = DateText.time(minutes: hour * 60 + (due.minute ?? 0), calendar: calendar)
        return String(localized: "Frist: \(date), \(time)")
    }

    @ViewBuilder private var alternatives: some View {
        let eligible = Set(list.activeItems.filter { !$0.isCompleted && !list.waitsForDayPlan($0) }.map { $0.id.key })
        let capacity = batch.origin == .rules ? environment.planning.localCapacity(plan) : plan.capacity
        let free = capacity.remainingMinutes ?? capacity.freeMinutes
        let choices = batch.alternatives(on: plan.day, freeMinutes: free, eligible: eligible)
        if batch.origin == .rules && environment.dayPlanner.isOutdated(batch) {
            Text("Alternativen bitte neu berechnen.").foregroundStyle(.secondaryText)
        } else if choices.isEmpty {
            Text("Keine passende Alternative im Vorschlag.").foregroundStyle(.secondaryText)
        } else {
            Text("Stattdessen im Vorschlag").bold()
            ForEach(choices) { choice in
                if let start = choice.startMinutes, let minutes = choice.minutes {
                    let from = DateText.time(minutes: start, calendar: calendar)
                    let to = DateText.time(minutes: start + minutes, calendar: calendar)
                    Text(verbatim: "\(from)–\(to) · \(choice.title)")
                }
            }
        }
    }
}
