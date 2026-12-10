import Foundation

/// One reading section of a plan: a passage with a known start and end (#239).
public struct BibleReadingSection: Sendable, Hashable, Codable {
    public var start: BibleReference
    public var end: BibleReference

    public init(start: BibleReference, end: BibleReference) {
        self.start = start
        self.end = end
    }

    public var passage: BiblePassage { BiblePassage(start: start, end: end) }
}

/// How a plan cuts a book into sections (LP1).
public enum BibleReadingUnit: String, Sendable, Codable, CaseIterable {
    case chapters
    case verses
}

/// Cuts a range of one book into reading sections. Pure numbers: the verse table decides where chapters end (A2: the
/// result is stored with the plan, so a later correction of the table does not move a running plan).
public enum BibleReadingPlanBuilder {
    /// Chapters per reading day offered in the setup sheet; the default is 1.
    public static let chapterAmounts = 1...10
    /// Verses per reading day offered in the setup sheet; the default is 15.
    public static let verseAmounts = [5, 10, 15, 20, 25, 30, 40, 50, 60]
    public static let defaultChapterAmount = 1
    public static let defaultVerseAmount = 15

    /// The sections from `from` up to the end of chapter `toChapter`. Empty for an unknown book, a `from` outside the verse
    /// table, a `toChapter` outside `from.chapter...chapterCount` or an `amount` below 1.
    ///
    /// - `chapters`: groups of `amount` chapters; the first group starts at `from`, every group ends on the last verse of its
    ///   last chapter, the last group takes the remaining chapters.
    /// - `verses`: every chapter is cut into `n = max(1, round(v / amount))` parts of nearly equal size (the first `v mod n`
    ///   parts one verse longer), where `v` is the number of verses of the chapter from the start verse on. A section never
    ///   runs past a chapter end (A3, A4).
    public static func sections(book: Int, from: BibleReference, toChapter: Int, unit: BibleReadingUnit,
                                amount: Int) -> [BibleReadingSection] {
        let chapterCount = BibleVerseCounts.chapterCount(book: book)
        guard chapterCount > 0, amount >= 1,
              BibleVerseCounts.isValid(book: book, chapter: from.chapter, verse: from.verse),
              toChapter >= from.chapter, toChapter <= chapterCount else { return [] }
        switch unit {
        case .chapters:
            return chapterSections(book: book, from: from, toChapter: toChapter, amount: amount)
        case .verses:
            return verseSections(book: book, from: from, toChapter: toChapter, amount: amount)
        }
    }

    private static func chapterSections(book: Int, from: BibleReference, toChapter: Int, amount: Int) -> [BibleReadingSection] {
        var sections: [BibleReadingSection] = []
        var firstChapter = from.chapter
        var start = from
        while firstChapter <= toChapter {
            let lastChapter = min(firstChapter + amount - 1, toChapter)
            let end = BibleReference(chapter: lastChapter, verse: BibleVerseCounts.verseCount(book: book, chapter: lastChapter))
            sections.append(BibleReadingSection(start: start, end: end))
            firstChapter = lastChapter + 1
            start = BibleReference(chapter: firstChapter, verse: 1)
        }
        return sections
    }

    private static func verseSections(book: Int, from: BibleReference, toChapter: Int, amount: Int) -> [BibleReadingSection] {
        var sections: [BibleReadingSection] = []
        for chapter in from.chapter...toChapter {
            let firstVerse = chapter == from.chapter ? from.verse : 1
            let verses = BibleVerseCounts.verseCount(book: book, chapter: chapter) - firstVerse + 1
            // Rounded to the nearest whole number of parts, at least one.
            let parts = max(1, (2 * verses + amount) / (2 * amount))
            let baseSize = verses / parts
            let longerParts = verses % parts
            var verse = firstVerse
            for part in 0..<parts {
                let size = baseSize + (part < longerParts ? 1 : 0)
                sections.append(BibleReadingSection(start: BibleReference(chapter: chapter, verse: verse),
                                                    end: BibleReference(chapter: chapter, verse: verse + size - 1)))
                verse += size
            }
        }
        return sections
    }
}

