import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct ReadingDayTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let day = PlanDay(year: 2026, month: 12, day: 31)

    private func book(_ id: String) -> ReadingBook {
        ReadingBook(id: id, title: "Test", pages: 40, last: 40,
                    chapters: [.init(title: "Chapter", start: 5)], position: .init(read: 4, next: day))
    }

    @Test func onlyForwardProgressWithAnActionCounts() {
        var item = book("a")
        let window = day...day.adding(days: 10, calendar: calendar)
        item.change { $0.budget = 9 }
        item.recordSession(through: nil, on: day, calendar: calendar)
        item.recordSession(through: 4, on: day, calendar: calendar)
        #expect(ReadingBook.readingDays(in: [item], during: window).isEmpty)
        item.recordSession(through: 7, on: day, calendar: calendar)
        let next = day.adding(days: 1, calendar: calendar)
        item.change { $0.next = next; $0.minutesPerPage = 3 }
        item.recordSession(through: 6, on: next, calendar: calendar)
        item.recordSession(through: nil, on: next, calendar: calendar)
        #expect(ReadingBook.readingDays(in: [item], during: window) == [day])
        #expect(ReadingBook.readingDays(in: [item], during: next...next).isEmpty)
    }

    @Test func actionDaySurvivesReschedulingAndUndoAcrossManyPlans() {
        let next = day.adding(days: 1, calendar: calendar)
        let window = day...next
        var books = (0..<120).map { book(String($0)) }
        books[119].recordSession(through: 5, on: day, calendar: calendar)
        books[119].change { $0.next = next.adding(days: 10, calendar: calendar) }
        books[119].recordSession(through: 7, on: next, calendar: calendar)
        books[3].recordSession(through: 6, on: next, calendar: calendar)
        #expect(ReadingBook.readingDays(in: books, during: window) == [day, next])
        books[119].undo()
        #expect(ReadingBook.readingDays(in: books, during: window) == [day, next])
        books[3].undo()
        let days = ReadingBook.readingDays(in: books, during: window)
        let habit = Habit(name: "Read", symbol: "book", order: 0, source: .reading, start: day)
        let facts = HabitFacts(readingDays: days)
        #expect(HabitRules.isSourceFulfilled(habit, on: day, facts: facts))
        #expect(!HabitRules.isSourceFulfilled(habit, on: next, facts: facts))
    }
}
