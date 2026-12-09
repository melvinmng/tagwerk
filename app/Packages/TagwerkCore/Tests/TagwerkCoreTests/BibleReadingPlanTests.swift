import Foundation
import Testing
@testable import TagwerkCore

/// Cutting a book into reading sections and the rules of a plan (#239). Book numbers come from the canon (45 = Romans).
struct BibleReadingPlanTests {
    private let romans = 45
    private func ref(_ chapter: Int, _ verse: Int) -> BibleReference { BibleReference(chapter: chapter, verse: verse) }
    private func section(_ a: (Int, Int), _ b: (Int, Int)) -> BibleReadingSection {
        BibleReadingSection(start: ref(a.0, a.1), end: ref(b.0, b.1))
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "de_DE")
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> PlanDay { PlanDay(year: year, month: month, day: dayOfMonth) }

    // MARK: Sections

    @Test func sections_chapters_oneADay_coversRomansInSixteenSections() {
        let sections = BibleReadingPlanBuilder.sections(book: romans, from: ref(1, 1), toChapter: 16, unit: .chapters, amount: 1)
        #expect(sections.count == 16)
        #expect(sections.first == section((1, 1), (1, 32)))
        #expect(sections.last == section((16, 1), (16, 27)))
    }

    @Test func sections_chapters_threeADay_lastSectionTakesTheRest() {
        let sections = BibleReadingPlanBuilder.sections(book: romans, from: ref(1, 1), toChapter: 16, unit: .chapters, amount: 3)
        #expect(sections.count == 6)
        #expect(sections.first == section((1, 1), (3, 31)))
        #expect(sections.last == section((16, 1), (16, 27)))
    }

    @Test func sections_chapterRange_staysInsideRange() {
        let sections = BibleReadingPlanBuilder.sections(book: romans, from: ref(9, 1), toChapter: 11, unit: .chapters, amount: 1)
        #expect(sections == [section((9, 1), (9, 33)), section((10, 1), (10, 21)), section((11, 1), (11, 36))])
    }

    @Test func sections_verses_splitsRomansIntoTwentyNineSections() {
        let sections = BibleReadingPlanBuilder.sections(book: romans, from: ref(1, 1), toChapter: 16, unit: .verses, amount: 15)
        #expect(sections.count == 29)
        #expect(Array(sections.prefix(2)) == [section((1, 1), (1, 16)), section((1, 17), (1, 32))])
        #expect(sections.filter { $0.start.chapter == 5 } == [section((5, 1), (5, 21))])
        let chapterEight = sections.filter { $0.start.chapter == 8 }
        #expect(chapterEight == [section((8, 1), (8, 13)), section((8, 14), (8, 26)), section((8, 27), (8, 39))])
        #expect(sections.last == section((16, 15), (16, 27)))
    }

    @Test func sections_verses_shortChapterStaysWhole() {
        let sections = BibleReadingPlanBuilder.sections(book: 19, from: ref(117, 1), toChapter: 117, unit: .verses, amount: 15)
        #expect(sections == [section((117, 1), (117, 2))])
    }

    @Test func sections_fromMidChapter_startsAtThatVerse() {
        let chapters = BibleReadingPlanBuilder.sections(book: romans, from: ref(9, 19), toChapter: 10, unit: .chapters, amount: 1)
        #expect(chapters == [section((9, 19), (9, 33)), section((10, 1), (10, 21))])
        let verses = BibleReadingPlanBuilder.sections(book: romans, from: ref(9, 19), toChapter: 10, unit: .verses, amount: 15)
        #expect(verses.first == section((9, 19), (9, 33)))
    }

    @Test func sections_invalidInput_isEmpty() {
        func sections(book: Int = 45, from: BibleReference? = nil, to: Int = 16, amount: Int = 1) -> [BibleReadingSection] {
            BibleReadingPlanBuilder.sections(book: book, from: from ?? ref(1, 1), toChapter: to, unit: .chapters, amount: amount)
        }
        #expect(sections(book: 0).isEmpty)
        #expect(sections(book: 67).isEmpty)
        #expect(sections(to: 17).isEmpty)
        #expect(sections(from: ref(5, 1), to: 4).isEmpty)
        #expect(sections(amount: 0).isEmpty)
        #expect(sections(from: ref(1, 99)).isEmpty)
    }

