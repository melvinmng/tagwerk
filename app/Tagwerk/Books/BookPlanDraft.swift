import Foundation
import TagwerkCore

struct BookPlanDraft {
    let original: ReadingBook
    private let initialStart: Date
    private let initialEnd: Date
    var book: ReadingBook
    var start: Date
    var end: Date
    var goal = 0 {
        didSet {
            if goal == 1, minuteTarget == nil {
                dailyMinutes = book.position.minutes(forPages: book.position.budget)
            }
        }
    }
    private var minuteTarget: Int?
    var dailyMinutes: Int {
        get { minuteTarget ?? book.position.minutes(forPages: book.position.budget) }
        set { minuteTarget = newValue }
    }

    var pagesPerDay: Int {
        goal == 1 ? dailyMinutes / max(1, book.position.minutesPerPage) : book.position.budget
    }

    var preview = false

    init(book: ReadingBook, day: PlanDay, calendar: Calendar) {
        original = book
        self.book = book
        let first = book.position.action == day ? day.adding(days: 1, calendar: calendar) : day
        let last = book.position.next.adding(days: max(0, book.sessions.count - 1), calendar: calendar)
        initialStart = first.startDate(in: calendar)
        initialEnd = max(first, last).startDate(in: calendar)
        start = initialStart
        end = initialEnd
    }

    var hasChanges: Bool {
        book != original || goal != 0 || start != initialStart || end != initialEnd
            || dailyMinutes != original.position.minutes(forPages: original.position.budget)
    }

    static func removeTemporaryCopy(_ copy: URL?) throws {
        guard let copy else { return }
        do { try FileManager.default.removeItem(at: copy) }
        catch CocoaError.fileNoSuchFile { /* Installation may already have moved the file. */ }
    }
}
