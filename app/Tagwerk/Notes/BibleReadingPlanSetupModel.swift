import Foundation
import Observation
import TagwerkCore

/// State and texts of the sheet "Leseplan" (#239): creating a plan and changing its pace. The numbers are limited by
/// `BibleVerseCounts`; the result lines recompute on every change from the pure rules of `TagwerkCore`.
@MainActor @Observable
final class BibleReadingPlanSetupModel {
    private(set) var book: BibleBook
    var usesWholeBook = true
    private(set) var fromChapter = 1
    private(set) var toChapter: Int
    var unit: BibleReadingUnit = .chapters
    var chapterAmount = BibleReadingPlanBuilder.defaultChapterAmount
    var verseAmount = BibleReadingPlanBuilder.defaultVerseAmount
    /// `Calendar` weekdays (1 = Sunday) on which a section is due.
    var weekdays: Set<Int> = Set(1...7)
    var startDay: PlanDay
    private var submitted = false

    /// The plan whose pace is changed; `nil` while a new plan is created.
    @ObservationIgnored private let editedPlan: BibleReadingPlanRecord?
    @ObservationIgnored private let store: NoteStore
    @ObservationIgnored private let today: PlanDay
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let locale: Locale

    /// A new plan: the book of the latest session (else 1. Mose), the whole book, one chapter a day, every day, from today.
    init(store: NoteStore, today: PlanDay, calendar: Calendar = .tagwerk, locale: Locale = .current) {
        self.store = store
        self.today = today
        self.calendar = calendar
        self.locale = locale
        editedPlan = nil
        let initial = store.lastBookKey.flatMap(BibleBooks.book(key:)) ?? BibleBooks.all[0]
        book = initial
        toChapter = BibleVerseCounts.chapterCount(book: initial.number)
        startDay = today
    }

    /// The pace of a plan that exists: split, amount and weekdays as stored. Book and scope are fixed.
    init(editing record: BibleReadingPlanRecord, store: NoteStore, today: PlanDay, calendar: Calendar = .tagwerk, locale: Locale = .current) {
        self.store = store
        self.today = today
        self.calendar = calendar
        self.locale = locale
        editedPlan = record
        let stored = BibleBooks.book(key: record.book) ?? BibleBooks.all[0]
        book = stored
        toChapter = BibleVerseCounts.chapterCount(book: stored.number)
        startDay = PlanDay(dayKey: record.startDayKey) ?? today
        unit = record.unit
        if record.unit == .chapters {
            chapterAmount = min(max(record.amount, BibleReadingPlanBuilder.chapterAmounts.lowerBound), BibleReadingPlanBuilder.chapterAmounts.upperBound)
        } else {
            verseAmount = (5...60).contains(record.amount) ? record.amount : BibleReadingPlanBuilder.defaultVerseAmount
        }
        weekdays = record.weekdays.isEmpty ? Set(1...7) : record.weekdays
    }

    var isEditing: Bool { editedPlan != nil }

    // MARK: Choice

    var chapterCount: Int { BibleVerseCounts.chapterCount(book: book.number) }

    /// A new book resets the scope to the whole book.
    func select(_ newBook: BibleBook) {
        book = newBook
        usesWholeBook = true
        fromChapter = 1
        toChapter = BibleVerseCounts.chapterCount(book: newBook.number)
    }

    /// "Von Kapitel", held inside the book; "Bis Kapitel" moves along when it would lie before it.
    func setFromChapter(_ chapter: Int) {
        fromChapter = min(max(chapter, 1), max(chapterCount, 1))
        toChapter = max(toChapter, fromChapter)
    }

    /// "Bis Kapitel", held inside the book and never before "Von Kapitel".
    func setToChapter(_ chapter: Int) {
        toChapter = max(min(chapter, max(chapterCount, 1)), fromChapter)
    }

    /// The amount of the chosen split.
    var amount: Int { unit == .chapters ? chapterAmount : verseAmount }

    var amountText: String {
        unit == .chapters ? BibleReadingPlanText.chapterAmount(chapterAmount) : BibleReadingPlanText.verseAmount(verseAmount)
    }

