import Foundation
import TagwerkCore

/// A field that changed at the source while the editor was open (conflict card, mockup 2A).
struct ConflictChange: Equatable, Identifiable {
    let field: String
    /// Value when the editor opened.
    let before: String
    /// Value now at the source.
    let after: String
    /// The user's own new value when they changed the same field (a real overlap), else `nil`.
    let mine: String?

    var id: String { field }

    static func changes(original: TaskItem, draft: TaskItem, current: TaskItem) -> [ConflictChange] {
        let fields: [(String, (TaskItem) -> String)] = [
            (String(localized: "Titel"), { $0.title }),
            (String(localized: "Fällig"), { $0.due.map(dueText) ?? "–" }),
            (String(localized: "Wiederholung"), { $0.recurrence.map(recurrenceText) ?? String(localized: "Nie") }),
            (String(localized: "Priorität"), { $0.priorityName ?? $0.priority?.label ?? "–" }),
            (String(localized: "Übergeordneter Vorgang"), { $0.parentKey ?? "–" }),
            (String(localized: "Geschätzt"), { EstimateHours.text(minutes: $0.estimateMinutes) }),
            (String(localized: "Liste"), { $0.container.name }),
            (String(localized: "Labels"), { ($0.labels ?? []).joined(separator: ", ").ifEmpty("–") }),
            (String(localized: "Zugewiesen"), { task in
                (task.assignees ?? []).compactMap { task.id.source == .jira ? task.assigneeNames[$0] : $0 }.joined(separator: ", ").ifEmpty("–")
            }),
            (String(localized: "Notiz"), { ($0.notes ?? "").ifEmpty("–") }),
            (String(localized: "Erledigt"), { $0.isCompleted ? String(localized: "ja") : String(localized: "nein") }),
        ]
        var seen = Set<String>()
        let estimates = (original.boardEstimates + current.boardEstimates).filter { seen.insert($0.id).inserted }
        let estimateFields: [(String, (TaskItem) -> String)] = estimates.map { estimate in
            (estimate.name, { item in
                item.boardEstimates.first { $0.id == estimate.id }?.value?.formatted() ?? "–"
            })
        }
        let allFields = fields + estimateFields + statusFields(original: original, current: current)
        return allFields.compactMap { name, value in
            let before = value(original), after = value(current), mine = value(draft)
            guard before != after else { return nil }
            return ConflictChange(field: name, before: before, after: after, mine: mine != before ? mine : nil)
        }
    }

    /// One "Status" row per Project; with several Projects the row names the Project.
    private static func statusFields(original: TaskItem, current: TaskItem) -> [(String, (TaskItem) -> String)] {
        var seen = Set<String>()
        let rows = (current.statuses + original.statuses).filter { seen.insert($0.subContainerID).inserted }
        return rows.map { row in
            let name = rows.count > 1 ? String(localized: "Status · \(row.subContainerName)") : String(localized: "Status")
            return (name, { item in
                item.statuses.first { $0.subContainerID == row.subContainerID }?.current ?? "–"
            })
        }
    }

    private static func recurrenceText(_ recurrence: Recurrence) -> String {
        RecurrenceText.summary(recurrence, calendar: .tagwerk)
    }

    private static func dueText(_ due: DueDate) -> String {
        let day = DateText.numericDate(PlanDay(year: due.year, month: due.month, day: due.day), calendar: .tagwerk)
        guard let hour = due.hour else { return day }
        return day + ", " + DateText.time(minutes: hour * 60 + (due.minute ?? 0), calendar: .tagwerk)
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