/// A reading plan as a value: fixed sections, the verse read up to, and a schedule of one section per reading day (#239).
///
/// The schedule is an anchor: `anchorDay` is the reading day for which section `anchorSection` is planned, every further
/// reading day brings the next section. Missing days change nothing (LP5): the next unread section stays the next one, and
/// the backlog is the difference between what was due and what is read. "Ab heute neu verteilen" moves the anchor to today.
public struct BibleReadingPlan: Sendable, Hashable {
    public var book: Int
    public var sections: [BibleReadingSection]
    /// The last verse read; `nil` while nothing is read.
    public var readThrough: BibleReference?
    /// Calendar weekdays 1...7 (1 = Sunday) on which a section is due; empty counts as every day (LP4).
    public var weekdays: Set<Int>
    /// The day section `anchorSection` is planned for.
    public var anchorDay: PlanDay
    /// Index (0-based) of the first section planned from `anchorDay`.
    public var anchorSection: Int

    public init(book: Int, sections: [BibleReadingSection], readThrough: BibleReference? = nil, weekdays: Set<Int> = [],
                anchorDay: PlanDay, anchorSection: Int = 0) {
        self.book = book
        self.sections = sections
        self.readThrough = readThrough
        self.weekdays = weekdays
        self.anchorDay = anchorDay
        self.anchorSection = anchorSection
    }

    /// The next thing to read.
    public struct Reading: Sendable, Hashable {
        public var index: Int
        public var passage: BiblePassage
        /// The section is partly read: the passage starts behind the section start.
        public var isRest: Bool

        public init(index: Int, passage: BiblePassage, isRest: Bool) {
            self.index = index
            self.passage = passage
            self.isRest = isRest
        }
    }

    public enum Status: Sendable, Hashable {
        /// The plan starts on this day; nothing is due before.
        case notStarted(PlanDay)
        case dueToday
        case upToDate
        /// Today is no reading day and nothing is outstanding.
        case restDay
        /// Reading days of unread sections that were due before today.
        case behind(readingDays: Int)
        case finished
    }

    // MARK: Derived values

    /// Number of sections, from the start, whose end lies at or before the verse read up to.
    public var doneCount: Int {
        guard let readThrough else { return 0 }
        return sections.prefix(while: { $0.end <= readThrough }).count
    }

    public var isFinished: Bool { !sections.isEmpty && doneCount == sections.count }

    /// The section to read next, starting behind the verse read up to. `nil` for a finished or empty plan.
    public var next: Reading? {
        let index = doneCount
        guard index < sections.count else { return nil }
        let section = sections[index]
        var start = section.start
        if let readThrough, case .start(let after) = BibleProgress.next(after: readThrough, book: book), after > start {
            start = after
        }
        return Reading(index: index, passage: BiblePassage(start: start, end: section.end), isRest: start > section.start)
    }

    private var effectiveWeekdays: Set<Int> {
        let valid = weekdays.intersection(1...7)
        return valid.isEmpty ? Set(1...7) : valid
    }

    public func isReadingDay(_ day: PlanDay, calendar: Calendar) -> Bool {
        effectiveWeekdays.contains(day.weekday(in: calendar))
    }

    /// The number of sections due by the end of `day`: the sections before the anchor plus one per reading day from the
    /// anchor on, at most all sections.
    public func dueCount(on day: PlanDay, calendar: Calendar) -> Int {
        guard day >= anchorDay else { return min(anchorSection, sections.count) }
        return min(sections.count, anchorSection + readingDays(from: anchorDay, through: day, calendar: calendar))
    }

    /// The reading day section `index` is planned for; `nil` for a section before the anchor.
    public func dueDay(ofSection index: Int, calendar: Calendar) -> PlanDay? {
        guard index >= anchorSection else { return nil }
        return readingDay(number: index - anchorSection + 1, from: anchorDay, calendar: calendar)
    }

    public func status(today: PlanDay, calendar: Calendar) -> Status {
        if isFinished { return .finished }
        let done = doneCount
        let yesterday = today.adding(days: -1, calendar: calendar)
        let overdue = dueCount(on: yesterday, calendar: calendar) - done
        if overdue > 0 { return .behind(readingDays: overdue) }
        if done < dueCount(on: today, calendar: calendar) { return .dueToday }
        if today < anchorDay, done <= anchorSection { return .notStarted(anchorDay) }
        if !isReadingDay(today, calendar: calendar) { return .restDay }
        return .upToDate
    }