    /// Steps the amount of the chosen split through the offered values.
    func stepAmount(by direction: Int) {
        if unit == .chapters {
            chapterAmount = min(max(chapterAmount + direction, BibleReadingPlanBuilder.chapterAmounts.lowerBound),
                                BibleReadingPlanBuilder.chapterAmounts.upperBound)
        } else {
            let amounts = BibleReadingPlanBuilder.verseAmounts
            if direction > 0 {
                verseAmount = amounts.first(where: { $0 > verseAmount }) ?? verseAmount
            } else if direction < 0 {
                verseAmount = amounts.last(where: { $0 < verseAmount }) ?? verseAmount
            }
        }
    }

    enum WeekdayPreset: String, CaseIterable {
        case workweek, weekend, daily

        var days: Set<Int> {
            switch self {
            case .workweek: Set(2...6)
            case .weekend: [7, 1]
            case .daily: Set(1...7)
            }
        }
    }

    var weekdayPreset: WeekdayPreset? {
        WeekdayPreset.allCases.first { $0.days == weekdays }
    }

    func apply(_ preset: WeekdayPreset) {
        weekdays = preset.days
    }

    func toggle(weekday: Int) {
        if weekdays.contains(weekday) { weekdays.remove(weekday) } else { weekdays.insert(weekday) }
    }

    // MARK: Result

    /// The plan the choice would give: for a new plan all sections, for a plan that exists the sections read stay, the rest is
    /// cut again and the schedule starts at today.
    private var preview: BibleReadingPlan? {
        if let editedPlan {
            guard var plan = editedPlan.plan else { return nil }
            if unit != editedPlan.unit || amount != editedPlan.amount { plan.resplit(unit: unit, amount: amount) }
            plan.weekdays = weekdays
            plan.redistribute(from: today)
            return plan
        }
        let range = usesWholeBook ? (1, chapterCount) : (fromChapter, toChapter)
        let sections = BibleReadingPlanBuilder.sections(book: book.number, from: BibleReference(chapter: range.0, verse: 1),
                                                        toChapter: range.1, unit: unit, amount: amount)
        guard !sections.isEmpty else { return nil }
        return BibleReadingPlan(book: book.number, sections: sections, weekdays: weekdays, anchorDay: startDay)
    }

    /// Sections the plan would still have to read: all for a new plan, the unread ones for a plan that exists.
    var sectionCount: Int {
        guard let preview else { return 0 }
        return isEditing ? preview.sections.count - preview.doneCount : preview.sections.count
    }

    var canSave: Bool { !submitted && !weekdays.isEmpty && sectionCount > 0 }

    /// The day the last section is expected; `nil` without a reading day.
    var endDay: PlanDay? {
        guard !weekdays.isEmpty else { return nil }
        return preview?.projectedEnd(today: today, calendar: calendar)
    }

    /// "16 Abschnitte · bis Do., 24.12.2026" (for a plan that exists: "Noch 8 Abschnitte · bis …").
    var summary: String {
        BibleReadingPlanText.summary(sections: sectionCount, end: endDay, isRest: isEditing, calendar: calendar, locale: locale)
    }

    /// "Erster Abschnitt: 1,1–32 · letzter Abschnitt: 16,1–27"; `nil` while nothing is left to read.
    var detail: String? {
        guard let preview, sectionCount > 0 else { return nil }
        let first = isEditing ? preview.next?.passage : preview.sections.first?.passage
        guard let first, let last = preview.sections.last?.passage else { return nil }
        return BibleReadingPlanText.detail(first: first, last: last)
    }

    /// "Römer 1–16" for a plan that exists (book and scope are fixed then).
    var scopeText: String {
        guard let plan = editedPlan?.plan else { return book.name(locale: locale) }
        return BibleReadingPlanText.scopeTitle(book: book, plan: plan, namesWholeBook: true, locale: locale)
    }

    // MARK: Save

    /// Creates the plan or stores the new pace; returns the id of the plan, `nil` when nothing was saved.
    @discardableResult
    func save() -> UUID? {
        guard canSave else { return nil }
        // Block repeat taps and synchronous callbacks until the sheet closes or the write fails.
        submitted = true
        let id: UUID?
        if let editedPlan {
            let saved = store.updateReadingPlan(editedPlan, unit: unit, amount: amount, weekdays: weekdays, today: today)
            id = saved ? editedPlan.id : nil
        } else {
            let range = usesWholeBook ? (1, chapterCount) : (fromChapter, toChapter)
            id = store.createReadingPlan(book: book, fromChapter: range.0, toChapter: range.1, unit: unit, amount: amount,
                                         weekdays: weekdays, startDay: startDay)?.id
        }
        if id == nil { submitted = false }
        return id
    }
}
