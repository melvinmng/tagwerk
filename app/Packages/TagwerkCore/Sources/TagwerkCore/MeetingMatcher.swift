import Foundation

/// Read-only associations for a single occurrence. Never infer people from the subject or an email address.
public enum MeetingMatcher {
    /// Redact whole address tokens before constructing visible text or accessibility labels.
    public static func displayText(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?<!\S)\S*[@＠]\S*"#, with: "…", options: .regularExpression)
    }

    /// Consider all references together. A manual association takes precedence over subject heuristics.
    public static func linkedTask(title: String, tasks: [TaskItem], manual: TaskID?) -> TaskID? {
        if let manual { return manual }
        let references = title.matches(of: /(?:([A-Za-z0-9._-]+\/[A-Za-z0-9._-]+))?#([0-9]+)/)
        let numbers = Set(references.map { String($0.2) })
        let repositories = Set(references.compactMap { $0.1?.lowercased() })
        guard numbers.count <= 1, repositories.count <= 1 else { return nil }
        let tokens = Set(title.uppercased().split { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "_" }.map(String.init))
        func normalized(_ value: String) -> String {
            value.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let subject = normalized(title)
        guard !subject.isEmpty else { return nil }
        var matches = Set<TaskID>()
        for item in tasks {
            switch item.id.source {
            case .github:
                guard let url = item.url, numbers.contains(url.lastPathComponent) else { continue }
                if let repository = repositories.first {
                    let path = url.path.split(separator: "/").suffix(4)
                    guard path.count == 4, let route = path.dropLast().last, route == "issues" || route == "pull",
                          path.prefix(2).joined(separator: "/").lowercased() == repository else { continue }
                }
                matches.insert(item.id)
            case .jira:
                if let key = item.jiraKey, tokens.contains(key.uppercased()) { matches.insert(item.id) }
            case .local, .reminders:
                if normalized(item.title) == subject { matches.insert(item.id) }
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    public static func participants(attendees: [String], friends: [FriendName]) -> Set<UUID> {
        func normalized(_ name: String) -> String {
            name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let names = Dictionary(grouping: friends) { normalized($0.givenName + " " + $0.familyName) }
        let attendeesByName = Dictionary(grouping: attendees, by: normalized)
        var result = Set<UUID>()
        for (name, matches) in attendeesByName {
            guard matches.count == 1, !name.contains("@"),
                  let candidates = names[name], candidates.count == 1, let friend = candidates.first,
                  friend.givenName.contains(where: \.isLetter), friend.familyName.contains(where: \.isLetter) else { continue }
            result.insert(friend.id)
        }
        return result
    }

    /// Only a single selected project provides context. A repository or the shared local list is not a project.
    public static func sharesProject(_ item: TaskItem, with linked: TaskItem, selectedProjects: Set<String>?) -> Bool {
        guard item.id.source == linked.id.source else { return false }
        switch linked.id.source {
        case .github:
            let projects = Set(linked.statuses.map(\.subContainerID).filter { selectedProjects?.contains($0) != false })
            guard projects.count == 1, let project = projects.first, !project.isEmpty else { return false }
            return item.statuses.contains { $0.subContainerID == project }
        case .jira, .reminders:
            return !linked.container.id.isEmpty && linked.container.id == item.container.id
        case .local:
            return false
        }
    }

    public static func includes(_ task: TaskItem, followUp: PlanDay?, friendID: UUID?, today: PlanDay,
                                participants: Set<UUID>, linked: TaskItem?, selectedProjects: Set<String>?) -> Bool {
        guard !task.isCompleted, WaitingRule.state(followUp: followUp, due: task.due, today: today) != .dormant else {
            return false
        }
        if let friendID, participants.contains(friendID) { return true }
        guard let linked else { return false }
        return linked.id == task.id || sharesProject(task, with: linked, selectedProjects: selectedProjects)
    }

    /// The caller supplies only entries from one calendar and series. Skip tied occurrences instead of guessing.
    public static func earlierNotes(_ entries: [(start: Date, id: UUID)], start: Date, now: Date) -> [UUID] {
        let earlier = entries.filter { $0.start < min(start, now) }
        return Dictionary(grouping: earlier, by: { $0.start }).values
            .compactMap { $0.count == 1 ? $0.first : nil }
            .sorted { $0.start > $1.start }
            .map { $0.id }
    }

    public static func upcoming(in events: [CalendarEvent], now: Date) -> CalendarEvent? {
        events.filter {
            !$0.isCancelled && !$0.isAllDay && $0.start > now && $0.start.timeIntervalSince(now) <= 15 * 60
                && ($0.isInvitation || !$0.attendeeNames.isEmpty)
        }.min { ($0.start, $0.id) < ($1.start, $1.id) }
    }
}
