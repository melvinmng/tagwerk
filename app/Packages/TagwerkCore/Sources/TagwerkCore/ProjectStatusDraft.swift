import Foundation

/// A one-way projection. Only aggregates and explicitly enabled issue numbers survive construction.
public struct ProjectStatusDraft: Sendable {
    public enum Format: Sendable { case plain, markdown }
    public enum Language: Sendable { case german, english }
    public enum Block: String, CaseIterable, Sendable {
        case completed, inProgress, waiting, deadlines, time

        public static let defaults: Set<Self> = [.completed, .inProgress, .waiting, .deadlines]

        public func title(_ language: Language) -> String {
            let german = language == .german
            switch self {
            case .completed: return german ? "Erledigt im Zeitraum" : "Completed during the period"
            case .inProgress: return german ? "In Arbeit" : "In progress"
            case .waiting: return german ? "Blocker/Warten" : "Blocked or waiting"
            case .deadlines: return german ? "Nächste Fristen" : "Upcoming deadlines"
            case .time: return german ? "Investierte Zeit im Zeitraum" : "Time spent during the period"
            }
        }
    }

    private let first: PlanDay
    private let last: PlanDay
    private let snapshot: PlanDay
    private struct Group: Sendable {
        var count = 0
        var numbers: [Int] = []

        mutating func add(_ number: Int?) {
            count += 1
            if let number { numbers.append(number) }
        }
    }

    private let completed: Group
    private let active: Group
    private let waiting: Group
    private let blocking: Group
    private let deadlines: [PlanDay: Group]
    private let minutes: Int?

    /// Completion and measured time refer to the half-open period. Open states describe the loaded
    /// snapshot, never a reconstructed past week. Unknown status and backlog are not work in progress.
    public init(facts: [ProjectItemFact], waitingIDs: Set<String>, range: ProjectRange, fetchedAt: Date,
                now: Date, calendar: Calendar, investedSeconds: TimeInterval? = nil, includeIssueNumbers: Bool = false,
                completedOccurrences: [Date] = []) {
        first = PlanDay(date: range.start, calendar: calendar)
        let endDay = PlanDay(date: range.end, calendar: calendar)
        last = range.end == calendar.startOfDay(for: range.end) && range.end > range.start
            ? endDay.adding(days: -1, calendar: calendar) : endDay
        snapshot = PlanDay(date: fetchedAt, calendar: calendar)
        let today = PlanDay(date: now, calendar: calendar)
        var done = Group(), working = Group(), blocked = Group(), blockers = Group()
        // The same issue number may occur in multiple repositories on one board.
        let occurrences = includeIssueNumbers ? facts.compactMap(\.number).reduce(into: [Int: Int]()) {
            $0[$1, default: 0] += 1
        } : [:]
        var upcoming: [PlanDay: Group] = [:]
        for fact in facts where !fact.isArchived {
            let number = fact.number.flatMap { $0 > 0 && occurrences[$0] == 1 ? $0 : nil }
            if fact.state == .completed, let date = fact.closedAt, range.contains(date), date <= fetchedAt, date <= now {
                done.add(number)
            }
            guard fact.state == .open else { continue }
            if fact.openBlockingCount > 0 { blockers.add(number) }
            let status = fact.status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            if fact.openBlockedByCount > 0 || waitingIDs.contains(fact.id) ||
                ["blocked", "waiting", "blockiert", "wartet", "warten"].contains(status) {
                blocked.add(number)
            } else if ["in progress", "in arbeit", "in bearbeitung", "doing"].contains(status) {
                working.add(number)
            }
            guard let due = fact.due, PlanDay(due) >= today else { continue }
            let instant = due.startDate(in: calendar)
            guard DueDate(date: instant, includeTime: due.hasTime, calendar: calendar) == due,
                  !due.hasTime || instant >= now else { continue }
            upcoming[PlanDay(due), default: Group()].add(number)
        }
        for date in completedOccurrences where range.contains(date) && date <= now && date <= fetchedAt {
            done.add(nil)
        }
        completed = done
        active = working
        waiting = blocked
        blocking = blockers
        deadlines = upcoming
        if let seconds = investedSeconds, seconds > 0, seconds <= range.end.timeIntervalSince(range.start) {
            minutes = Int(exactly: (seconds / 60).rounded(.down))
        } else {
            minutes = nil
        }
    }

    /// Collapse line breaks and remove formatting controls before escaping ASCII punctuation.
    public static func singleLineTitle(_ title: String, format: Format) -> String {
        let cleaned = title.unicodeScalars.map { scalar -> String in
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.whitespacesAndNewlines.contains(scalar) ||
                scalar.properties.generalCategory == .format { return " " }
            if format == .markdown, scalar.isASCII, !CharacterSet.alphanumerics.contains(scalar) {
                return "\\" + String(scalar)
            }
            return String(scalar)
        }.joined()
        return cleaned.split(separator: " ").joined(separator: " ")
    }

    public func render(blocks: Set<Block> = Block.defaults, format: Format, language: Language,
                       approvedProjectTitle: String? = nil) -> String {
        guard !blocks.isEmpty else { return "" }
        let german = language == .german
        let markdown = format == .markdown
        func date(_ day: PlanDay) -> String {
            String(format: "%04d-%02d-%02d", day.year, day.month, day.day)
        }
        func count(_ value: Int) -> String {
            if german { return value == 1 ? "1 Aufgabe" : "\(value) Aufgaben" }
            return value == 1 ? "1 task" : "\(value) tasks"
        }
        let missing = german ? "Keine Angaben" : "No data"
        func details(_ group: Group) -> String {
            guard group.count > 0 else { return missing }
            let issues = group.numbers.sorted().map { (markdown ? "\\#" : "#") + String($0) }
            return ([count(group.count)] + issues).joined(separator: " · ")
        }
        var heading = german ? "Projektstatus" : "Status update"
        if let approvedProjectTitle {
            let title = Self.singleLineTitle(approvedProjectTitle, format: format)
            if !title.isEmpty { heading += " · " + title }
        }
        let asOf = german ? "Projektstand" : "As of"
        var parts = [(markdown ? "# " : "") + heading + " · " + date(first) + " – " + date(last) +
                     "\n" + asOf + " · " + date(snapshot)]
        for block in Block.allCases where blocks.contains(block) {
            let rows: [String]
            switch block {
            case .completed: rows = [details(completed)]
            case .inProgress: rows = [details(active)]
            case .waiting:
                if blocking.count > 0 {
                    let blocked = german ? "Blockiert oder wartend" : "Blocked or waiting"
                    let blockers = german ? "Blockiert andere" : "Blocking others"
                    rows = [blocked + " · " + details(waiting), blockers + " · " + details(blocking)]
                } else {
                    rows = [details(waiting)]
                }
            case .deadlines:
                rows = deadlines.isEmpty ? [missing] : deadlines.keys.sorted().map {
                    date($0) + " · " + details(deadlines[$0, default: Group()])
                }
            case .time:
                rows = [minutes.map { $0 == 0 ? "< 1 min" : "\($0) min" } ?? missing]
            }
            let title = (markdown ? "## " : "") + block.title(language)
            parts.append(([title] + rows.map { (markdown ? "- " : "") + $0 }).joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}
