import Foundation
import TagwerkCore
import Testing
@testable import Tagwerk

struct BookPlanDraftTests {
    private let day = PlanDay(year: 2026, month: 12, day: 31)
    private let calendar = Calendar(identifier: .gregorian)

    private func makeDraft() -> BookPlanDraft {
        let book = ReadingBook(
            id: String(repeating: "a", count: 64), title: "Island", pages: 24, last: 22,
            chapters: [.init(title: "Arrival", start: 1), .init(title: "Harbour", start: 10)],
            position: .init(read: 0, next: day, action: day)
        )
        return BookPlanDraft(book: book, day: day, calendar: calendar)
    }

    @Test func eachEditRequiresConfirmationUntilReverted() {
        let initial = makeDraft()
        #expect(!initial.hasChanges)
        #expect(initial.start == day.adding(days: 1, calendar: calendar).startDate(in: calendar))

        let edits: [(inout BookPlanDraft) -> Void] = [
            { $0.book.title += "!" },
            { $0.book.last -= 1 },
            { $0.book.chapters[0].title = "" },
            { $0.book.chapters[1].start += 1 },
            { $0.book.chapters.removeLast() },
            { $0.book.chapters.append(.init(title: "", start: 20)) },
            { $0.book.chapters.reverse() },
            { $0.book.position.budget += 1 },
            { $0.book.position.minutesPerPage += 1 },
            { $0.goal = 1 },
            { $0.start.addTimeInterval(86400) },
            { $0.end.addTimeInterval(86400) }
        ]
        for (index, edit) in edits.enumerated() {
            var draft = initial
            edit(&draft)
            #expect(draft.hasChanges, "Edit \(index) was ignored")
            draft.book = draft.original
            draft.goal = initial.goal
            draft.start = initial.start
            draft.end = initial.end
            #expect(!draft.hasChanges)
        }
    }

    @Test func previewRoundTripRetainsChapterCorrectionsAndGoal() {
        var draft = makeDraft()
        draft.preview = true
        #expect(!draft.hasChanges)
        draft.preview = false
        draft.book.title = "Island Light"
        draft.book.chapters[1].start = 12
        draft.preview = true
        draft.goal = 1
        draft.dailyMinutes = 30
        draft.preview = false
        #expect(draft.book.title == "Island Light")
        #expect(draft.book.chapters[1].start == 12)
        #expect(draft.hasChanges)
        draft.preview = true
        #expect(draft.goal == 1)
        #expect(draft.dailyMinutes == 30)
        #expect(draft.book.position.budget == 8)
    }

    @Test func switchingUnitsPreservesThePlanAndIndependentEdits() {
        var draft = makeDraft()
        draft.goal = 1
        #expect(draft.dailyMinutes == 16)
        #expect(draft.pagesPerDay == 8)
        draft.goal = 0
        #expect(!draft.hasChanges)
        draft.goal = 1
        draft.dailyMinutes = 13
        #expect(draft.pagesPerDay == 6)
        draft.book.position.minutesPerPage = 3
        #expect(draft.pagesPerDay == 4)
        draft.goal = 0
        #expect(draft.pagesPerDay == 8)
        draft.book.position.budget = 10
        draft.goal = 1
        #expect(draft.dailyMinutes == 13)
        #expect(draft.pagesPerDay == 4)
    }

    @Test func firstMinuteGoalUsesTheEditedPageGoalAndPace() {
        var draft = makeDraft()
        draft.book.position.budget = 12
        draft.book.position.minutesPerPage = 3
        draft.goal = 1
        #expect(draft.dailyMinutes == 36)
        #expect(draft.pagesPerDay == 12)
        draft.dailyMinutes = 2
        #expect(draft.pagesPerDay == 0)
        draft.dailyMinutes = 3
        #expect(draft.pagesPerDay == 1)
    }

    @Test func largePageCountsCannotOverflowTheTimePreview() {
        var draft = makeDraft()
        draft.book.position.budget = Int.max
        draft.goal = 1
        #expect(draft.dailyMinutes == Int.max)
        #expect(draft.pagesPerDay == Int.max / 2)
        #expect(draft.book.position.minutes(forPages: 8) == 16)
    }

    @Test func discardRemovesOnlyTheTemporaryCopyAndAllowsRepeatedCleanup() throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let source = directory.appending(path: "source.pdf")
        let copy = directory.appending(path: "copy.pdf")
        let content = Data("PDF".utf8)
        try content.write(to: source)
        try files.copyItem(at: source, to: copy)
        try BookPlanDraft.removeTemporaryCopy(nil)
        #expect(files.fileExists(atPath: copy.path))
        try BookPlanDraft.removeTemporaryCopy(copy)
        #expect(!files.fileExists(atPath: copy.path))
        try BookPlanDraft.removeTemporaryCopy(copy)
        #expect(try Data(contentsOf: source) == content)
    }
}