    @Test func sections_everyBook_coverEveryVerseExactlyOnce() {
        let setups: [(BibleReadingUnit, [Int])] = [(.chapters, [1, 3, 5]), (.verses, [15, 60])]
        for book in 1...66 {
            let chapters = BibleVerseCounts.chapterCount(book: book)
            let lastVerse = BibleVerseCounts.verseCount(book: book, chapter: chapters)
            for (unit, amounts) in setups {
                for amount in amounts {
                    let sections = BibleReadingPlanBuilder.sections(book: book, from: ref(1, 1), toChapter: chapters, unit: unit, amount: amount)
                    let label = "book \(book), \(unit), \(amount)"
                    #expect(sections.first?.start == ref(1, 1), "\(label)")
                    #expect(sections.last?.end == ref(chapters, lastVerse), "\(label)")
                    for (index, current) in sections.enumerated() {
                        #expect(current.end >= current.start, "\(label): section \(index) is empty")
                        if unit == .verses { #expect(current.start.chapter == current.end.chapter, "\(label): crosses a chapter") }
                        guard index > 0, case .start(let expected) = BibleProgress.next(after: sections[index - 1].end, book: book) else { continue }
                        #expect(current.start == expected, "\(label): gap or overlap before section \(index)")
                    }
                }
            }
        }
    }

    // MARK: Plan rules

    /// Romans, one chapter a day, every day, planned from Monday 30 November 2026.
    private func makePlan(weekdays: Set<Int> = [], readThrough: BibleReference? = nil, anchor: PlanDay? = nil,
                      sections: [BibleReadingSection]? = nil) -> BibleReadingPlan {
        let built = sections ?? BibleReadingPlanBuilder.sections(book: romans, from: ref(1, 1), toChapter: 16, unit: .chapters, amount: 1)
        return BibleReadingPlan(book: romans, sections: built, readThrough: readThrough, weekdays: weekdays,
                                anchorDay: anchor ?? day(2026, 11, 30))
    }

    private let workdays: Set<Int> = [2, 3, 4, 5, 6]

    @Test func next_withoutProgress_isFirstSection() {
        let next = makePlan().next
        #expect(next?.index == 0)
        #expect(next?.passage == BiblePassage(start: ref(1, 1), end: ref(1, 32)))
        #expect(next?.isRest == false)
    }

    @Test func next_insideSection_offersTheRest() {
        let next = makePlan(readThrough: ref(9, 18)).next
        #expect(next?.index == 8)
        #expect(next?.passage == BiblePassage(start: ref(9, 19), end: ref(9, 33)))
        #expect(next?.isRest == true)
    }

    @Test func next_finishedPlan_isNil() {
        let finished = makePlan(readThrough: ref(16, 27))
        #expect(finished.isFinished)
        #expect(finished.next == nil)
    }

    @Test func doneCount_countsSectionsUpToThePointer() {
        #expect(makePlan().doneCount == 0)
        #expect(makePlan(readThrough: ref(1, 31)).doneCount == 0)
        #expect(makePlan(readThrough: ref(1, 32)).doneCount == 1)
        #expect(makePlan(readThrough: ref(9, 18)).doneCount == 8)
        #expect(makePlan(readThrough: ref(16, 27)).doneCount == 16)
    }

    @Test func advance_contiguousSession_movesPointer() {
        var plan = makePlan(readThrough: ref(8, 39))
        let changed = plan.advance(sessionStart: ref(9, 1), sessionEnd: ref(9, 33))
        #expect(changed)
        #expect(plan.doneCount == 9)
    }

    @Test func advance_sessionPastSectionEnd_completesSeveralSections() {
        var plan = makePlan(readThrough: ref(8, 39))
        let changed = plan.advance(sessionStart: ref(9, 1), sessionEnd: ref(10, 21))
        #expect(changed)
        #expect(plan.doneCount == 10)
    }

    @Test func advance_sessionStartingEarlier_stillCounts() {
        var plan = makePlan(readThrough: ref(8, 39))
        let changed = plan.advance(sessionStart: ref(8, 30), sessionEnd: ref(9, 10))
        #expect(changed)
        #expect(plan.readThrough == ref(9, 10))
    }

    @Test func advance_sessionAfterGap_changesNothing() {
        var plan = makePlan(readThrough: ref(8, 39))
        let changed = plan.advance(sessionStart: ref(10, 1), sessionEnd: ref(10, 21))
        #expect(!changed)
        #expect(plan.readThrough == ref(8, 39))
    }

    @Test func advance_sessionBehindPointer_changesNothing() {
        var plan = makePlan(readThrough: ref(8, 39))
        let changed = plan.advance(sessionStart: ref(3, 1), sessionEnd: ref(3, 31))
        #expect(!changed)
        #expect(plan.readThrough == ref(8, 39))
    }

    @Test func advance_endPastPlanEnd_clampsAndFinishes() {
        let sections = BibleReadingPlanBuilder.sections(book: romans, from: ref(9, 1), toChapter: 11, unit: .chapters, amount: 1)
        var plan = makePlan(readThrough: ref(10, 21), sections: sections)
        let changed = plan.advance(sessionStart: ref(11, 1), sessionEnd: ref(12, 5))
        #expect(changed)
        #expect(plan.readThrough == ref(11, 36))
        #expect(plan.isFinished)
    }

    @Test func advance_firstSessionAtPlanStart_counts() {
        var plan = makePlan()
        let changed = plan.advance(sessionStart: ref(1, 1), sessionEnd: ref(1, 32))
        #expect(changed)
        #expect(plan.doneCount == 1)
    }

    @Test func markRead_movesPointerToSectionEnd_andNeverBack() {
        var plan = makePlan(readThrough: ref(3, 31))
        plan.markRead(throughSection: 4)
        #expect(plan.readThrough == ref(5, 21))
        plan.markRead(throughSection: 1)
        #expect(plan.readThrough == ref(5, 21))
        plan.markRead(throughSection: 99)
        #expect(plan.readThrough == ref(5, 21))
    }

    @Test func reopen_movesPointerBeforeTheSection() {
        var plan = makePlan(readThrough: ref(5, 21))
        plan.reopen(fromSection: 2)
        #expect(plan.readThrough == ref(2, 29))
        plan.reopen(fromSection: 0)
        #expect(plan.readThrough == nil)
        // Sections behind the pointer cannot be reopened.
        var another = BibleReadingPlan(book: romans, sections: plan.sections, readThrough: ref(2, 29), anchorDay: plan.anchorDay)
        another.reopen(fromSection: 5)
        #expect(another.readThrough == ref(2, 29))
    }

    @Test func dueCount_everyDay_countsDaysFromAnchor() {
        let plan = makePlan()
        #expect(plan.dueCount(on: day(2026, 12, 9), calendar: calendar) == 10)
        #expect(plan.dueCount(on: day(2026, 11, 30), calendar: calendar) == 1)
        #expect(plan.dueCount(on: day(2026, 11, 29), calendar: calendar) == 0)
        #expect(plan.dueCount(on: day(2027, 6, 1), calendar: calendar) == 16)
    }

    @Test func dueCount_weekdaysOnly_skipsWeekend() {
        #expect(makePlan(weekdays: workdays).dueCount(on: day(2026, 12, 9), calendar: calendar) == 8)
        #expect(makePlan(weekdays: workdays).dueCount(on: day(2026, 12, 6), calendar: calendar) == 5)
    }

    @Test func dueDay_isTheNthReadingDay() {
        let plan = makePlan(weekdays: workdays)
        #expect(plan.dueDay(ofSection: 0, calendar: calendar) == day(2026, 11, 30))
        #expect(plan.dueDay(ofSection: 4, calendar: calendar) == day(2026, 12, 4))
        #expect(plan.dueDay(ofSection: 5, calendar: calendar) == day(2026, 12, 7))
        #expect(makePlan().dueDay(ofSection: 5, calendar: calendar) == day(2026, 12, 5))
    }

    @Test func status_coversEveryCase() {
        let today = day(2026, 12, 9)
        #expect(makePlan(readThrough: ref(8, 39)).status(today: today, calendar: calendar) == .behind(readingDays: 1))
        #expect(makePlan(readThrough: ref(9, 33)).status(today: today, calendar: calendar) == .dueToday)
        #expect(makePlan(readThrough: ref(10, 21)).status(today: today, calendar: calendar) == .upToDate)
        // Saturday with Monday to Friday: all five sections of the week are read, nothing is due.
        let weekPlan = makePlan(weekdays: workdays, readThrough: ref(5, 21))
        #expect(weekPlan.status(today: day(2026, 12, 5), calendar: calendar) == .restDay)
        let future = makePlan(anchor: day(2026, 12, 14))
        #expect(future.status(today: today, calendar: calendar) == .notStarted(day(2026, 12, 14)))
        #expect(makePlan(readThrough: ref(16, 27)).status(today: today, calendar: calendar) == .finished)
    }

    @Test func projectedEnd_behind_movesBack() {
        let end = makePlan(readThrough: ref(8, 39)).projectedEnd(today: day(2026, 12, 9), calendar: calendar)
        #expect(end == day(2026, 12, 16))
    }

    @Test func projectedEnd_upToDate_countsFromTomorrow() {
        let end = makePlan(readThrough: ref(10, 21)).projectedEnd(today: day(2026, 12, 9), calendar: calendar)
        #expect(end == day(2026, 12, 15))
    }

    @Test func projectedEnd_notStarted_isPlannedEnd() {
        let start = day(2026, 12, 9)
        #expect(makePlan(anchor: start).projectedEnd(today: start, calendar: calendar) == day(2026, 12, 24))
        // Starting in the future gives the same end.
        #expect(makePlan(anchor: start).projectedEnd(today: day(2026, 12, 1), calendar: calendar) == day(2026, 12, 24))
        let verses = BibleReadingPlanBuilder.sections(book: romans, from: ref(1, 1), toChapter: 16, unit: .verses, amount: 15)
        let weekdayPlan = makePlan(weekdays: workdays, anchor: start, sections: verses)
        #expect(weekdayPlan.projectedEnd(today: start, calendar: calendar) == day(2027, 1, 18))
        #expect(makePlan(readThrough: ref(16, 27)).projectedEnd(today: start, calendar: calendar) == nil)
    }

    @Test func redistribute_clearsBacklog_andKeepsSections() {
        var plan = makePlan(readThrough: ref(8, 39))
        let sections = plan.sections
        let today = day(2026, 12, 9)
        plan.redistribute(from: today)
        #expect(plan.status(today: today, calendar: calendar) == .dueToday)
        #expect(plan.sections == sections)
        #expect(plan.anchorSection == 8)
        #expect(plan.dueDay(ofSection: 8, calendar: calendar) == today)
    }

    @Test func resplit_keepsReadSections_andRebuildsTheRest() {
        var byVerses = makePlan(readThrough: ref(8, 39))
        let readSections = Array(byVerses.sections.prefix(8))
        byVerses.resplit(unit: .verses, amount: 15)
        #expect(Array(byVerses.sections.prefix(8)) == readSections)
        #expect(byVerses.sections[8] == section((9, 1), (9, 17)))
        #expect(byVerses.sections.last == section((16, 15), (16, 27)))

        var byChapters = makePlan(readThrough: ref(9, 18))
        byChapters.resplit(unit: .chapters, amount: 2)
        #expect(byChapters.sections[8] == section((9, 19), (10, 21)))
        #expect(byChapters.sections.last?.end == ref(16, 27))
        #expect(byChapters.readThrough == ref(9, 18))
    }

    @Test func resplit_finishedPlan_staysAsItIs() {
        var finished = makePlan(readThrough: ref(16, 27))
        let before = finished
        finished.resplit(unit: .verses, amount: 15)
        #expect(finished == before)
    }

    @Test func weekdays_empty_countsAsEveryDay() {
        let every = makePlan(weekdays: [])
        let all = makePlan(weekdays: Set(1...7))
        let today = day(2026, 12, 9)
        #expect(every.dueCount(on: today, calendar: calendar) == all.dueCount(on: today, calendar: calendar))
        #expect(every.isReadingDay(day(2026, 12, 6), calendar: calendar))
    }
}
