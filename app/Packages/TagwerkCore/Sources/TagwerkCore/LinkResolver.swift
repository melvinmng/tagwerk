import Foundation

public enum LinkOrigin: String, Sendable, Hashable, Codable {
    /// Tagwerk's own block (`tagwerk://` in the event's URL field).
    case url
    case manual
    /// Detected from `#<number>` or an exactly matching title.
    case automatic
}

public struct ResolvedLink: Sendable, Hashable {
    public let eventID: String
    public let taskID: TaskID
    public let origin: LinkOrigin

    public init(eventID: String, taskID: TaskID, origin: LinkOrigin) {
        self.eventID = eventID
        self.taskID = taskID
        self.origin = origin
    }
}

/// Links calendar events to tasks in the order of design §6.4: URL field, manual link, then an
/// unambiguous `#<number>` of a GitHub issue or an exactly matching reminder/local title.
public func resolveLinks(events: [CalendarEvent], tasks: [TaskItem], manual: [String: TaskID]) -> [ResolvedLink] {
    let index = EventTaskIndex(tasks)
    return events.compactMap { event in
        guard !MovementRule.isMovementURL(event.url), !StudyBlockLink.matches(event.url?.absoluteString ?? "") else { return nil }
        if let url = event.url, let id = TaskLinkURL.parse(url) {
            return ResolvedLink(eventID: event.id, taskID: id, origin: .url)
        }
        if let id = manual[event.id] {
            return ResolvedLink(eventID: event.id, taskID: id, origin: .manual)
        }
        guard let id = index.match(event.title) else { return nil }
        return ResolvedLink(eventID: event.id, taskID: id, origin: .automatic)
    }
}

/// The event sheet and the meeting briefing must agree before exposing a task action.
struct EventTaskIndex {
    private var issues: [String: [(id: TaskID, repository: String?)]] = [:]
    private var jira: [String: Set<TaskID>] = [:]
    private var titles: [String: Set<TaskID>] = [:]

    init(_ tasks: [TaskItem]) {
        for task in tasks {
            switch task.id.source {
            case .github:
                guard let url = task.url else { continue }
                let path = url.path.split(separator: "/").suffix(4)
                let route = path.dropLast().last
                let repository = path.count == 4 && (route == "issues" || route == "pull")
                    ? path.prefix(2).joined(separator: "/").lowercased() : nil
                issues[url.lastPathComponent, default: []].append((task.id, repository))
            case .jira:
                if let key = task.jiraKey { jira[key.uppercased(), default: []].insert(task.id) }
            case .local, .reminders:
                titles[normalizedTitle(task.title), default: []].insert(task.id)
            }
        }
    }

    func match(_ title: String) -> TaskID? {
        let subject = normalizedTitle(title)
        guard !subject.isEmpty else { return nil }
        var matches = titles[subject] ?? []
        if title.contains("#") {
            let references = title.matches(of: /(?:([A-Za-z0-9._-]+\/[A-Za-z0-9._-]+))?#([0-9]+)/)
            let numbers = Set(references.map { String($0.2) })
            let repositories = Set(references.compactMap { $0.1?.lowercased() })
            guard numbers.count <= 1, repositories.count <= 1 else { return nil }
            if let number = numbers.first {
                let repository = repositories.first
                for issue in issues[number] ?? [] where repository == nil || repository == issue.repository {
                    matches.insert(issue.id)
                }
            }
        }
        if !jira.isEmpty {
            let tokens = title.uppercased().split { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "_" }
            for token in tokens {
                if let ids = jira[String(token)] { matches.formUnion(ids) }
            }
        }
        return matches.count == 1 ? matches.first : nil
    }
}

func normalizedTitle(_ title: String) -> String {
    title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
}
