import Foundation

/// One brick of the collection: a session of a minute or more (FO8c).
public struct FocusBrick: Sendable, Equatable {
    public let piece: FocusRewardPiece
    public let focusedSeconds: Int
    public let title: String
    public let start: Date?
    public let endedAt: Date?

    public var focusedMinutes: Int { focusedSeconds / 60 }

    public init(piece: FocusRewardPiece, focusedMinutes: Int) {
        self.piece = piece
        self.focusedSeconds = focusedMinutes * 60
        self.title = ""
        self.start = nil
        self.endedAt = nil
    }

    public init(session: FocusCollection.Session) {
        self.piece = session.piece
        self.focusedSeconds = session.focusedSeconds
        self.title = session.title
        self.start = session.start
        self.endedAt = session.endedAt
    }
}

/// A calendar week of the collection: the bricks per weekday and the focus time of the week.
public struct FocusCollectionWeek: Sendable, Equatable, Identifiable {
    public let start: Date
    /// Seven days in the order of the calendar's week, each with its bricks in the order the sessions ended.
    public let days: [[FocusBrick]]
    public let focusedMinutes: Int
    public let summary: FocusCollectionSummary

    public var id: Date { start }

    public init(start: Date, days: [[FocusBrick]], focusedMinutes: Int, summary: FocusCollectionSummary) {
        self.start = start
        self.days = days
        self.focusedMinutes = focusedMinutes
        self.summary = summary
    }
}

public enum FocusCollection {
    /// Gap between two stacked bricks in points.
    public static let brickSpacing = 2.0
    /// Height of a brick per stage 1...5 in points when the column has room.
    public static let stageHeights = [8.0, 14.0, 22.0, 32.0, 44.0]

    /// The saved title and times belong to the session, even if its task changes later.
    public typealias Session = (start: Date?, endedAt: Date, title: String, piece: FocusRewardPiece, focusedSeconds: Int)

    public static func weeks(sessions: [(endedAt: Date, piece: FocusRewardPiece, focusedSeconds: Int)],
                             calendar: Calendar) -> [FocusCollectionWeek] {
        weeks(sessionDetails: sessions.map { (nil, $0.endedAt, "", $0.piece, $0.focusedSeconds) }, calendar: calendar)
    }

    /// The collection by calendar week, newest week first. A week without a session does not appear.
    public static func weeks(sessionDetails: [Session], calendar: Calendar) -> [FocusCollectionWeek] {
        var grouped: [Date: [Session]] = [:]
        for session in sessionDetails {
            let start = calendar.dateInterval(of: .weekOfYear, for: session.endedAt)?.start ?? calendar.startOfDay(for: session.endedAt)
            grouped[start, default: []].append(session)
        }
        return grouped.keys.sorted(by: >).map { start in
            let ordered = grouped[start, default: []].enumerated()
                .sorted { ($0.element.endedAt, $0.offset) < ($1.element.endedAt, $1.offset) }.map(\.element)
            var days = Array(repeating: [FocusBrick](), count: 7)
            var seconds = 0
            for session in ordered {
                let offset = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: session.endedAt)).day ?? 0
                days[min(max(offset, 0), 6)].append(FocusBrick(session: session))
                seconds += session.focusedSeconds
            }
            return FocusCollectionWeek(start: start, days: days, focusedMinutes: seconds / 60,
                                       summary: FocusReward.summary(of: ordered.map(\.piece)))
        }
    }

    public enum SearchPeriod: Sendable, Hashable {
        case all, thisWeek, lastWeek

        /// Empty weeks are absent from the collection, so resolve the actual calendar week before matching.
        public func weeks(in collection: [FocusCollectionWeek], now: Date, calendar: Calendar) -> [FocusCollectionWeek] {
            guard self != .all else { return collection }
            let offset = self == .thisWeek ? 0 : -1
            guard let date = calendar.date(byAdding: .weekOfYear, value: offset, to: now),
                  let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return [] }
            return collection.filter { $0.start == start }
        }
    }

    /// A blank query leaves the weekly collection visible. Search the displayed titles, newest session first.
    public static func search(in weeks: [FocusCollectionWeek], query: String, title: (FocusBrick) -> String) -> [FocusBrick]? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        var matches: [FocusBrick] = []
        for week in weeks {
            for day in week.days.reversed() {
                for brick in day.reversed() where title(brick).localizedStandardContains(needle) {
                    matches.append(brick)
                }
            }
        }
        return matches
    }

    /// Keep partial minutes across all sessions in a day or search result.
    public static func totalMinutes(_ bricks: [FocusBrick]) -> Int {
        bricks.reduce(0) { $0 + $1.focusedSeconds } / 60
    }

    public static func dayMinutes(_ bricks: [FocusBrick]) -> Int {
        totalMinutes(bricks)
    }

    /// Height of a brick in points for a column of `available` points that holds `bricks`; stages 1...5 map to
    /// 8, 14, 22, 32, 44 and shrink together when the column would overflow.
    public static func heights(of bricks: [FocusBrick], available: Double) -> [Double] {
        let natural = bricks.map { stageHeights[$0.piece.stage.rawValue - 1] }
        guard !natural.isEmpty else { return [] }
        let gaps = brickSpacing * Double(natural.count - 1)
        let total = natural.reduce(0, +)
        guard total + gaps > available else { return natural }
        let scale = max(0, available - gaps) / total
        return natural.map { $0 * scale }
    }
}
