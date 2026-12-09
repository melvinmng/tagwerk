import Foundation
import SwiftData
import TagwerkCore

/// A Bible reading plan (#239): one book cut into fixed sections, one per reading day, and the verse read up to. Same schema
/// rules as the sessions: defaults everywhere, nothing unique, no relationships. The plan hangs on the passage read, not on a
/// session. Only `NoteStore+ReadingPlan` writes it.
@Model
final class BibleReadingPlanRecord {
    var id: UUID = UUID()
    /// `BibleBook.key`.
    var book: String = ""
    /// `BibleReadingUnit.rawValue` and the amount per reading day, as chosen (for "Pensum ändern").
    var unitRaw: String = "chapters"
    var amount: Int = 1
    /// Bit `weekday - 1` is set for a reading day (Calendar weekdays, 1 = Sunday); 127 = every day.
    var weekdayMask: Int = 127
    /// The sections as JSON (`[BibleReadingSection]`), computed when the plan is created or its pace changes (A2).
    var sectionsData: Data? = nil
    /// "YYYY-MM-DD" (`NoteDayKey`): the first reading day as chosen, for display.
    var startDayKey: String = ""
    /// Schedule anchor, see `BibleReadingPlan.anchorDay` / `anchorSection`.
    var anchorDayKey: String = ""
    var anchorSection: Int = 0
    /// The last verse read; 0 means nothing read.
    var readChapter: Int = 0
    var readVerse: Int = 0
    var createdAt: Date = Date.now
    /// `nil` while the plan runs; set when the last section is read or the plan is ended early.
    var closedAt: Date? = nil

    init(book: String, unit: BibleReadingUnit, amount: Int, startDayKey: String, createdAt: Date) {
        self.book = book
        self.unitRaw = unit.rawValue
        self.amount = amount
        self.startDayKey = startDayKey
        self.anchorDayKey = startDayKey
        self.createdAt = createdAt
    }
}

extension BibleReadingPlanRecord {
    var isActive: Bool { closedAt == nil }

    var unit: BibleReadingUnit { BibleReadingUnit(rawValue: unitRaw) ?? .chapters }

    /// The weekdays of the mask as `Calendar` weekdays; the mask 0 gives an empty set, which counts as every day.
    var weekdays: Set<Int> {
        Set((1...7).filter { weekdayMask & (1 << ($0 - 1)) != 0 })
    }

    /// The plan as a value; `nil` for an unknown book, unreadable or empty sections or an unreadable anchor day.
    var plan: BibleReadingPlan? {
        guard let number = Int(book), BibleVerseCounts.chapterCount(book: number) > 0,
              let data = sectionsData, let sections = try? JSONDecoder().decode([BibleReadingSection].self, from: data),
              !sections.isEmpty, let anchorDay = PlanDay(dayKey: anchorDayKey) else { return nil }
        let readThrough = readChapter > 0 && readVerse > 0 ? BibleReference(chapter: readChapter, verse: readVerse) : nil
        return BibleReadingPlan(book: number, sections: sections, readThrough: readThrough, weekdays: weekdays,
                                anchorDay: anchorDay, anchorSection: anchorSection)
    }

    /// Writes sections, pointer, anchor and weekdays of `plan` back.
    func apply(_ plan: BibleReadingPlan) {
        sectionsData = try? JSONEncoder().encode(plan.sections)
        readChapter = plan.readThrough?.chapter ?? 0
        readVerse = plan.readThrough?.verse ?? 0
        anchorDayKey = plan.anchorDay.dayKey
        anchorSection = plan.anchorSection
        weekdayMask = Self.mask(for: plan.weekdays)
    }

    /// The mask of a set of `Calendar` weekdays; an empty set (every day) is 127.
    static func mask(for weekdays: Set<Int>) -> Int {
        let valid = weekdays.intersection(1...7)
        guard !valid.isEmpty else { return 127 }
        return valid.reduce(0) { $0 | (1 << ($1 - 1)) }
    }
}
