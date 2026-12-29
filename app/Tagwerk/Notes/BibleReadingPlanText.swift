import Foundation
import TagwerkCore

/// The texts of the reading plan (#239) as static functions, so rows, cards and the overview say the same and the texts can be
/// tested without a view. Mockups LP-A to LP-C. Plurals use two texts and `count == 1 ? … : …`, like the other lists.
enum BibleReadingPlanText {
    // MARK: Section and plan lines

    /// "Römer · Abschnitt 9 von 16".
    static func title(book: BibleBook, number: Int, count: Int, locale: Locale) -> String {
        let name = book.name(locale: locale)
        return String(localized: "\(name) · Abschnitt \(number) von \(count)")
    }

    static func title(_ offer: ReadingPlanOffer, locale: Locale) -> String {
        title(book: offer.book, number: offer.number, count: offer.sectionCount, locale: locale)
    }

    /// "9,1–33" of the next section (the rest of it while it is partly read).
    static func passageText(_ offer: ReadingPlanOffer) -> String { offer.next.passage.text() }

    /// The status under the card of the start sheet and in the head of the overview.
    static func statusLine(_ offer: ReadingPlanOffer, today: PlanDay, calendar: Calendar, locale: Locale) -> String {
        let end = offer.projectedEnd.map { DateText.numericDay($0, calendar: calendar, locale: locale) } ?? ""
        switch offer.status {
        case .dueToday, .finished:
            return String(localized: "Heute fällig · Ende voraussichtlich \(end)")
        case .behind(let days):
            return days == 1 ? String(localized: "1 Lesetag im Rückstand · Ende voraussichtlich \(end)")
                             : String(localized: "\(days) Lesetage im Rückstand · Ende voraussichtlich \(end)")
        case .upToDate:
            let planned = plannedDayText(of: offer, calendar: calendar, locale: locale)
            return String(localized: "Der Abschnitt von heute ist gelesen · dieser ist für \(planned) geplant")
        case .restDay:
            let planned = plannedDayText(of: offer, calendar: calendar, locale: locale)
            return String(localized: "Heute ist kein Lesetag · dieser Abschnitt ist für \(planned) geplant")
        case .notStarted(let start):
            return String(localized: "Leseplan beginnt am \(DateText.numericDay(start, calendar: calendar, locale: locale))")
        }
    }

    /// "Do., 10.12." for the day the next section is planned for.
    private static func plannedDayText(of offer: ReadingPlanOffer, calendar: Calendar, locale: Locale) -> String {
        guard let day = offer.plan.dueDay(ofSection: offer.next.index, calendar: calendar) else { return "" }
        return weekdayAndDay(day, calendar: calendar, locale: locale)
    }

    private static func weekdayAndDay(_ day: PlanDay, calendar: Calendar, locale: Locale) -> String {
        "\(DateText.shortWeekday(day, calendar: calendar, locale: locale)), \(DateText.numericDay(day, calendar: calendar, locale: locale))"
    }

    /// The second line of the row in the folder: "Römer · Abschnitt 9 von 16 · heute 9,1–33" while a section is due, else "… · als
    /// Nächstes 9,1–33".
    static func rowSubtitle(_ offer: ReadingPlanOffer, calendar: Calendar, locale: Locale) -> String {
        let title = title(offer, locale: locale)
        let passage = passageText(offer)
        switch offer.status {
        case .dueToday, .behind: return String(localized: "\(title) · heute \(passage)")
        default: return String(localized: "\(title) · als Nächstes \(passage)")
        }
    }

    /// The second line of the row for a plan that is not running: "Römer · zu Ende gelesen" or "Römer · beendet".
    static func closedRowSubtitle(book: BibleBook, isFinished: Bool, locale: Locale) -> String {
        let name = book.name(locale: locale)
        return isFinished ? String(localized: "\(name) · zu Ende gelesen") : String(localized: "\(name) · beendet")
    }

    /// "Leseplan: Römer 9,1–33" in "Zeit mit Gott" and in the row of "Aufgaben".
    static func routineDetail(_ offer: ReadingPlanOffer, locale: Locale) -> String {
        let name = offer.book.name(locale: locale)
        let passage = passageText(offer)
        return String(localized: "Leseplan: \(name) \(passage)")
    }

    /// "Römer 9–11" for a range of chapters, "Römer 9" for one chapter; the whole book is just "Römer" unless `namesWholeBook`.
    static func scopeTitle(book: BibleBook, plan: BibleReadingPlan, namesWholeBook: Bool = false, locale: Locale) -> String {
        let name = book.name(locale: locale)
        guard let first = plan.sections.first?.start, let last = plan.sections.last?.end else { return name }
        let isWholeBook = first == BibleReference(chapter: 1, verse: 1) && last.chapter == BibleVerseCounts.chapterCount(book: book.number)
        if isWholeBook && !namesWholeBook { return name }
        return first.chapter == last.chapter ? "\(name) \(first.chapter)" : "\(name) \(first.chapter)–\(last.chapter)"
    }

    // MARK: Overview

    /// "8 von 16 Abschnitten gelesen".
    static func progressValue(done: Int, total: Int) -> String {
        String(localized: "\(done) von \(total) Abschnitten gelesen")
    }

