import Foundation
import Testing
import TagwerkCore
@testable import Tagwerk

/// The texts of the reading plan rows, cards and the overview (#239). Romans, one chapter a day from Monday 30 November 2026.
struct BibleReadingPlanTextTests {
    private let calendar = testCalendar()
    private let locale = Locale(identifier: "de_DE")
    private let romans = BibleBooks.book(number: 45)!
    private func ref(_ chapter: Int, _ verse: Int) -> BibleReference { BibleReference(chapter: chapter, verse: verse) }
    private func day(_ month: Int, _ dayOfMonth: Int, year: Int = 2026) -> PlanDay { PlanDay(year: year, month: month, day: dayOfMonth) }

    private func plan(readThrough: BibleReference? = nil, weekdays: Set<Int> = [], anchor: PlanDay? = nil) -> BibleReadingPlan {
        BibleReadingPlan(book: 45, sections: BibleReadingPlanBuilder.sections(book: 45, from: ref(1, 1), toChapter: 16, unit: .chapters, amount: 1),
                         readThrough: readThrough, weekdays: weekdays, anchorDay: anchor ?? day(11, 30))
    }

    private func offer(_ plan: BibleReadingPlan, today: PlanDay) throws -> ReadingPlanOffer {
        ReadingPlanOffer(planID: UUID(), book: romans, plan: plan, next: try #require(plan.next),
                         status: plan.status(today: today, calendar: calendar), projectedEnd: plan.projectedEnd(today: today, calendar: calendar))
    }

    @Test func title_namesBookAndSection() throws {
        let value = try offer(plan(readThrough: ref(8, 39)), today: day(12, 9))
        #expect(BibleReadingPlanText.title(value, locale: locale) == "Römer · Abschnitt 9 von 16")
        #expect(BibleReadingPlanText.passageText(value) == "9,1–33")
    }

    @Test func scopeTitle_namesTheChapters() {
        let whole = plan()
        #expect(BibleReadingPlanText.scopeTitle(book: romans, plan: whole, locale: locale) == "Römer")
        #expect(BibleReadingPlanText.scopeTitle(book: romans, plan: whole, namesWholeBook: true, locale: locale) == "Römer 1–16")
        let part = BibleReadingPlan(book: 45, sections: BibleReadingPlanBuilder.sections(book: 45, from: ref(9, 1), toChapter: 11, unit: .chapters, amount: 1),
                                    anchorDay: day(12, 9))
        #expect(BibleReadingPlanText.scopeTitle(book: romans, plan: part, locale: locale) == "Römer 9–11")
    }

    @Test func statusLine_dueToday() throws {
        let value = try offer(plan(readThrough: ref(9, 33)), today: day(12, 9))
        #expect(BibleReadingPlanText.statusLine(value, today: day(12, 9), calendar: calendar, locale: locale) == "Heute fällig · Ende voraussichtlich 15.12.")
    }

