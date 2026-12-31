import Foundation

/// A one-way projection. No source text, identifiers or waiting details survive construction.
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
    private let completed: Int
    private let active: Int
    private let waiting: Int
    private let deadlines: [PlanDay: Int]
    private let minutes: Int?

    /// Completion and measured time refer to the half-open period. Open states describe the loaded
    /// snapshot, never a reconstructed past week. Unknown status and backlog are not work in progress.
    public init(facts: [ProjectItemFact], waitingIDs: Set<String>, range: ProjectRange, fetchedAt: Date,
                now: Date, calendar: Calendar, investedSeconds: TimeInterval? = nil) {
        first = PlanDay(date: range.start, calendar: calendar)
        let endDay = PlanDay(date: range.end, calendar: calendar)
        last = range.end == calendar.startOfDay(for: range.end) && range.end > range.start
            ? endDay.adding(days: -1, calendar: calendar) : endDay
        snapshot = PlanDay(date: fetchedAt, calendar: calendar)
        let today = PlanDay(date: now, calendar: calendar)
        var done = 0, working = 0, blocked = 0
        var upcoming: [PlanDay: Int] = [:]
        for fact in facts {
            if fact.state == .completed, let date = fact.closedAt, range.contains(date), date <= fetchedAt, date <= now {
                done += 1
            }
            guard fact.state == .open, !fact.isArchived else { continue }
            let status = fact.status?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            if fact.openBlockedByCount > 0 || waitingIDs.contains(fact.id) ||
                ["blocked", "waiting", "blockiert", "wartet", "warten"].contains(status) {
                blocked += 1
            } else if ["in progress", "in arbeit", "in bearbeitung", "doing"].contains(status) {
                working += 1
            }
            guard let due = fact.due, PlanDay(due) >= today else { continue }
            let instant = due.startDate(in: calendar)
            guard DueDate(date: instant, includeTime: due.hasTime, calendar: calendar) == due,
                  !due.hasTime || instant >= now else { continue }
            upcoming[PlanDay(due), default: 0] += 1
        }
        completed = done
        active = working
        waiting = blocked
        deadlines = upcoming
        if let seconds = investedSeconds, seconds > 0, seconds <= range.end.timeIntervalSince(range.start) {
            minutes = Int(exactly: (seconds / 60).rounded(.down))
        } else {
            minutes = nil
        }
    }

    public func render(blocks: Set<Block> = Block.defaults, format: Format, language: Language) -> String {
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
        let heading = german ? "Projektstatus" : "Status update"
        let asOf = german ? "Projektstand" : "As of"
        var parts = [(markdown ? "# " : "") + heading + " · " + date(first) + " – " + date(last) +
                     "\n" + asOf + " · " + date(snapshot)]
        for block in Block.allCases where blocks.contains(block) {
            let rows: [String]
            switch block {
            case .completed: rows = [completed > 0 ? count(completed) : missing]
            case .inProgress: rows = [active > 0 ? count(active) : missing]
            case .waiting: rows = [waiting > 0 ? count(waiting) : missing]
            case .deadlines:
                rows = deadlines.isEmpty ? [missing] : deadlines.keys.sorted().prefix(3).map {
                    date($0) + " · " + count(deadlines[$0, default: 0])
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