    /// "Ende voraussichtlich 16.12."
    static func expectedEnd(_ day: PlanDay, calendar: Calendar, locale: Locale) -> String {
        String(localized: "Ende voraussichtlich \(DateText.numericDay(day, calendar: calendar, locale: locale))")
    }

    /// "1 Lesetag im Rückstand" / "2 Lesetage im Rückstand".
    static func backlog(readingDays: Int) -> String {
        readingDays == 1 ? String(localized: "1 Lesetag im Rückstand") : String(localized: "\(readingDays) Lesetage im Rückstand")
    }

    /// The state under the passage of a section row: "gelesen", "gelesen bis 9,18", "als Nächstes · heute", "als Nächstes · war für
    /// gestern geplant", "als Nächstes · geplant für Do., 10.12." or "geplant für Fr., 11.12.".
    static func sectionState(index: Int, plan: BibleReadingPlan, isActive: Bool = true, today: PlanDay, calendar: Calendar, locale: Locale) -> String {
        let done = plan.doneCount
        if index < done { return String(localized: "gelesen") }
        if !isActive { return String(localized: "nicht gelesen") }
        let due = plan.dueDay(ofSection: index, calendar: calendar)
        if index == done {
            if let next = plan.next, next.isRest, let readThrough = plan.readThrough {
                return String(localized: "gelesen bis \(readThrough.text)")
            }
            guard let due else { return String(localized: "als Nächstes · heute") }
            if due == today { return String(localized: "als Nächstes · heute") }
            if due < today {
                let day = TimeWithGodText.dayText(due, today: today, calendar: calendar, locale: locale)
                return String(localized: "als Nächstes · war für \(day) geplant")
            }
            return String(localized: "als Nächstes · geplant für \(weekdayAndDay(due, calendar: calendar, locale: locale))")
        }
        guard let due else { return "" }
        return String(localized: "geplant für \(weekdayAndDay(due, calendar: calendar, locale: locale))")
    }

    /// VoiceOver name of a section row: "Abschnitt 9".
    static func sectionName(number: Int) -> String { String(localized: "Abschnitt \(number)") }

    /// "Zu Ende gelesen am 15.12.2026" or "Beendet am 12.12.2026 · 8 von 16 Abschnitten gelesen" for a plan that is not running.
    static func closedHeadline(isFinished: Bool, closedAt: Date, done: Int, total: Int, calendar: Calendar, locale: Locale) -> String {
        let date = DateText.numericDate(PlanDay(date: closedAt, calendar: calendar), calendar: calendar, locale: locale)
        if isFinished { return String(localized: "Zu Ende gelesen am \(date)") }
        return String(localized: "Beendet am \(date) · \(done) von \(total) Abschnitten gelesen")
    }

    /// The message of the dialog "Bis hier als gelesen markieren": the sections that become read, `first` and `last` 1-based.
    static func markMessage(first: Int, last: Int) -> String {
        first == last ? String(localized: "Markiert Abschnitt \(last).") : String(localized: "Markiert die Abschnitte \(first) bis \(last).")
    }

    /// The message of the dialog "Ab hier wieder öffnen": the sections that become unread, `first` and `last` 1-based.
    static func reopenMessage(first: Int, last: Int) -> String {
        first == last ? String(localized: "Öffnet Abschnitt \(first) wieder.") : String(localized: "Öffnet die Abschnitte \(first) bis \(last) wieder.")
    }

    // MARK: Setup sheet

    /// "1 Abschnitt" / "16 Abschnitte".
    static func sectionCount(_ count: Int) -> String {
        count == 1 ? String(localized: "1 Abschnitt") : String(localized: "\(count) Abschnitte")
    }

    /// "1 Kapitel je Lesetag" / "3 Kapitel je Lesetag".
    static func chapterAmount(_ amount: Int) -> String {
        amount == 1 ? String(localized: "1 Kapitel je Lesetag") : String(localized: "\(amount) Kapitel je Lesetag")
    }

    /// "Etwa 15 Verse je Lesetag".
    static func verseAmount(_ amount: Int) -> String { String(localized: "Etwa \(amount) Verse je Lesetag") }

    /// "16 Abschnitte · bis Do., 24.12.2026"; without an end day only the count.
    static func summary(sections: Int, end: PlanDay?, isRest: Bool, calendar: Calendar, locale: Locale) -> String {
        guard let end else { return isRest ? String(localized: "Noch \(sectionCount(sections))") : sectionCount(sections) }
        let date = "\(DateText.shortWeekday(end, calendar: calendar, locale: locale)), \(DateText.numericDate(end, calendar: calendar, locale: locale))"
        let count = sectionCount(sections)
        return isRest ? String(localized: "Noch \(count) · bis \(date)") : String(localized: "\(count) · bis \(date)")
    }

    /// "Erster Abschnitt: 1,1–32 · letzter Abschnitt: 16,1–27".
    static func detail(first: BiblePassage, last: BiblePassage) -> String {
        String(localized: "Erster Abschnitt: \(first.text()) · letzter Abschnitt: \(last.text())")
    }
}
