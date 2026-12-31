import Foundation
import TagwerkCore

/// The two sections of the waiting marks in the task list (WA2a): "Nachfassen" at the top, "Warte auf" at the end. They follow the
/// source filter like every other section. A task stands in exactly one of the date sections, "Nachfassen" and "Warte auf".
extension TaskListModel {
    /// Tasks whose follow-up day is reached, the longest overdue first. Without a mark nothing is here.
    var followUpItems: [TaskItem] {
        let today = waitingToday
        guard !waitingMarks.isEmpty else { return [] }
        let rows = sortedTasks(listItems.filter { waitingState(of: $0, today: today) == .followUpDue }, calendar: calendar)
        return WaitingRule.followUpOrder(rows) { waitingMarks[$0.id.key]?.followUp }
    }

    /// Resting tasks, the earliest follow-up day first and tasks without a day last.
    var waitingItems: [TaskItem] {
        let today = waitingToday
        guard !waitingMarks.isEmpty else { return [] }
        let rows = sortedTasks(listItems.filter { waitingState(of: $0, today: today) == .dormant }, calendar: calendar)
        return WaitingRule.dormantOrder(rows) { waitingMarks[$0.id.key]?.followUp }
    }

    /// Hint rows of marks whose task is gone and whose follow-up day is reached (A7).
    var followUpDetached: [WaitingMarkValue] {
        let today = waitingToday
        let rows = shownDetachedMarks.filter { ($0.followUp ?? .distantFuture) <= today }
        return WaitingRule.followUpOrder(rows) { $0.followUp }
    }

    /// Hint rows of the other marks whose task is gone.
    var waitingDetached: [WaitingMarkValue] {
        let today = waitingToday
        let rows = shownDetachedMarks.filter { ($0.followUp ?? .distantFuture) > today }
        return WaitingRule.dormantOrder(rows) { $0.followUp }
    }

    /// Match the selectable rows in TaskListView, excluding detached hints and collapsed tasks.
    private func visibleTasks(waitingExpanded: Bool) -> [TaskItem] {
        var rows = followUpItems
        rows.append(contentsOf: sections.flatMap(\.1))
        if waitingExpanded { rows.append(contentsOf: waitingItems) }
        return rows
    }

    func visibleTaskIDs(waitingExpanded: Bool) -> Set<TaskID> {
        Set(visibleTasks(waitingExpanded: waitingExpanded).map(\.id))
    }

    /// Keep one line per selected row, even when a source supplies a multiline title.
    func selectedTaskTitles(in selection: Set<TaskID>, waitingExpanded: Bool) -> String? {
        let titles = visibleTasks(waitingExpanded: waitingExpanded)
            .filter { selection.contains($0.id) }
            .map { $0.title.split(whereSeparator: \.isNewline).joined(separator: " ") }
        return titles.isEmpty ? nil : titles.joined(separator: "\n")
    }

    /// Resolve people for the current screen without saving Jira display names in the waiting store.
    func waitingDisplayInfo(for item: TaskItem) -> WaitingInfo? {
        var info = waitingMarks[item.id.key]
        if info?.isGitHubFollowUp == true { info?.personName = blockerPeople(for: item) }
        return info
    }

    func waitingBadge(for item: TaskItem, locale: Locale = .current) -> WaitingBadge? {
        let manual = WaitingText.badge(info: waitingDisplayInfo(for: item), state: waitingState(of: item), due: item.due, today: waitingToday,
                          calendar: calendar, locale: locale)
        guard item.id.source.isRemote, !item.isCompleted else { return manual }
        guard item.blockerLogins != nil || item.hasBlockedProjectStatus else { return manual }
        let people = blockerPeople(for: item)
        if waitingMarks[item.id.key]?.isGitHubFollowUp == true, let manual { return manual }
        if people.isEmpty, let manual { return manual }
        let summary = WaitingText.waitingLabel(person: people)
        return WaitingBadge(text: [manual?.text, summary].compactMap { $0 }.joined(separator: " · "),
                            spoken: [manual?.spoken, summary].compactMap { $0 }.joined(separator: ", "),
                            isDue: manual?.isDue ?? false)
    }

    func blockerPeople(for item: TaskItem) -> String {
        var contacts = Set<String>()
        if item.id.source == .jira {
            let names = item.blockerLogins ?? []
            let references = item.openBlockerReferences ?? []
            if names.isEmpty { return references.joined(separator: ", ") }
            var accounts = Set<String>()
            let labels = names.enumerated().compactMap { index, name -> (Int, String)? in
                if item.blockerContactKeys.indices.contains(index), let key = item.blockerContactKeys[index] {
                    guard accounts.insert(key).inserted else { return nil }
                    if let contact = blockerContact(key) {
                        guard contacts.insert(contact.id).inserted else { return nil }
                        return (index, contact.name)
                    }
                }
                return (index, name)
            }
            let counts = Dictionary(grouping: labels, by: { $0.1.lowercased() })
            return labels.map { index, name in
                guard counts[name.lowercased()]?.count != 1, references.indices.contains(index) else { return name }
                return "\(name) (\(references[index]))"
            }.joined(separator: ", ")
        }
        return (item.blockerLogins ?? []).compactMap { login -> String? in
            guard let contact = blockerContact(login.lowercased()) else { return "@" + login }
            return contacts.insert(contact.id).inserted ? contact.name : nil
        }.joined(separator: ", ")
    }

    private var shownDetachedMarks: [WaitingMarkValue] {
        // Detached marks only retain a source. Never guess a label or project membership from a title.
        if let criteria = activeTaskProfile?.filter, !criteria.labels.isEmpty || !criteria.projectKeys.isEmpty { return [] }
        let sources = shownSources
        return detachedWaitingMarks.filter { mark in mark.taskID.map { sources.contains($0.source) } ?? false }
    }
}

private extension PlanDay {
    /// A day after every real one: a mark without a follow-up day never counts as reached.
    static let distantFuture = PlanDay(year: 9999, month: 12, day: 31)
}

extension TaskItem {
    var hasBlockedProjectStatus: Bool {
        id.source.isRemote && statuses.contains { status in
            ["blocked", "blockiert"].contains(status.current?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "")
        }
    }
}

extension TaskListModel {
    func waitsForDayPlan(_ item: TaskItem) -> Bool {
        !item.isCompleted && (item.blockerLogins != nil || item.hasBlockedProjectStatus || waitingState(of: item) != .none)
    }

    /// Keep private waiting details out of the planning input and the saved preview.
    func separateWaitingTasks(from input: inout PlanInput) -> [String] {
        let waiting = Set(items.filter { waitsForDayPlan($0) }.map { $0.id.key })
        let keys = input.tasks.map(\.id).filter { waiting.contains($0) }
        input.tasks.removeAll { waiting.contains($0.id) }
        return keys
    }
}