    @Test func statusLine_behind_singularAndPlural() throws {
        let one = try offer(plan(readThrough: ref(8, 39)), today: day(12, 9))
        #expect(BibleReadingPlanText.statusLine(one, today: day(12, 9), calendar: calendar, locale: locale)
                == "1 Lesetag im Rückstand · Ende voraussichtlich 16.12.")
        let two = try offer(plan(readThrough: ref(7, 25)), today: day(12, 9))
        #expect(BibleReadingPlanText.statusLine(two, today: day(12, 9), calendar: calendar, locale: locale)
                == "2 Lesetage im Rückstand · Ende voraussichtlich 17.12.")
        #expect(BibleReadingPlanText.backlog(readingDays: 1) == "1 Lesetag im Rückstand")
        #expect(BibleReadingPlanText.backlog(readingDays: 3) == "3 Lesetage im Rückstand")
    }

    @Test func statusLine_upToDate_namesPlannedDay() throws {
        let value = try offer(plan(readThrough: ref(10, 21)), today: day(12, 9))
        #expect(BibleReadingPlanText.statusLine(value, today: day(12, 9), calendar: calendar, locale: locale)
                == "Der Abschnitt von heute ist gelesen · dieser ist für Do., 10.12. geplant")
    }

    @Test func statusLine_restDay() throws {
        let value = try offer(plan(readThrough: ref(5, 21), weekdays: [2, 3, 4, 5, 6]), today: day(12, 5))
        #expect(value.status == .restDay)
        #expect(BibleReadingPlanText.statusLine(value, today: day(12, 5), calendar: calendar, locale: locale)
                == "Heute ist kein Lesetag · dieser Abschnitt ist für Mo., 07.12. geplant")
    }

    @Test func statusLine_notStarted() throws {
        let value = try offer(plan(anchor: day(12, 14)), today: day(12, 9))
        #expect(BibleReadingPlanText.statusLine(value, today: day(12, 9), calendar: calendar, locale: locale) == "Leseplan beginnt am 14.12.")
    }

    @Test func rowSubtitle_dueToday_saysToday() throws {
        let value = try offer(plan(readThrough: ref(9, 33)), today: day(12, 9))
        #expect(BibleReadingPlanText.rowSubtitle(value, calendar: calendar, locale: locale) == "Römer · Abschnitt 10 von 16 · heute 10,1–21")
    }

    @Test func rowSubtitle_upToDate_saysNext() throws {
        let value = try offer(plan(readThrough: ref(10, 21)), today: day(12, 9))
        #expect(BibleReadingPlanText.rowSubtitle(value, calendar: calendar, locale: locale) == "Römer · Abschnitt 11 von 16 · als Nächstes 11,1–36")
        #expect(BibleReadingPlanText.closedRowSubtitle(book: romans, isFinished: true, locale: locale) == "Römer · zu Ende gelesen")
        #expect(BibleReadingPlanText.closedRowSubtitle(book: romans, isFinished: false, locale: locale) == "Römer · beendet")
    }

    @Test func routineDetail_namesBookAndPassage() throws {
        let value = try offer(plan(readThrough: ref(8, 39)), today: day(12, 9))
        #expect(BibleReadingPlanText.routineDetail(value, locale: locale) == "Leseplan: Römer 9,1–33")
    }

    @Test func sectionState_read_next_planned() {
        let value = plan(readThrough: ref(9, 33))
        let today = day(12, 9)
        func state(_ index: Int) -> String { BibleReadingPlanText.sectionState(index: index, plan: value, today: today, calendar: calendar, locale: locale) }
        #expect(state(0) == "gelesen")
        #expect(state(8) == "gelesen")
        #expect(state(9) == "als Nächstes · heute")
        #expect(state(10) == "geplant für Do., 10.12.")
    }

    @Test func sectionState_inactive_keepsReadSectionsAndMarksUnreadWithoutSchedule() {
        let value = plan(readThrough: ref(8, 39))
        func state(_ index: Int) -> String {
            BibleReadingPlanText.sectionState(index: index, plan: value, isActive: false, today: day(12, 9), calendar: calendar, locale: locale)
        }
        #expect(state(7) == "gelesen")
        #expect(state(8) == "nicht gelesen")
        #expect(state(9) == "nicht gelesen")
        let partial = plan(readThrough: ref(9, 18))
        #expect(BibleReadingPlanText.sectionState(index: 8, plan: partial, isActive: false, today: day(12, 9), calendar: calendar, locale: locale) == "nicht gelesen")
    }

    @Test func sectionState_next_wasPlannedYesterday() {
        let value = plan(readThrough: ref(8, 39))
        #expect(BibleReadingPlanText.sectionState(index: 8, plan: value, today: day(12, 9), calendar: calendar, locale: locale)
                == "als Nächstes · war für gestern geplant")
        let ahead = plan(readThrough: ref(10, 21))
        #expect(BibleReadingPlanText.sectionState(index: 10, plan: ahead, today: day(12, 9), calendar: calendar, locale: locale)
                == "als Nächstes · geplant für Do., 10.12.")
    }

    @Test func sectionState_rest_namesLastReadVerse() {
        let value = plan(readThrough: ref(9, 18))
        #expect(BibleReadingPlanText.sectionState(index: 8, plan: value, today: day(12, 9), calendar: calendar, locale: locale) == "gelesen bis 9,18")
    }

    @Test func closedHeadline_finishedAndEnded() {
        let closed = calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 21))!
        #expect(BibleReadingPlanText.closedHeadline(isFinished: true, closedAt: closed, done: 16, total: 16, calendar: calendar, locale: locale)
                == "Zu Ende gelesen am 15.12.2026")
        let ended = calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 9))!
        #expect(BibleReadingPlanText.closedHeadline(isFinished: false, closedAt: ended, done: 8, total: 16, calendar: calendar, locale: locale)
                == "Beendet am 12.12.2026 · 8 von 16 Abschnitten gelesen")
        #expect(BibleReadingPlanText.progressValue(done: 8, total: 16) == "8 von 16 Abschnitten gelesen")
        #expect(BibleReadingPlanText.expectedEnd(day(12, 16), calendar: calendar, locale: locale) == "Ende voraussichtlich 16.12.")
    }

    @Test func markMessage_singleAndRange() {
        #expect(BibleReadingPlanText.markMessage(first: 9, last: 9) == "Markiert Abschnitt 9.")
        #expect(BibleReadingPlanText.markMessage(first: 9, last: 10) == "Markiert die Abschnitte 9 bis 10.")
        #expect(BibleReadingPlanText.reopenMessage(first: 8, last: 8) == "Öffnet Abschnitt 8 wieder.")
        #expect(BibleReadingPlanText.reopenMessage(first: 7, last: 8) == "Öffnet die Abschnitte 7 bis 8 wieder.")
    }

    @Test func setupTexts_countAndAmount() {
        #expect(BibleReadingPlanText.sectionCount(1) == "1 Abschnitt")
        #expect(BibleReadingPlanText.sectionCount(16) == "16 Abschnitte")
        #expect(BibleReadingPlanText.chapterAmount(1) == "1 Kapitel je Lesetag")
        #expect(BibleReadingPlanText.chapterAmount(3) == "3 Kapitel je Lesetag")
        #expect(BibleReadingPlanText.verseAmount(15) == "Etwa 15 Verse je Lesetag")
    }
}