    /// The day the last section is expected to be read if every reading day from now on brings one section. `nil` for a
    /// finished or empty plan.
    public func projectedEnd(today: PlanDay, calendar: Calendar) -> PlanDay? {
        guard !sections.isEmpty, !isFinished else { return nil }
        let remaining = sections.count - doneCount
        let firstDay: PlanDay
        if doneCount < dueCount(on: today, calendar: calendar) {
            firstDay = today
        } else {
            firstDay = max(today.adding(days: 1, calendar: calendar), anchorDay)
        }
        return readingDay(number: remaining, from: firstDay, calendar: calendar)
    }

    // MARK: Changes

    /// Moves the pointer after a finished session. The session counts when it connects to the pointer: it starts at or before
    /// the next verse and reaches it. The pointer never moves past the end of the plan. Returns whether anything changed.
    @discardableResult
    public mutating func advance(sessionStart: BibleReference, sessionEnd: BibleReference) -> Bool {
        guard !isFinished, let lastEnd = sections.last?.end, let first = sections.first else { return false }
        let expected: BibleReference
        if let readThrough {
            guard case .start(let after) = BibleProgress.next(after: readThrough, book: book) else { return false }
            expected = after
        } else {
            expected = first.start
        }
        guard sessionStart <= expected, sessionEnd >= expected else { return false }
        readThrough = min(sessionEnd, lastEnd)
        return true
    }

    /// Marks the sections up to and including `index` as read. Never moves the pointer back.
    public mutating func markRead(throughSection index: Int) {
        guard sections.indices.contains(index) else { return }
        let end = sections[index].end
        readThrough = readThrough.map { max($0, end) } ?? end
    }

    /// Opens section `index` and everything after it again. Only sections that count as read can be reopened.
    public mutating func reopen(fromSection index: Int) {
        guard index >= 0, index < doneCount else { return }
        readThrough = index == 0 ? nil : sections[index - 1].end
    }

    /// Forgets the backlog: the next unread section is planned for `today` (LP5).
    public mutating func redistribute(from today: PlanDay) {
        anchorDay = today
        anchorSection = doneCount
    }

    /// Keeps the sections read and cuts the rest again, from the verse after the pointer to the end of the last chapter of the
    /// plan. A section that is only partly read is replaced by its rest, cut anew. A finished plan stays as it is.
    public mutating func resplit(unit: BibleReadingUnit, amount: Int) {
        guard !isFinished, let lastEnd = sections.last?.end else { return }
        let start: BibleReference
        if let readThrough {
            guard case .start(let after) = BibleProgress.next(after: readThrough, book: book) else { return }
            start = after
        } else if let first = sections.first {
            start = first.start
        } else {
            return
        }
        let rebuilt = BibleReadingPlanBuilder.sections(book: book, from: start, toChapter: lastEnd.chapter, unit: unit, amount: amount)
        guard !rebuilt.isEmpty else { return }
        sections = Array(sections.prefix(doneCount)) + rebuilt
    }

    // MARK: Schedule helpers

    /// Number of reading days in `from...through` (both included); 0 when `through` lies before `from`.
    private func readingDays(from: PlanDay, through: PlanDay, calendar: Calendar) -> Int {
        guard through >= from else { return 0 }
        let span = (calendar.dateComponents([.day], from: from.startDate(in: calendar), to: through.startDate(in: calendar)).day ?? 0) + 1
        let weekdays = effectiveWeekdays
        let fullWeeks = span / 7
        var count = fullWeeks * weekdays.count
        var day = from.adding(days: fullWeeks * 7, calendar: calendar)
        for _ in 0..<(span % 7) {
            if weekdays.contains(day.weekday(in: calendar)) { count += 1 }
            day = day.adding(days: 1, calendar: calendar)
        }
        return count
    }

    /// The `number`-th (1-based) reading day on or after `from`.
    private func readingDay(number: Int, from: PlanDay, calendar: Calendar) -> PlanDay {
        let weekdays = effectiveWeekdays
        let fullWeeks = (number - 1) / weekdays.count
        var remaining = (number - 1) % weekdays.count + 1
        var day = from.adding(days: fullWeeks * 7, calendar: calendar)
        // At most seven steps: every week holds `weekdays.count` reading days and `remaining` is at most that many.
        for _ in 0..<7 {
            if weekdays.contains(day.weekday(in: calendar)) {
                remaining -= 1
                if remaining == 0 { return day }
            }
            day = day.adding(days: 1, calendar: calendar)
        }
        return day
    }
}
