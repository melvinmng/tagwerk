import CryptoKit
import Foundation
import TagwerkCore

struct ReadingBook: Codable, Identifiable, Equatable, Sendable {
    struct Chapter: Codable, Equatable, Sendable, Identifiable {
        var id = UUID()
        var title: String
        var start: Int
        var inferred = false
    }
    struct Position: Codable, Equatable, Sendable {
        var read: Int
        var next: PlanDay
        var budget = 8
        var minutesPerPage = 2
        var action: PlanDay?
        var skipped = false
        /// Active time for this forward transition only. The previous position supplies the page count.
        var readingSeconds: Int?
        var paceReviewed: Bool?

        func minutes(forPages pages: Int) -> Int {
            let (minutes, overflow) = pages.multipliedReportingOverflow(by: minutesPerPage)
            return overflow ? Int.max : minutes
        }
    }
    let id: String
    var title: String
    let pages: Int
    var last: Int
    var chapters: [Chapter]
    var position: Position
    var history: [Position] = []
    var canUndo = false
    /// Browsing a PDF never completes a session or creates an undo entry.
    var lastViewedPage: Int?

    func readerStart(on day: PlanDay) -> Int {
        if let page = lastViewedPage, page > 0, page <= pages { return page }
        return excerpt(on: day)?.lowerBound ?? sessions.first?.lowerBound ?? last
    }

    var schedule: BookSchedule? { BookSchedule(starts: chapters.map(\.start), last: last) }
    var valid: Bool {
        id.count == 64 && id.allSatisfy(\.isHexDigit) && last <= pages && schedule != nil &&
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        chapters.allSatisfy { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } &&
        position.budget > 0 && position.minutesPerPage > 0 && readingMeasurements != nil
    }
    var sessions: [ClosedRange<Int>] {
        schedule?.sessions(after: position.read, budget: position.budget) ?? []
    }
    func chapter(_ page: Int) -> String { chapters.last { $0.start <= page }?.title ?? title }
    func due(_ day: PlanDay) -> Bool { position.next <= day && position.read < last && position.action != day }
    /// Keep the original day selection available after a check-off, including after a schedule edit.
    func excerpt(on day: PlanDay) -> ClosedRange<Int>? {
        if due(day) { return sessions.first }
        guard position.action == day, !position.skipped,
              let before = history.last(where: { $0.action != day }) else { return nil }
        return schedule?.sessions(after: before.read, budget: before.budget).first
    }

    /// Each saved position precedes the next edit. Plan edits retain the last action day,
    /// so only a forward page transition can supply evidence for that day.
    static func readingDays(in books: [ReadingBook], during window: ClosedRange<PlanDay>) -> Set<PlanDay> {
        var days = Set<PlanDay>()
        for book in books {
            var after = book.position
            for before in book.history.reversed() {
                if let day = after.action, window.contains(day), !after.skipped, after.read > before.read {
                    days.insert(day)
                }
                after = before
            }
        }
        return days
    }

    mutating func recordSession(through page: Int?, on day: PlanDay, calendar: Calendar, readingSeconds: Int? = nil) {
        change {
            if let page {
                if page > $0.read, let readingSeconds, readingSeconds > 0 {
                    $0.readingSeconds = readingSeconds
                    $0.paceReviewed = nil
                }
                $0.read = page
            }
            $0.skipped = page == nil
            $0.action = day
            $0.next = day.adding(days: 1, calendar: calendar)
        }
    }

    mutating func change(_ update: (inout Position) -> Void) {
        history.append(position)
        position.readingSeconds = nil
        update(&position)
        if position.read != history.last?.read { lastViewedPage = nil }
        canUndo = true
    }
    mutating func undo() {
        guard canUndo, let previous = history.popLast() else { return }
        if previous.read != position.read { lastViewedPage = nil }
        position = previous
        canUndo = false
    }
}

extension ReadingBook.Chapter {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decode(String.self, forKey: .title)
        start = try values.decode(Int.self, forKey: .start)
        inferred = try values.decode(Bool.self, forKey: .inferred)
        if let stored = try values.decodeIfPresent(UUID.self, forKey: .id) {
            id = stored
        } else {
            // The first library format had no chapter IDs. Assign the same identity on every
            // device so decoding a shared plan cannot create a fresh conflict on each sync.
            let digest = SHA256.hash(data: Data("\(start)/\(title)".utf8))
            id = digest.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
        }
    }
}
